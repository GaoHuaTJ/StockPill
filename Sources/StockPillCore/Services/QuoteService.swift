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

    /// 判断港股当前交易状态（Asia/Hong_Kong，周一至周五 09:30-12:00、13:00-16:00）
    public static func hkSession(at date: Date = Date()) -> MarketSession {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong") ?? .current

        let weekday = calendar.component(.weekday, from: date)
        guard (2...6).contains(weekday) else { return .closed }

        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        if (minutes >= 9 * 60 + 30 && minutes <= 12 * 60) ||
           (minutes >= 13 * 60 && minutes <= 16 * 60) {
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

    /// 是否处于全市场休市（非交易日/周末：A 股、港股、美股均休市）
    public static func isAllMarketsClosed(at date: Date = Date()) -> Bool {
        aShareSession(at: date) == .closed &&
        hkSession(at: date) == .closed &&
        usSession(at: date) == .closed
    }

    /// 按当前交易时段过滤展示标的（全市场休市切为 Hyperliquid 7×24 固定列表，交易日按活跃市场合并展示）
    public static func filteredWatchlist(from items: [WatchlistItem], at date: Date = Date()) -> [WatchlistItem] {
        if isAllMarketsClosed(at: date) {
            return WatchlistItem.nonTradingWatchlist
        }

        let aActive = aShareSession(at: date) != .closed
        let hkActive = hkSession(at: date) != .closed
        let uActive = usSession(at: date) != .closed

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

    /// 拉取全部自选股最新行情（全市场休市切至 Hyperliquid 7×24，交易日自动按市场分流与主备兜底）
    public func fetchAllQuotes(for items: [WatchlistItem], at date: Date = Date()) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }

        if MarketHours.isAllMarketsClosed(at: date) {
            return await hyperliquid.fetchQuotes(for: items)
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
