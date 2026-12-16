import Foundation

/// Hyperliquid xyz 市场 7×24 永续报价数据源（用于全市场休市时段自动回退）
public struct HyperliquidProvider: Sendable {
    private let session: URLSession
    private let endpoint = URL(string: "https://api.hyperliquid.xyz/info")!

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{\"type\":\"metaAndAssetCtxs\",\"dex\":\"xyz\"}".utf8)

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return [:]
            }
            return Self.parseResponse(data: data, items: items)
        } catch {
            return [:]
        }
    }

    /// 解析 Hyperliquid metaAndAssetCtxs 响应：[meta, assetCtxs]
    public static func parseResponse(data: Data, items: [WatchlistItem], now: Date = Date()) -> [String: StockQuote] {
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
            root.count >= 2,
            let meta = root[0] as? [String: Any],
            let universe = meta["universe"] as? [[String: Any]],
            let assetCtxs = root[1] as? [[String: Any]]
        else {
            return [:]
        }

        // 建立标准化代码索引（去除 "xyz:" 前缀并统一大写）
        var ctxByTicker: [String: [String: Any]] = [:]
        let pairCount = min(universe.count, assetCtxs.count)
        for index in 0..<pairCount {
            guard let rawName = universe[index]["name"] as? String else { continue }
            let cleanName = rawName
                .replacingOccurrences(of: "xyz:", with: "", options: .caseInsensitive)
                .uppercased()
            ctxByTicker[cleanName] = assetCtxs[index]
        }

        var result: [String: StockQuote] = [:]
        for item in items {
            let matched = resolveContext(for: item.symbol, in: ctxByTicker)
            guard let ctx = matched.ctx else { continue }

            guard let price = doubleValue(ctx["markPx"]) ?? doubleValue(ctx["midPx"]) ?? doubleValue(ctx["oraclePx"]),
                  price > 0 else {
                continue
            }

            let prevDayPx = doubleValue(ctx["prevDayPx"]) ?? price
            let change = price - prevDayPx
            let changePercent = prevDayPx > 0 ? (change / prevDayPx) * 100 : 0

            let displayName: String
            if item.symbol == "QQQ" && matched.matchedTicker == "XYZ100" {
                displayName = "QQQ (XYZ100)"
            } else {
                displayName = item.name
            }

            result[item.symbol] = StockQuote(
                symbol: item.symbol,
                name: displayName,
                market: item.market,
                price: price,
                previousClose: prevDayPx,
                change: change,
                changePercent: changePercent,
                session: .hyperliquid7x24,
                updatedAt: now,
                source: "Hyperliquid"
            )
        }
        return result
    }

    private static func resolveContext(
        for symbol: String,
        in ctxByTicker: [String: [String: Any]]
    ) -> (matchedTicker: String?, ctx: [String: Any]?) {
        let upper = symbol.uppercased()
        let candidates: [String]
        switch upper {
        case "QQQ":
            candidates = ["QQQ", "XYZ100"]
        case "SPCX":
            candidates = ["SPCX", "SPACEX"]
        default:
            candidates = [upper]
        }

        for candidate in candidates {
            if let ctx = ctxByTicker[candidate] {
                return (candidate, ctx)
            }
        }
        return (nil, nil)
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let s = any as? String { return Double(s) }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
}
