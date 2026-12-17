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
    case darkGlass = "深色毛玻璃"
    case system = "跟随系统"
    case lightGlass = "浅色毛玻璃"
}

@MainActor
@Observable
public final class AppState {
    // MARK: - 行情与自选股状态
    public var watchlist: [WatchlistItem] {
        didSet { saveWatchlist() }
    }
    public var quotes: [String: StockQuote] = [:]
    /// 记录最近一次价格跳动方向（1: 涨, -1: 跌, 0: 无变化），用于轻微边框微光反馈
    public var lastTickDirection: [String: Int] = [:]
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

    // MARK: - 偏好设置
    public var upColorIsRed: Bool {
        didSet { UserDefaults.standard.set(upColorIsRed, forKey: Keys.upColorIsRed) }
    }
    public var appearanceMode: AppearanceMode {
        didSet { UserDefaults.standard.set(appearanceMode.rawValue, forKey: Keys.appearanceMode) }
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
        didSet { UserDefaults.standard.set(filterByTradingSession, forKey: Keys.filterByTradingSession) }
    }
    public var launchAtLogin: Bool = false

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
    public var onVisibilityChanged: ((Bool) -> Void)?
    public var onOpenSettings: (() -> Void)?

    private let quoteService = QuoteService()
    private var pollingTask: Task<Void, Never>?
    private var rotationTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private var isServicesStarted: Bool = false
    private var isSystemSleeping: Bool = false
    private var isNetworkAvailable: Bool = true
    private var consecutiveFailures: Int = 0

    private enum Keys {
        static let watchlist = "StockPill.watchlist"
        static let pinnedSymbol = "StockPill.pinnedSymbol"
        static let displayMode = "StockPill.displayMode"
        static let upColorIsRed = "StockPill.upColorIsRed"
        static let appearanceMode = "StockPill.appearanceMode"
        static let pillOpacity = "StockPill.pillOpacity"
        static let refreshInterval = "StockPill.refreshInterval"
        static let rotationInterval = "StockPill.rotationInterval"
        static let filterByTradingSession = "StockPill.filterByTradingSession"
        static let longbridgeRegion = "StockPill.longbridgeRegion"
    }

    public init() {
        let defaults = UserDefaults.standard

        if let data = defaults.data(forKey: Keys.watchlist),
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
           let app = AppearanceMode(rawValue: rawApp) {
            self.appearanceMode = app
        } else {
            self.appearanceMode = .darkGlass
        }

        let storedOpacity = defaults.double(forKey: Keys.pillOpacity)
        self.pillOpacity = storedOpacity > 0 ? storedOpacity : 0.86

        let storedRefresh = defaults.double(forKey: Keys.refreshInterval)
        self.refreshInterval = storedRefresh >= 1 ? storedRefresh : 3.0

        let storedRotation = defaults.double(forKey: Keys.rotationInterval)
        self.rotationInterval = storedRotation >= 2 ? storedRotation : 5.0

        self.filterByTradingSession = defaults.object(forKey: Keys.filterByTradingSession) as? Bool ?? true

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

    // MARK: - 当前时段可见的自选股列表
    /// 是否处于非交易日模式（A股、港股、美股全部休市时锁定七姐妹+SPCX+QQQ并切至 Hyperliquid 7×24）
    public var isNonTradingMode: Bool {
        MarketHours.isAllMarketsClosed()
    }

    public var visibleWatchlist: [WatchlistItem] {
        if isNonTradingMode {
            return MarketHours.filteredWatchlist(from: watchlist)
        }
        guard filterByTradingSession else { return watchlist }
        return MarketHours.filteredWatchlist(from: watchlist)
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
        syncServiceTasks()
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
        let shouldRun = isServicesStarted && isVisible && !isSystemSleeping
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
                let base = MarketHours.effectiveInterval(
                    baseInterval: self.refreshInterval,
                    items: self.watchlist
                )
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
        rotationTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let delay = max(2.0, self.rotationInterval)
                try? await Task.sleep(for: .seconds(delay))
                if !self.isExpanded && !self.isHoveringPill && self.pinnedSymbol == nil && self.visibleWatchlist.count > 1 {
                    self.nextTicker()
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
        }

        if hasTick {
            tickToken &+= 1
        }
        lastUpdatedAt = Date()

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
    }

    public func previousTicker() {
        let list = visibleWatchlist
        guard !list.isEmpty else { return }
        scrollDirection = -1
        currentIndex = (currentIndex - 1 + list.count) % list.count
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
        Task { await refreshNow() }
    }

    public func removeItem(_ item: WatchlistItem) {
        watchlist.removeAll { $0.symbol == item.symbol }
        if pinnedSymbol == item.symbol {
            pinnedSymbol = nil
        }
        if currentIndex >= watchlist.count {
            currentIndex = max(0, watchlist.count - 1)
        }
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
            return isDarkSurface ? Color.white.opacity(0.65) : .secondary
        }
        let isUp = changePercent > 0
        if upColorIsRed {
            return isUp ? Color(red: 0.96, green: 0.30, blue: 0.30) : Color(red: 0.18, green: 0.80, blue: 0.44)
        } else {
            return isUp ? Color(red: 0.18, green: 0.80, blue: 0.44) : Color(red: 0.96, green: 0.30, blue: 0.30)
        }
    }

    private func saveWatchlist() {
        if let encoded = try? JSONEncoder().encode(watchlist) {
            UserDefaults.standard.set(encoded, forKey: Keys.watchlist)
        }
    }
}
