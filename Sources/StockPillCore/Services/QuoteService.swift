import Foundation
import os

/// 市场交易时段与休市降频判定工具
public enum MarketHours {
    private static let calendarDefaultsKey = "StockPill.longbridge.tradingCalendar"
    private static let calendarStore = OSAllocatedUnfairLock<TradingDayCalendar?>(initialState: loadPersistedCalendar())

    /// 复用静态日历与时区实例，避免高频调用 MarketHours 产生大量短命临时对象
    private static let shanghaiCalendar: Calendar = makeCalendar(timeZoneId: "Asia/Shanghai")
    private static let hongKongCalendar: Calendar = makeCalendar(timeZoneId: "Asia/Hong_Kong")
    private static let newYorkCalendar: Calendar = makeCalendar(timeZoneId: "America/New_York")

    private static func makeCalendar(timeZoneId: String) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timeZoneId) ?? .current
        return cal
    }

    public static func setTradingCalendar(_ calendar: TradingDayCalendar?) {
        calendarStore.withLock { $0 = calendar }
        if let calendar, let data = try? JSONEncoder().encode(calendar) {
            UserDefaults.standard.set(data, forKey: calendarDefaultsKey)
        } else if calendar == nil {
            UserDefaults.standard.removeObject(forKey: calendarDefaultsKey)
        }
    }

    public static func currentTradingCalendar() -> TradingDayCalendar? {
        calendarStore.withLock { $0 }
    }

    private static func loadPersistedCalendar() -> TradingDayCalendar? {
        guard let data = UserDefaults.standard.data(forKey: calendarDefaultsKey) else { return nil }
        return try? JSONDecoder().decode(TradingDayCalendar.self, from: data)
    }

    private static func yyyymmdd(from date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let y = c.year ?? 0
        let m = c.month ?? 0
        let d = c.day ?? 0
        return "\(y)\(m < 10 ? "0" : "")\(m)\(d < 10 ? "0" : "")\(d)"
    }

    /// 判断 A 股当前交易状态（Asia/Shanghai，09:15-11:30、13:00-15:05；若已同步长桥交易日历则自动剔除节假日）
    public static func aShareSession(at date: Date = Date(), calendar overrideCalendar: TradingDayCalendar? = nil) -> MarketSession {
        let calendar = shanghaiCalendar

        let cal = overrideCalendar ?? currentTradingCalendar()
        if let cal, !cal.cnTradeDays.isEmpty {
            let todayKey = yyyymmdd(from: date, calendar: calendar)
            if cal.coveredDates.isEmpty || cal.coveredDates.contains(todayKey) {
                guard cal.cnTradeDays.contains(todayKey) else { return .closed }
            } else {
                let weekday = calendar.component(.weekday, from: date)
                guard (2...6).contains(weekday) else { return .closed }
            }
        } else {
            let weekday = calendar.component(.weekday, from: date)
            guard (2...6).contains(weekday) else { return .closed }
        }

        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        if (minutes >= 9 * 60 + 15 && minutes <= 11 * 60 + 30) ||
           (minutes >= 13 * 60 && minutes <= 15 * 60 + 5) {
            return .regular
        }
        return .closed
    }

    /// 判断港股当前交易状态（Asia/Hong_Kong，09:30-12:00、13:00-16:00；若已同步长桥交易日历则自动剔除节假日）
    public static func hkSession(at date: Date = Date(), calendar overrideCalendar: TradingDayCalendar? = nil) -> MarketSession {
        let calendar = hongKongCalendar

        let cal = overrideCalendar ?? currentTradingCalendar()
        if let cal, !cal.hkTradeDays.isEmpty {
            let todayKey = yyyymmdd(from: date, calendar: calendar)
            if cal.coveredDates.isEmpty || cal.coveredDates.contains(todayKey) {
                guard cal.hkTradeDays.contains(todayKey) else { return .closed }
            } else {
                let weekday = calendar.component(.weekday, from: date)
                guard (2...6).contains(weekday) else { return .closed }
            }
        } else {
            let weekday = calendar.component(.weekday, from: date)
            guard (2...6).contains(weekday) else { return .closed }
        }

        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        if (minutes >= 9 * 60 + 30 && minutes <= 12 * 60) ||
           (minutes >= 13 * 60 && minutes <= 16 * 60) {
            return .regular
        }
        return .closed
    }

    /// 判断美股当前交易状态（America/New_York，含夜盘/盘前/盘中/盘后；若已同步长桥交易日历则自动剔除美股节假日）
    public static func usSession(at date: Date = Date(), calendar overrideCalendar: TradingDayCalendar? = nil) -> MarketSession {
        let calendar = newYorkCalendar

        let weekday = calendar.component(.weekday, from: date)
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        let cal = overrideCalendar ?? currentTradingCalendar()
        if let cal, !cal.usTradeDays.isEmpty {
            let todayKey = yyyymmdd(from: date, calendar: calendar)
            let tomorrowDate = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86400)
            let tomorrowKey = yyyymmdd(from: tomorrowDate, calendar: calendar)
            let isCovered = cal.coveredDates.isEmpty || (cal.coveredDates.contains(todayKey) && cal.coveredDates.contains(tomorrowKey))

            if isCovered {
                if minutes >= 20 * 60 {
                    return cal.usTradeDays.contains(tomorrowKey) ? .overnight : .closed
                }
                guard cal.usTradeDays.contains(todayKey) else { return .closed }
                if minutes < 3 * 60 + 55 {
                    return .overnight
                } else if minutes >= 4 * 60 && minutes < 9 * 60 + 30 {
                    return .preMarket
                } else if minutes >= 9 * 60 + 30 && minutes < 16 * 60 {
                    return .regular
                } else if minutes >= 16 * 60 && minutes < 20 * 60 {
                    return .postMarket
                }
                return .closed
            }
        }

        // 周六全天休市
        if weekday == 7 { return .closed }
        // 周日 20:00 起开启夜盘
        if weekday == 1 {
            return minutes >= 20 * 60 ? .overnight : .closed
        }
        // 周五 20:00 起进入周末休市
        if weekday == 6 && minutes >= 20 * 60 {
            return .closed
        }

        if minutes < 3 * 60 + 55 {
            return .overnight
        } else if minutes >= 4 * 60 && minutes < 9 * 60 + 30 {
            return .preMarket
        } else if minutes >= 9 * 60 + 30 && minutes < 16 * 60 {
            return .regular
        } else if minutes >= 16 * 60 && minutes < 20 * 60 {
            return .postMarket
        } else if minutes >= 20 * 60 {
            return .overnight
        }
        return .closed
    }

    /// 当前是否有任意关注市场处于活跃交易时段
    public static func isAnyMarketActive(for items: [WatchlistItem], at date: Date = Date()) -> Bool {
        let hasAShare = items.contains { $0.isAShareMarket }
        let hasHK = items.contains { $0.isHKMarket }
        let hasUS = items.contains { $0.isUSMarket }
        let hasCrypto = items.contains { $0.isCryptoMarket }

        if hasCrypto {
            return true
        }
        if hasAShare && aShareSession(at: date) != .closed {
            return true
        }
        if hasHK && hkSession(at: date) != .closed {
            return true
        }
        if hasUS && usSession(at: date) != .closed {
            return true
        }
        return false
    }

    /// 是否处于全市场休市（非交易日/周末/节假日：A 股、港股、美股均休市）
    public static func isAllMarketsClosed(at date: Date = Date(), calendar overrideCalendar: TradingDayCalendar? = nil) -> Bool {
        aShareSession(at: date, calendar: overrideCalendar) == .closed &&
        hkSession(at: date, calendar: overrideCalendar) == .closed &&
        usSession(at: date, calendar: overrideCalendar) == .closed
    }

    /// 按当前交易时段过滤展示标的（全市场休市切为 Hyperliquid 7×24 固定列表并保留用户自选加密货币）
    public static func filteredWatchlist(from items: [WatchlistItem], at date: Date = Date(), calendar overrideCalendar: TradingDayCalendar? = nil) -> [WatchlistItem] {
        let aActive = aShareSession(at: date, calendar: overrideCalendar) != .closed
        let hkActive = hkSession(at: date, calendar: overrideCalendar) != .closed
        let uActive = usSession(at: date, calendar: overrideCalendar) != .closed

        if !aActive && !hkActive && !uActive {
            var list = WatchlistItem.nonTradingWatchlist
            let existing = Set(list.map(\.symbol))
            for item in items where item.isCryptoMarket && !existing.contains(item.symbol) {
                list.append(item)
            }
            return list
        }

        let activeItems = items.filter { item in
            (item.isAShareMarket && aActive) ||
            (item.isHKMarket && hkActive) ||
            (item.isUSMarket && uActive) ||
            item.isCryptoMarket
        }
        return activeItems.isEmpty ? items : activeItems
    }

    /// 当前活跃市场时段描述（用于 UI 状态提示）
    public static func activeMarketLabel(at date: Date = Date()) -> String {
        let aActive = aShareSession(at: date) != .closed
        let hkActive = hkSession(at: date) != .closed
        let uSession = usSession(at: date)
        let uActive = uSession != .closed

        var parts: [String] = []
        if aActive { parts.append("A股") }
        if hkActive { parts.append("港股") }
        if uActive { parts.append("美股\(uSession.rawValue)") }

        if parts.isEmpty {
            return "休市时段 · Hyperliquid 7×24"
        }
        if parts.count == 1 {
            return "\(parts[0]) · 仅显示\(parts[0].hasPrefix("美股") ? "美股" : parts[0])"
        }
        return parts.joined(separator: " + ")
    }

    /// 计算有效刷新间隔：交易时段与非交易日 Hyperliquid 7×24 均采用用户设定间隔
    public static func effectiveInterval(baseInterval: TimeInterval, items: [WatchlistItem], at date: Date = Date()) -> TimeInterval {
        if isAllMarketsClosed(at: date) || isAnyMarketActive(for: items, at: date) {
            return max(1, min(30, baseInterval))
        }
        return max(60, baseInterval)
    }
}

