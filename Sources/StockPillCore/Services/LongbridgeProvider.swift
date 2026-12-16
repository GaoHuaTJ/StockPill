import Foundation

/// 长桥 OpenAPI 行情数据源（支持美股盘前/盘中/盘后/夜盘全时段）
public struct LongbridgeProvider: Sendable {
    private let session: URLSession
    private let oauthManager: LongbridgeOAuthManager

    public init(
        session: URLSession = .shared,
        oauthManager: LongbridgeOAuthManager = .shared
    ) {
        self.session = session
        self.oauthManager = oauthManager
    }

    public func fetchQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        let targetItems = items.filter { ($0.isUSMarket || $0.isHKMarket) && !$0.symbol.hasPrefix("^") }
        guard !targetItems.isEmpty,
              let auth = await oauthManager.validAccessToken() else {
            return [:]
        }

        let lbSymbols = targetItems.map { Self.longbridgeSymbol(for: $0.symbol) }
        guard let url = URL(string: "\(auth.region.baseURL)/v1/quote/quotes") else { return [:] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("Bearer \(auth.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["symbol": lbSymbols])

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return [:]
            }
            let itemsBySymbol = Dictionary(uniqueKeysWithValues: targetItems.map { ($0.symbol, $0) })
            return Self.parseQuotesResponse(data: data, itemsBySymbol: itemsBySymbol)
        } catch {
            return [:]
        }
    }

    public static func longbridgeSymbol(for symbol: String) -> String {
        let upper = symbol.uppercased()
        if upper.hasSuffix(".SH") || upper.hasSuffix(".SZ") || upper.hasSuffix(".BJ") || upper.hasSuffix(".HK") || upper.hasSuffix(".US") {
            return upper
        }
        return "\(upper).US"
    }

    /// 解析长桥 `/v1/quote/quotes` 响应（含盘前、盘后与夜盘字段）
    public static func parseQuotesResponse(
        data: Data,
        itemsBySymbol: [String: WatchlistItem],
        now: Date = Date()
    ) -> [String: StockQuote] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }

        let quoteArray: [[String: Any]]?
        if let dataObj = json["data"] as? [String: Any], let arr = dataObj["secu_quote"] as? [[String: Any]] {
            quoteArray = arr
        } else if let arr = json["secu_quote"] as? [[String: Any]] {
            quoteArray = arr
        } else {
            quoteArray = nil
        }

        guard let rows = quoteArray else { return [:] }

        var result: [String: StockQuote] = [:]
        let currentSession = MarketHours.usSession(at: now)

        for row in rows {
            guard let rawSymbol = row["symbol"] as? String else { continue }
            let normalizedSymbol: String
            if rawSymbol.hasSuffix(".US") {
                normalizedSymbol = String(rawSymbol.dropLast(3))
            } else if rawSymbol.hasSuffix(".HK") {
                normalizedSymbol = SymbolNormalizer.normalize(rawSymbol, marketHint: .hkStock)
            } else {
                normalizedSymbol = rawSymbol
            }
            let item = itemsBySymbol[normalizedSymbol]
            let name = item?.name ?? normalizedSymbol
            let isHK = normalizedSymbol.hasSuffix(".HK") || (item?.isHKMarket ?? false)

            guard let regularPrice = doubleValue(row["last_done"]), regularPrice > 0 else { continue }
            let prevClose = doubleValue(row["prev_close"]) ?? regularPrice
            let change = regularPrice - prevClose
            let changePercent = prevClose > 0 ? (change / prevClose) * 100 : 0

            var extPrice: Double?
            var extChangePct: Double?
            let itemSession = isHK ? MarketHours.hkSession(at: now) : currentSession

            if !isHK {
                let extDict: [String: Any]?
                switch currentSession {
                case .preMarket:
                    extDict = row["pre_market_quote"] as? [String: Any]
                case .postMarket:
                    extDict = row["post_market_quote"] as? [String: Any]
                case .overnight:
                    extDict = (row["over_night_quote"] as? [String: Any]) ?? (row["overnight_quote"] as? [String: Any])
                case .regular, .hyperliquid7x24, .closed:
                    extDict = nil
                }

                if let extDict, let p = doubleValue(extDict["last_done"]), p > 0 {
                    extPrice = p
                    let base = doubleValue(extDict["prev_close"]) ?? regularPrice
                    if base > 0 {
                        extChangePct = ((p - base) / base) * 100
                    }
                }
            }

            result[normalizedSymbol] = StockQuote(
                symbol: normalizedSymbol,
                name: name,
                market: item?.market ?? (isHK ? .hkStock : .usStock),
                price: regularPrice,
                previousClose: prevClose,
                change: change,
                changePercent: changePercent,
                session: itemSession,
                extendedPrice: extPrice,
                extendedChangePercent: extChangePct,
                updatedAt: now,
                source: "Longbridge"
            )
        }
        return result
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String, let d = Double(s) { return d }
        return nil
    }
}
