import Foundation
import Network
import ServiceManagement
import SwiftUI

/// 窗口展示形态：桌面悬浮胶囊 vs 顶部灵动岛
public enum DisplayMode: String, Codable, Sendable, CaseIterable {
    case floatingPill = "桌面胶囊"
    case dynamicIsland = "顶部灵动岛"
}

/// 桌面胶囊外观主题
public enum AppearanceMode: String, Codable, Sendable, CaseIterable {
    case darkGlass = "深色"
    case lightGlass = "浅色"
    case autoWallpaper = "跟随背景"
    case system = "跟随系统"

    /// 兼容旧版存储的键值
    public static func fromStored(_ raw: String) -> AppearanceMode? {
        if let direct = AppearanceMode(rawValue: raw) {
            return direct
        }
        switch raw {
        case "深色毛玻璃": return .darkGlass
        case "浅色毛玻璃": return .lightGlass
        case "跟随壁纸": return .autoWallpaper
        default: return nil
        }
    }
}

/// 桌面胶囊玻璃风格：经典毛玻璃（原版） vs 原生液态玻璃（macOS 26+ Liquid Glass）
public enum GlassStyle: String, Codable, Sendable, CaseIterable {
    case classic = "经典毛玻璃"
    case liquidGlass = "液态玻璃"
}

@MainActor
@Observable
public final class AppState {
    // MARK: - 行情与自选股状态
    public var watchlist: [WatchlistItem] {
        didSet {
            saveWatchlist()
            invalidateVisibleWatchlistCache()
        }
    }
    public var quotes: [String: StockQuote] = [:]
    /// 记录最近一次价格跳动方向（1: 涨, -1: 跌, 0: 无变化），用于边框微光与数字方向滚动
    public var lastTickDirection: [String: Int] = [:]
    /// 每只标的近期价格序列（上限 40 点，单股 < 350 字节），用于展开态迷你走势线 Sparkline
    public var priceHistory: [String: [Double]] = [:]
    public var tickToken: Int = 0

    // MARK: - 轮播与钉选
    public var currentIndex: Int = 0
    public var pinnedSymbol: String? {
        didSet { UserDefaults.standard.set(pinnedSymbol, forKey: Keys.pinnedSymbol) }
    }

    // MARK: - 窗口形态与可见性
    public var displayMode: DisplayMode {
        didSet { UserDefaults.standard.set(displayMode.rawValue, forKey: Keys.displayMode) }
    }
    public var isExpanded: Bool = false
    public var isVisible: Bool = true
    public var isHoveringPill: Bool = false
    /// 轮播切换方向（1: 向下/下一条，-1: 向上/上一条），用于垂直翻页动画
    public var scrollDirection: Int = 1
    /// 当前屏幕硬件刘海尺寸（无刘海屏幕为 0）
    public var notchWidth: CGFloat = 0
    public var notchHeight: CGFloat = 0
    /// 当前所在屏幕的桌面壁纸主体是否为浅色（nil 表示动态视频等无法静态采样，回退系统外观）
    public var isWallpaperLight: Bool? = nil
    /// 最近一次背景采样的诊断信息（用于设置页直观确认是否已走屏幕实时采样）
    public var backdropSampleStatus: String = ""

