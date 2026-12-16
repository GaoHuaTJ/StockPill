import Foundation

/// Yahoo Finance 美股与盘前/盘后数据源
public struct YahooProvider: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        let usItems = items.filter { $0.market == .usStock || $0.market == .crypto || ($0.market == .index && !$0.symbol.hasSuffix(".SH") && !$0.symbol.hasSuffix(".SZ") && !$0.symbol.hasSuffix(".BJ")) }
        guard !usItems.isEmpty else { return [:] }

        return await withTaskGroup(of: (String, StockQuote?).self, returning: [String: StockQuote].self) { group in
            for item in usItems {
                group.addTask {
                    let quote = await fetchSingleChartQuote(for: item)
                    return (item.symbol, quote)
                }
            }
            var dict: [String: StockQuote] = [:]
            for await (symbol, quote) in group {
                if let quote {
                    dict[symbol] = quote
                }
            }
            return dict
        }
    }

    private func fetchSingleChartQuote(for item: WatchlistItem) async -> StockQuote? {
        let encoded = item.symbol.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.symbol
        var components = URLComponents(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(encoded)")
        components?.queryItems = [
            URLQueryItem(name: "interval", value: "1m"),
            URLQueryItem(name: "range", value: "1d"),
            URLQueryItem(name: "includePrePost", value: "true")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseChartResponse(data: data, item: item)
        } catch {
            return nil
        }
    }

    /// 解析 Yahoo Finance v8 chart JSON（包含常规价与盘前/盘后价）
    public static func parseChartResponse(data: Data, item: WatchlistItem, now: Date = Date()) -> StockQuote? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let chart = json["chart"] as? [String: Any],
            let results = chart["result"] as? [[String: Any]],
            let first = results.first,
            let meta = first["meta"] as? [String: Any]
        else {
            return nil
        }

        let name = (meta["shortName"] as? String) ?? (meta["longName"] as? String) ?? item.name
        guard let regularPrice = doubleValue(meta["regularMarketPrice"]), regularPrice > 0 else {
            return nil
        }
        let prevClose = doubleValue(meta["chartPreviousClose"]) ?? doubleValue(meta["previousClose"]) ?? regularPrice
        let change = regularPrice - prevClose
        let changePercent = prevClose > 0 ? (change / prevClose) * 100 : 0

        // 加密货币为 7×24 小时全天候市场，不走美股盘前/盘后判断
        let session: MarketSession = item.market == .crypto ? .regular : detectSession(meta: meta, now: now)
        var extendedPrice: Double?
        var extendedChangePct: Double?

        if item.market != .crypto && (session == .preMarket || session == .postMarket) {
            if let latestExt = latestExtendedClose(from: first, meta: meta, session: session), latestExt > 0 {
                extendedPrice = latestExt
                if regularPrice > 0 {
                    extendedChangePct = ((latestExt - regularPrice) / regularPrice) * 100
                }
            }
        }

        return StockQuote(
            symbol: item.symbol,
            name: name,
            market: item.market,
            price: regularPrice,
            previousClose: prevClose,
            change: change,
            changePercent: changePercent,
            session: session,
            extendedPrice: extendedPrice,
            extendedChangePercent: extendedChangePct,
            updatedAt: now,
            source: "Yahoo"
        )
    }

    private static func detectSession(meta: [String: Any], now: Date) -> MarketSession {
        guard let periods = meta["currentTradingPeriod"] as? [String: Any] else {
            return MarketHours.usSession(at: now)
        }
        let ts = now.timeIntervalSince1970

        if let pre = periods["pre"] as? [String: Any],
           let start = doubleValue(pre["start"]),
           let end = doubleValue(pre["end"]),
           ts >= start && ts < end {
            return .preMarket
        }
        if let regular = periods["regular"] as? [String: Any],
           let start = doubleValue(regular["start"]),
           let end = doubleValue(regular["end"]),
           ts >= start && ts < end {
            return .regular
        }
        if let post = periods["post"] as? [String: Any],
           let start = doubleValue(post["start"]),
           let end = doubleValue(post["end"]),
           ts >= start && ts < end {
            return .postMarket
        }
        return .closed
    }

    private static func latestExtendedClose(from result: [String: Any], meta: [String: Any], session: MarketSession) -> Double? {
        guard
            let timestamps = result["timestamp"] as? [Double],
            let indicators = result["indicators"] as? [String: Any],
            let quotes = indicators["quote"] as? [[String: Any]],
            let closes = quotes.first?["close"] as? [Any],
            let periods = meta["currentTradingPeriod"] as? [String: Any]
        else {
            return nil
        }

        let periodKey = (session == .preMarket) ? "pre" : "post"
        guard
            let period = periods[periodKey] as? [String: Any],
            let start = doubleValue(period["start"]),
            let end = doubleValue(period["end"])
        else {
            return nil
        }

        let count = min(timestamps.count, closes.count)
        for i in stride(from: count - 1, through: 0, by: -1) {
            let ts = timestamps[i]
            if ts >= start && ts <= end, let val = doubleValue(closes[i]) {
                return val
            }
        }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
}
