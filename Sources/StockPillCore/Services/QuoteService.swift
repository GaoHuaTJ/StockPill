import Foundation

/// 市场交易时段与休市降频判定工具
public enum MarketHours {
    /// 判断 A 股当前交易状态（Asia/Shanghai，周一至周五 09:15-11:30、13:00-15:05）
    public static func aShareSession(at date: Date = Date()) -> MarketSession {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current

        let weekday = calendar.component(.weekday, from: date)
        guard (2...6).contains(weekday) else { return .closed }

        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        if (minutes >= 9 * 60 + 15 && minutes <= 11 * 60 + 30) ||
           (minutes >= 13 * 60 && minutes <= 15 * 60 + 5) {
            return .regular
        }
        return .closed
    }

    /// 判断美股当前交易状态（America/New_York，含夜盘 20:00-03:50、盘前 04:00-09:30、盘中 09:30-16:00、盘后 16:00-20:00）
    public static func usSession(at date: Date = Date()) -> MarketSession {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current

        let weekday = calendar.component(.weekday, from: date)
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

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
        let hasUS = items.contains { $0.isUSMarket }

        if hasAShare && aShareSession(at: date) != .closed {
            return true
        }
        if hasUS && usSession(at: date) != .closed {
            return true
        }
        return false
    }

    /// 按当前交易时段过滤展示标的：
    /// - A 股盘中 + 美股夜盘同时活跃 -> 同时显示 A 股与美股
    /// - 仅 A 股交易时段 -> 仅返回 A 股（含 A 股指数）
    /// - 仅美股交易时段（含夜盘、盘前、盘中、盘后） -> 仅返回美股
    /// - 两市均休市或目标市场为空 -> 返回全部自选股
    public static func filteredWatchlist(from items: [WatchlistItem], at date: Date = Date()) -> [WatchlistItem] {
        let aActive = aShareSession(at: date) != .closed
        let uActive = usSession(at: date) != .closed

        if aActive && uActive {
            return items
        }
        if aActive && !uActive {
            let filtered = items.filter { $0.isAShareMarket }
            return filtered.isEmpty ? items : filtered
        }
        if uActive && !aActive {
            let filtered = items.filter { $0.isUSMarket }
            return filtered.isEmpty ? items : filtered
        }
        return items
    }

    /// 当前活跃市场时段描述（用于 UI 状态提示）
    public static func activeMarketLabel(at date: Date = Date()) -> String {
        let aActive = aShareSession(at: date) != .closed
        let uSession = usSession(at: date)
        let uActive = uSession != .closed

        if aActive && uActive {
            return "A股盘中 + 美股\(uSession.rawValue)"
        }
        if aActive && !uActive {
            return "A股时段 · 仅显示A股"
        }
        if uActive && !aActive {
            return "美股\(uSession.rawValue) · 仅显示美股"
        }
        return "休市时段 · 显示全部"
    }

    /// 计算有效刷新间隔：交易时段采用用户设定间隔，非交易时段自动降频至 60 秒省电
    public static func effectiveInterval(baseInterval: TimeInterval, items: [WatchlistItem], at date: Date = Date()) -> TimeInterval {
        if isAnyMarketActive(for: items, at: date) {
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

    public init() {
        let session = Self.makeEphemeralSession()
        self.eastMoney = EastMoneyProvider(session: session)
        self.tencent = TencentProvider(session: session)
        self.yahoo = YahooProvider(session: session)
        self.longbridge = LongbridgeProvider(session: session)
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

    /// 拉取全部自选股最新行情（自动按市场分流与主备兜底）
    public func fetchAllQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }

        let aShareItems = items.filter { $0.market == .aShare || ($0.market == .index && ($0.symbol.hasSuffix(".SH") || $0.symbol.hasSuffix(".SZ") || $0.symbol.hasSuffix(".BJ"))) }
        let usItems = items.filter { $0.market == .usStock || ($0.market == .index && !$0.symbol.hasSuffix(".SH") && !$0.symbol.hasSuffix(".SZ") && !$0.symbol.hasSuffix(".BJ")) }

        async let aShareTask = fetchAShareWithFallback(aShareItems)
        async let usTask = fetchUSWithFallback(usItems)

        let (aRes, usRes) = await (aShareTask, usTask)
        var merged = aRes
        for (k, v) in usRes {
            merged[k] = v
        }
        return merged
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

        // 若输入看起来像直接代码（纯数字或纯英文美股代码），且搜索列表未包含，则提供直接添加选项
        let normalized = SymbolNormalizer.normalize(trimmed)
        let isLikelyCode = trimmed.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "^") }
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