    // MARK: - 偏好设置
    public var upColorIsRed: Bool {
        didSet { UserDefaults.standard.set(upColorIsRed, forKey: Keys.upColorIsRed) }
    }
    public var appearanceMode: AppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: Keys.appearanceMode)
            onAppearanceModeChanged?(appearanceMode)
        }
    }
    public var glassStyle: GlassStyle {
        didSet { UserDefaults.standard.set(glassStyle.rawValue, forKey: Keys.glassStyle) }
    }
    public var pillOpacity: Double {
        didSet { UserDefaults.standard.set(pillOpacity, forKey: Keys.pillOpacity) }
    }
    public var refreshInterval: TimeInterval {
        didSet { UserDefaults.standard.set(refreshInterval, forKey: Keys.refreshInterval) }
    }
    public var rotationInterval: TimeInterval {
        didSet { UserDefaults.standard.set(rotationInterval, forKey: Keys.rotationInterval) }
    }
    public var filterByTradingSession: Bool {
        didSet {
            UserDefaults.standard.set(filterByTradingSession, forKey: Keys.filterByTradingSession)
            invalidateVisibleWatchlistCache()
        }
    }
    public var showRotationProgressBar: Bool {
        didSet { UserDefaults.standard.set(showRotationProgressBar, forKey: Keys.showRotationProgressBar) }
    }
    public var launchAtLogin: Bool = false
    /// 是否处于 macOS 低电量模式（低电量时自动延长轮询间隔并暂停非必要流光动画）
    public var isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// 当前轮播周期起点（用于 1px 微进度条平滑推进）
    public var rotationCycleStartedAt: Date = Date()

    public var isRefreshing: Bool = false
    public var lastUpdatedAt: Date?

    // MARK: - 长桥 OAuth 授权状态
    public var isLongbridgeConnected: Bool = false
    public var longbridgeStatus: LongbridgeConnectionStatus = .disconnected
    public var longbridgeRegion: LongbridgeRegion {
        didSet { UserDefaults.standard.set(longbridgeRegion.rawValue, forKey: Keys.longbridgeRegion) }
    }
    public var isAuthorizingLongbridge: Bool = false
    public var longbridgeAuthError: String?

    // MARK: - 回调（由 Window 控制器注入）
    public var onDisplayModeChanged: ((DisplayMode) -> Void)?
    public var onAppearanceModeChanged: ((AppearanceMode) -> Void)?
    public var onVisibilityChanged: ((Bool) -> Void)?
    public var onSystemSleepChanged: ((Bool) -> Void)?
    public var onOpenSettings: (() -> Void)?

    private let quoteService = QuoteService()
    private var pollingTask: Task<Void, Never>?
    private var rotationTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var isServicesStarted: Bool = false
    private var isSystemSleeping: Bool = false
    private var isScreenLocked: Bool = false
    private var isNetworkAvailable: Bool = true
    private var consecutiveFailures: Int = 0
    private var lastLongbridgeStatusCheckAt: Date = .distantPast

    // MARK: - visibleWatchlist 分钟级缓存（降低 SwiftUI 高频读取时的重复过滤与内存分配）
    @ObservationIgnored private var cachedVisibleWatchlist: [WatchlistItem] = []
    @ObservationIgnored private var cachedVisibleMinuteBucket: Int = -1
    @ObservationIgnored private var cachedVisibleFilterFlag: Bool = true
    @ObservationIgnored private var cachedVisibleWatchlistCount: Int = -1

    private enum Keys {
        static let watchlist = "StockPill.watchlist"
        static let pinnedSymbol = "StockPill.pinnedSymbol"
        static let displayMode = "StockPill.displayMode"
        static let upColorIsRed = "StockPill.upColorIsRed"
        static let appearanceMode = "StockPill.appearanceMode"
        static let glassStyle = "StockPill.glassStyle"
        static let pillOpacity = "StockPill.pillOpacity"
        static let refreshInterval = "StockPill.refreshInterval"
        static let rotationInterval = "StockPill.rotationInterval"
        static let filterByTradingSession = "StockPill.filterByTradingSession"
        static let showRotationProgressBar = "StockPill.showRotationProgressBar"
        static let longbridgeRegion = "StockPill.longbridgeRegion"
        static let didSyncLegacyWatchlist = "StockPill.didSyncLegacyWatchlist"
    }

    public init() {
        let defaults = UserDefaults.standard

        // 独立新版首次启动时，自动从原版 com.stockpill.app 同步自选股清单与核心行情偏好
        let legacySuiteName = "com.stockpill.app"
        let legacyDefaults: UserDefaults? = (Bundle.main.bundleIdentifier != legacySuiteName)
            ? UserDefaults(suiteName: legacySuiteName)
            : nil

        var syncedLegacyWatchlist: [WatchlistItem]?
        if let legacyDefaults, !defaults.bool(forKey: Keys.didSyncLegacyWatchlist) {
            if let legacyData = legacyDefaults.data(forKey: Keys.watchlist),
               let legacyList = try? JSONDecoder().decode([WatchlistItem].self, from: legacyData),
               !legacyList.isEmpty {
                syncedLegacyWatchlist = legacyList
                defaults.set(legacyData, forKey: Keys.watchlist)
            }
            if defaults.object(forKey: Keys.pinnedSymbol) == nil,
               let legacyPinned = legacyDefaults.string(forKey: Keys.pinnedSymbol) {
                defaults.set(legacyPinned, forKey: Keys.pinnedSymbol)
            }
            if defaults.object(forKey: Keys.upColorIsRed) == nil,
               let legacyRed = legacyDefaults.object(forKey: Keys.upColorIsRed) as? Bool {
                defaults.set(legacyRed, forKey: Keys.upColorIsRed)
            }
            if defaults.object(forKey: Keys.filterByTradingSession) == nil,
               let legacyFilter = legacyDefaults.object(forKey: Keys.filterByTradingSession) as? Bool {
                defaults.set(legacyFilter, forKey: Keys.filterByTradingSession)
            }
            defaults.set(true, forKey: Keys.didSyncLegacyWatchlist)
        }

        if let syncedLegacyWatchlist {
            self.watchlist = syncedLegacyWatchlist
        } else if let data = defaults.data(forKey: Keys.watchlist),
                  let decoded = try? JSONDecoder().decode([WatchlistItem].self, from: data),
                  !decoded.isEmpty {
            self.watchlist = decoded
        } else {
            self.watchlist = WatchlistItem.defaults
        }

        self.pinnedSymbol = defaults.string(forKey: Keys.pinnedSymbol)

        if let rawMode = defaults.string(forKey: Keys.displayMode),
           let mode = DisplayMode(rawValue: rawMode) {
            self.displayMode = mode
        } else {
            self.displayMode = .floatingPill
        }

        self.upColorIsRed = defaults.object(forKey: Keys.upColorIsRed) as? Bool ?? true

        if let rawApp = defaults.string(forKey: Keys.appearanceMode),
           let app = AppearanceMode.fromStored(rawApp) {
            self.appearanceMode = app
        } else {
            self.appearanceMode = .darkGlass
        }

        if let rawStyle = defaults.string(forKey: Keys.glassStyle),
           let style = GlassStyle(rawValue: rawStyle) {
            self.glassStyle = style
        } else {
            if #available(macOS 26.0, *) {
                self.glassStyle = .liquidGlass
            } else {
                self.glassStyle = .classic
            }
        }

        let storedOpacity = defaults.double(forKey: Keys.pillOpacity)
        self.pillOpacity = storedOpacity > 0 ? storedOpacity : 0.86

        let storedRefresh = defaults.double(forKey: Keys.refreshInterval)
        self.refreshInterval = storedRefresh >= 1 ? storedRefresh : 3.0

        let storedRotation = defaults.double(forKey: Keys.rotationInterval)
        self.rotationInterval = storedRotation >= 2 ? storedRotation : 5.0

        self.filterByTradingSession = defaults.object(forKey: Keys.filterByTradingSession) as? Bool ?? true
        self.showRotationProgressBar = defaults.object(forKey: Keys.showRotationProgressBar) as? Bool ?? true

        if let rawRegion = defaults.string(forKey: Keys.longbridgeRegion),
           let region = LongbridgeRegion(rawValue: rawRegion) {
            self.longbridgeRegion = region
        } else {
            self.longbridgeRegion = .cn
        }

        self.launchAtLogin = (SMAppService.mainApp.status == .enabled)

        Task {
            let status = await LongbridgeOAuthManager.shared.connectionStatus()
            self.longbridgeStatus = status
            self.isLongbridgeConnected = (status == .connected)
        }
    }

    /// 当前系统是否支持 macOS 26 原生 Liquid Glass
    public static var supportsNativeLiquidGlass: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    /// 是否因隐藏、系统休眠或锁屏处于暂停省电状态（供局部动效同步停帧）
    public var isPowerPaused: Bool {
        !isVisible || isSystemSleeping || isScreenLocked
    }

    /// 是否实际启用原生液态玻璃渲染（用户选择液态玻璃且系统为 macOS 26+）
    public var isLiquidGlassActive: Bool {
        glassStyle == .liquidGlass && Self.supportsNativeLiquidGlass
    }

    // MARK: - 当前时段可见的自选股列表
    /// 是否处于非交易日模式（A股、港股、美股全部休市时锁定七姐妹+SPCX+QQQ并切至 Hyperliquid 7×24）
    public var isNonTradingMode: Bool {
        MarketHours.isAllMarketsClosed()
    }

    public var visibleWatchlist: [WatchlistItem] {
        let minuteBucket = Int(Date().timeIntervalSince1970 / 60)
        if cachedVisibleMinuteBucket == minuteBucket,
           cachedVisibleFilterFlag == filterByTradingSession,
           cachedVisibleWatchlistCount == watchlist.count,
           !cachedVisibleWatchlist.isEmpty {
            return cachedVisibleWatchlist
        }
        let computed: [WatchlistItem]
        if isNonTradingMode || filterByTradingSession {
            computed = MarketHours.filteredWatchlist(from: watchlist)
        } else {
            computed = watchlist
        }
        cachedVisibleWatchlist = computed
        cachedVisibleMinuteBucket = minuteBucket
        cachedVisibleFilterFlag = filterByTradingSession
        cachedVisibleWatchlistCount = watchlist.count
        return computed
    }

    private func invalidateVisibleWatchlistCache() {
        cachedVisibleMinuteBucket = -1
    }

    /// 定期按当前有效标的集合裁剪残留行情缓存，确保长期常驻内存曲线水平
    public func pruneInactiveQuoteCaches() {
        var activeSymbols = Set(watchlist.map(\.symbol))
        for item in visibleWatchlist {
            activeSymbols.insert(item.symbol)
        }
        if quotes.count > activeSymbols.count {
            quotes = quotes.filter { activeSymbols.contains($0.key) }
        }
        if priceHistory.count > activeSymbols.count {
            priceHistory = priceHistory.filter { activeSymbols.contains($0.key) }
        }
        if lastTickDirection.count > activeSymbols.count {
            lastTickDirection = lastTickDirection.filter { activeSymbols.contains($0.key) }
        }
    }

    // MARK: - 当前紧凑态展示的标的
    public var activeItem: WatchlistItem? {
        let list = visibleWatchlist
        guard !list.isEmpty else { return nil }
        if let pinned = pinnedSymbol,
           let matched = list.first(where: { $0.symbol == pinned }) {
            return matched
        }
        let safeIndex = ((currentIndex % list.count) + list.count) % list.count
        return list[safeIndex]
    }

    public var activeQuote: StockQuote? {
        guard let item = activeItem else { return nil }
        return quotes[item.symbol]
    }

    // MARK: - 生命周期控制（支持休眠/息屏/隐藏自动暂停与断网静默恢复）
    public func startServices() {
        isServicesStarted = true
        startNetworkMonitor()
        syncServiceTasks()
        LogoService.shared.prefetchAll(for: visibleWatchlist)
    }

    public func stopServices() {
        isServicesStarted = false
        stopTimers()
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    public func setSystemSleeping(_ sleeping: Bool) {
        guard isSystemSleeping != sleeping else { return }
        isSystemSleeping = sleeping
        if !sleeping {
            consecutiveFailures = 0
        }
        onSystemSleepChanged?(isSystemSleeping || isScreenLocked)
        syncServiceTasks()
    }

    public func setScreenLocked(_ locked: Bool) {
        guard isScreenLocked != locked else { return }
        isScreenLocked = locked
        if !locked {
            consecutiveFailures = 0
        }
        onSystemSleepChanged?(isSystemSleeping || isScreenLocked)
        syncServiceTasks()
    }

    public func setLowPowerMode(_ enabled: Bool) {
        guard isLowPowerMode != enabled else { return }
        isLowPowerMode = enabled
    }

    private func startNetworkMonitor() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = (path.status == .satisfied)
            Task { @MainActor [weak self] in
                guard let self, self.isNetworkAvailable != online else { return }
                self.isNetworkAvailable = online
                if online {
                    self.consecutiveFailures = 0
                }
                self.syncServiceTasks()
            }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        pathMonitor = monitor
    }

    private func syncServiceTasks() {
        let shouldRun = isServicesStarted && isVisible && !isSystemSleeping && !isScreenLocked
        if !shouldRun {
            stopTimers()
            return
        }
        if rotationTask == nil {
            startRotation()
        }
        if isNetworkAvailable {
            if pollingTask == nil {
                startPolling()
            }
        } else {
            pollingTask?.cancel()
            pollingTask = nil
        }
    }

    private func stopTimers() {
        pollingTask?.cancel()
        pollingTask = nil
        rotationTask?.cancel()
        rotationTask = nil
    }

    private func startPolling() {
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshNow()
                let rawBase = MarketHours.effectiveInterval(
                    baseInterval: self.refreshInterval,
                    items: self.watchlist
                )
                // 低电量模式下自动将交易时段刷新间隔延长 2.5 倍（上限 60 秒）以显著省电
                let base = self.isLowPowerMode ? min(60.0, rawBase * 2.5) : rawBase
                // 弱网连续失败时采用指数退避（上限 30 秒，非交易时段仍保持 60 秒）
                let interval: TimeInterval
                if self.consecutiveFailures > 0 && base < 30 {
                    let backoff = base * pow(2.0, Double(min(self.consecutiveFailures, 4)))
                    interval = min(30.0, backoff)
                } else {
                    interval = base
                }
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    private func startRotation() {
        rotationTask?.cancel()
        rotationCycleStartedAt = Date()
        rotationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = max(2.0, self.rotationInterval)
                try? await Task.sleep(for: .seconds(delay))
                if !self.isExpanded && !self.isHoveringPill && self.pinnedSymbol == nil && self.visibleWatchlist.count > 1 {
                    self.nextTicker()
                } else {
                    self.rotationCycleStartedAt = Date()
                }
            }
        }
    }

    public func refreshNow() async {
        guard isNetworkAvailable else { return }
        let targets = visibleWatchlist
        guard !targets.isEmpty else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let latest = await quoteService.fetchAllQuotes(for: targets)
        if latest.isEmpty {
            consecutiveFailures += 1
            // 仅在请求失败时立刻复核长桥连接状态
            await refreshLongbridgeStatusIfNeeded(force: true)
            return
        }
        consecutiveFailures = 0

        var hasTick = false

        for (symbol, newQuote) in latest {
            if let oldQuote = quotes[symbol] {
                if newQuote.displayPrice > oldQuote.displayPrice {
                    lastTickDirection[symbol] = 1
                    hasTick = true
                } else if newQuote.displayPrice < oldQuote.displayPrice {
                    lastTickDirection[symbol] = -1
                    hasTick = true
                }
            }
            quotes[symbol] = newQuote
            appendPriceHistory(for: symbol, quote: newQuote)
        }

        if hasTick {
            tickToken &+= 1
        }
        lastUpdatedAt = Date()
        pruneInactiveQuoteCaches()

        // 降低后台唤醒：每 60 秒低频复核一次长桥 OAuth 状态，不再每 3 秒重复检查
        await refreshLongbridgeStatusIfNeeded(force: false)
    }

    private func refreshLongbridgeStatusIfNeeded(force: Bool) async {
        let now = Date()
        guard force || now.timeIntervalSince(lastLongbridgeStatusCheckAt) >= 60 else { return }
        lastLongbridgeStatusCheckAt = now
        let status = await LongbridgeOAuthManager.shared.connectionStatus()
        if longbridgeStatus != status {
            longbridgeStatus = status
            isLongbridgeConnected = (status == .connected)
        }
    }

    // MARK: - 轮播与钉选操作
    public func nextTicker() {
        let list = visibleWatchlist
        guard !list.isEmpty else { return }
        scrollDirection = 1
        currentIndex = (currentIndex + 1) % list.count
        rotationCycleStartedAt = Date()
    }

    public func previousTicker() {
        let list = visibleWatchlist
        guard !list.isEmpty else { return }
        scrollDirection = -1
        currentIndex = (currentIndex - 1 + list.count) % list.count
        rotationCycleStartedAt = Date()
    }

    public func togglePin(_ symbol: String) {
        if pinnedSymbol == symbol {
            pinnedSymbol = nil
        } else {
            pinnedSymbol = symbol
            if let idx = visibleWatchlist.firstIndex(where: { $0.symbol == symbol }) {
                currentIndex = idx
            }
        }
    }

    // MARK: - 自选股管理
    public func addItem(_ result: StockSearchResult) {
        let item = WatchlistItem(
            symbol: result.symbol,
            name: result.name,
            market: result.market,
            isIndex: result.isIndex
        )
        guard !watchlist.contains(where: { $0.symbol == item.symbol }) else { return }
        watchlist.append(item)
        LogoService.shared.prefetchIfNeeded(for: item)
        Task { await refreshNow() }
    }

    public func removeItem(_ item: WatchlistItem) {
        watchlist.removeAll { $0.symbol == item.symbol }
        priceHistory.removeValue(forKey: item.symbol)
        lastTickDirection.removeValue(forKey: item.symbol)
        if pinnedSymbol == item.symbol {
            pinnedSymbol = nil
        }
        if currentIndex >= watchlist.count {
            currentIndex = max(0, watchlist.count - 1)
        }
    }

    private func appendPriceHistory(for symbol: String, quote: StockQuote) {
        let price = quote.displayPrice
        guard price > 0 else { return }

        var series = priceHistory[symbol] ?? []
        if series.isEmpty {
            let baseline: Double
            if (quote.session == .preMarket || quote.session == .postMarket || quote.session == .overnight),
               quote.price > 0 {
                baseline = quote.price
            } else {
                baseline = quote.previousClose
            }
            if baseline > 0 {
                series.append(baseline)
            }
        }
        series.append(price)
        let maxPoints = 40
        if series.count > maxPoints {
            series.removeFirst(series.count - maxPoints)
        }
        priceHistory[symbol] = series
    }

    public func moveItem(from sourceSymbol: String, to targetSymbol: String) {
        guard
            sourceSymbol != targetSymbol,
            let fromIdx = watchlist.firstIndex(where: { $0.symbol == sourceSymbol }),
            let toIdx = watchlist.firstIndex(where: { $0.symbol == targetSymbol })
        else { return }

        let moved = watchlist.remove(at: fromIdx)
        watchlist.insert(moved, at: toIdx)
    }

    public func searchStocks(query: String) async -> [StockSearchResult] {
        await quoteService.search(query: query)
    }

    // MARK: - 模式与设置控制
    public func setDisplayMode(_ mode: DisplayMode) {
        guard displayMode != mode else { return }
        displayMode = mode
        onDisplayModeChanged?(mode)
    }

    public func toggleDisplayMode() {
        let next: DisplayMode = (displayMode == .floatingPill) ? .dynamicIsland : .floatingPill
        setDisplayMode(next)
    }

    public func toggleGlassStyle() {
        glassStyle = (glassStyle == .liquidGlass) ? .classic : .liquidGlass
    }

    public func setVisibility(_ visible: Bool) {
        isVisible = visible
        onVisibilityChanged?(visible)
        if visible {
            consecutiveFailures = 0
        }
        syncServiceTasks()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = enabled
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    // MARK: - 长桥 OAuth 授权操作
    public func authorizeLongbridge() {
        guard !isAuthorizingLongbridge else { return }
        isAuthorizingLongbridge = true
        longbridgeAuthError = nil

        let region = longbridgeRegion
        Task {
            do {
                _ = try await LongbridgeOAuthManager.shared.authorize(region: region)
                self.longbridgeStatus = .connected
                self.isLongbridgeConnected = true
                self.isAuthorizingLongbridge = false
                await self.refreshNow()
            } catch {
                self.longbridgeAuthError = error.localizedDescription
                self.isAuthorizingLongbridge = false
            }
        }
    }

    public func disconnectLongbridge() {
        Task {
            await LongbridgeOAuthManager.shared.disconnect()
            self.longbridgeStatus = .disconnected
            self.isLongbridgeConnected = false
            self.longbridgeAuthError = nil
            await self.refreshNow()
        }
    }

    // MARK: - 涨跌颜色辅助
    public func color(for changePercent: Double, isDarkSurface: Bool = false) -> Color {
        if abs(changePercent) < 0.0001 {
            return isDarkSurface ? Color.white.opacity(0.65) : Color.black.opacity(0.55)
        }
        let isUp = changePercent > 0
        // 浅色玻璃表面压深红绿明度与饱和度，避免荧光发虚、保证高对比锐度
        let redColor = isDarkSurface
            ? Color(red: 0.96, green: 0.30, blue: 0.30)
            : Color(red: 0.82, green: 0.14, blue: 0.16)
        let greenColor = isDarkSurface
            ? Color(red: 0.18, green: 0.80, blue: 0.44)
            : Color(red: 0.05, green: 0.54, blue: 0.27)
        if upColorIsRed {
            return isUp ? redColor : greenColor
        } else {
            return isUp ? greenColor : redColor
        }
    }

    private func saveWatchlist() {
        if let encoded = try? JSONEncoder().encode(watchlist) {
            UserDefaults.standard.set(encoded, forKey: Keys.watchlist)
        }
    }
}