/// 多源行情调度服务
public actor QuoteService {
    private let eastMoney: EastMoneyProvider
    private let tencent: TencentProvider
    private let yahoo: YahooProvider
    private let longbridge: LongbridgeProvider
    private let hyperliquid: HyperliquidProvider
    private let createdAt = Date()
    private var lastCalendarAttemptAt: Date?

    public init() {
        let session = Self.makeEphemeralSession()
        self.eastMoney = EastMoneyProvider(session: session)
        self.tencent = TencentProvider(session: session)
        self.yahoo = YahooProvider(session: session)
        self.longbridge = LongbridgeProvider(session: session)
        self.hyperliquid = HyperliquidProvider(session: session)
    }

    /// 零缓存瞬态 URLSession，避免高频轮询在内存和磁盘堆积 URLCache
    private static func makeEphemeralSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpMaximumConnectionsPerHost = 4
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }

    /// 拉取全部自选股最新行情（全市场休市切至 Hyperliquid 7×24 + 自选加密货币，交易日自动按市场分流与主备兜底）
    public func fetchAllQuotes(for items: [WatchlistItem], at date: Date = Date()) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }

        // 后台异步按需同步长桥交易日历（24h 持久化缓存），绝不阻塞首屏行情加载
        Task {
            await self.refreshTradingCalendarIfNeeded(at: date)
        }

        if MarketHours.isAllMarketsClosed(at: date) {
            let cryptoItems = items.filter { $0.isCryptoMarket }
            let hlItems = items.filter { !$0.isCryptoMarket }
            async let hlTask = hyperliquid.fetchQuotes(for: hlItems)
            async let cryptoTask = yahoo.fetchQuotes(for: cryptoItems)
            let (hlRes, cryptoRes) = await (hlTask, cryptoTask)
            var merged = hlRes
            for (k, v) in cryptoRes { merged[k] = v }
            return merged
        }

        let aShareItems = items.filter { $0.isAShareMarket }
        let hkItems = items.filter { $0.isHKMarket }
        let usItems = items.filter { $0.isUSMarket }
        let cryptoItems = items.filter { $0.isCryptoMarket }

        async let aShareTask = fetchAShareWithFallback(aShareItems)
        async let hkTask = fetchHKWithFallback(hkItems)
        async let usTask = fetchUSWithFallback(usItems)
        async let cryptoTask = yahoo.fetchQuotes(for: cryptoItems)

        let (aRes, hkRes, usRes, cryptoRes) = await (aShareTask, hkTask, usTask, cryptoTask)
        var merged = aRes
        for (k, v) in hkRes { merged[k] = v }
        for (k, v) in usRes { merged[k] = v }
        for (k, v) in cryptoRes { merged[k] = v }
        return merged
    }

    private func refreshTradingCalendarIfNeeded(at date: Date) async {
        // 避开冷启动前 12 秒窗口，确保首轮行情占满连接池快速展示
        guard date.timeIntervalSince(createdAt) >= 12 else {
            return
        }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd"
        let todayUTC = formatter.string(from: date)

        if let existing = MarketHours.currentTradingCalendar(),
           date.timeIntervalSince(existing.fetchedAt) < 7 * 24 * 3600,
           existing.coveredDates.isEmpty || existing.coveredDates.contains(todayUTC) {
            return
        }
        if let lastAttempt = lastCalendarAttemptAt,
           date.timeIntervalSince(lastAttempt) < 30 * 60 {
            return
        }
        lastCalendarAttemptAt = date
        if let fetched = await longbridge.fetchTradingDayCalendar(now: date) {
            MarketHours.setTradingCalendar(fetched)
        }
    }

    private func fetchHKWithFallback(_ items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }
        var result = await longbridge.fetchQuotes(for: items)
        var missing = items.filter { result[$0.symbol] == nil }
        if !missing.isEmpty {
            let emRes = await eastMoney.fetchQuotes(for: missing)
            for (k, v) in emRes { result[k] = v }
        }
        missing = items.filter { result[$0.symbol] == nil }
        if !missing.isEmpty {
            let tcRes = await tencent.fetchQuotes(for: missing)
            for (k, v) in tcRes { result[k] = v }
        }
        return result
    }

    private func fetchAShareWithFallback(_ items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }
        var result = await eastMoney.fetchQuotes(for: items)
        let missing = items.filter { result[$0.symbol] == nil }
        if !missing.isEmpty {
            let fallback = await tencent.fetchQuotes(for: missing)
            for (k, v) in fallback {
                result[k] = v
            }
        }
        return result
    }

    private func fetchUSWithFallback(_ items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }
        // 若已授权长桥 OAuth，优先使用长桥（含夜盘/盘前/盘后全时段）
        var result = await longbridge.fetchQuotes(for: items)
        var missing = items.filter { result[$0.symbol] == nil }
        if !missing.isEmpty {
            let yahooRes = await yahoo.fetchQuotes(for: missing)
            for (k, v) in yahooRes {
                result[k] = v
            }
        }
        missing = items.filter { result[$0.symbol] == nil }
        if !missing.isEmpty {
            let fallback = await tencent.fetchQuotes(for: missing)
            for (k, v) in fallback {
                result[k] = v
            }
        }
        return result
    }

    /// 模糊搜索标的（支持代码、中文名、拼音首字母），并附带直接代码输入兜底
    public func search(query: String) async -> [StockSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results = await eastMoney.search(query: trimmed)

        // 内置主流加密货币快捷匹配（支持输入 BTC / 比特币 / BTC-USD 等）
        let lowerQuery = trimmed.lowercased()
        let cryptoCatalog: [(symbol: String, name: String, aliases: [String])] = [
            ("BTC-USD", "比特币 Bitcoin", ["btc", "btcusd", "btc-usd", "bitcoin", "比特币"]),
            ("ETH-USD", "以太坊 Ethereum", ["eth", "ethusd", "eth-usd", "ethereum", "以太坊"]),
            ("SOL-USD", "Solana", ["sol", "solusd", "sol-usd", "solana"]),
            ("DOGE-USD", "狗狗币 Dogecoin", ["doge", "dogeusd", "doge-usd", "dogecoin", "狗狗币"]),
            ("XRP-USD", "瑞波币 XRP", ["xrp", "xrpusd", "xrp-usd", "ripple", "瑞波币"]),
            ("BNB-USD", "币安币 BNB", ["bnb", "bnbusd", "bnb-usd", "币安币"])
        ]
        var cryptoMatches: [StockSearchResult] = []
        for entry in cryptoCatalog {
            if entry.aliases.contains(where: { $0.contains(lowerQuery) || lowerQuery == $0 }) {
                cryptoMatches.append(StockSearchResult(
                    symbol: entry.symbol,
                    name: entry.name,
                    market: .crypto,
                    isIndex: false
                ))
            }
        }
        if !cryptoMatches.isEmpty {
            let matchedSymbols = Set(cryptoMatches.map(\.symbol))
            results.removeAll { matchedSymbols.contains($0.symbol) }
            results.insert(contentsOf: cryptoMatches, at: 0)
        }

        // 若输入看起来像直接代码（纯数字或纯英文美股/加密代码），且搜索列表未包含，则提供直接添加选项
        let normalized = SymbolNormalizer.normalize(trimmed)
        let isLikelyCode = trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "^" || $0 == "-") }
        if isLikelyCode && !results.contains(where: { $0.symbol == normalized }) {
            let market = SymbolNormalizer.inferMarket(from: normalized)
            results.append(StockSearchResult(
                symbol: normalized,
                name: normalized,
                market: market,
                isIndex: normalized.hasPrefix("^")
            ))
        }
        return results
    }
}
