import Foundation

/// 长桥市场交易日历缓存（YYYYMMDD，用于识别法定节假日休市）
public struct TradingDayCalendar: Codable, Sendable, Equatable {
    public let cnTradeDays: Set<String>
    public let hkTradeDays: Set<String>
    public let usTradeDays: Set<String>
    public let fetchedAt: Date
    public let coveredDates: Set<String>

    public init(
        cnTradeDays: Set<String>,
        hkTradeDays: Set<String>,
        usTradeDays: Set<String>,
        fetchedAt: Date = Date(),
        coveredDates: Set<String> = []
    ) {
        self.cnTradeDays = cnTradeDays
        self.hkTradeDays = hkTradeDays
        self.usTradeDays = usTradeDays
        self.fetchedAt = fetchedAt
        self.coveredDates = coveredDates
    }
}

/// 长桥 OpenAPI 行情数据源（支持美股盘前/盘中/盘后/夜盘全时段及交易日历）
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

    /// 拉取 CN / HK / US 最近数日交易日历（POST /v1/quote/markets/trading-days）
    public func fetchTradingDayCalendar(now: Date = Date()) async -> TradingDayCalendar? {
        guard let auth = await oauthManager.validAccessToken(),
              let url = URL(string: "\(auth.region.baseURL)/v1/quote/markets/trading-days") else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd"

        let begDate = now.addingTimeInterval(-2 * 86400)
        let endDate = now.addingTimeInterval(25 * 86400)
        let begStr = formatter.string(from: begDate)
        let endStr = formatter.string(from: endDate)

        var covered: Set<String> = []
        for offset in -2...25 {
            covered.insert(formatter.string(from: now.addingTimeInterval(Double(offset) * 86400)))
        }

        async let cnDays = fetchMarketTradingDays(url: url, token: auth.token, market: "CN", begDay: begStr, endDay: endStr)
        async let hkDays = fetchMarketTradingDays(url: url, token: auth.token, market: "HK", begDay: begStr, endDay: endStr)
        async let usDays = fetchMarketTradingDays(url: url, token: auth.token, market: "US", begDay: begStr, endDay: endStr)

        let (cn, hk, us) = await (cnDays, hkDays, usDays)
        guard cn != nil || hk != nil || us != nil else { return nil }

        return TradingDayCalendar(
            cnTradeDays: cn ?? [],
            hkTradeDays: hk ?? [],
            usTradeDays: us ?? [],
            fetchedAt: now,
            coveredDates: covered
        )
    }

    private func fetchMarketTradingDays(
        url: URL,
        token: String,
        market: String,
        begDay: String,
        endDay: String
    ) async -> Set<String>? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 6
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "market": market,
            "beg_day": begDay,
            "end_day": endDay
        ])

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return nil
            }
            return Self.parseTradingDaysResponse(data: data)
        } catch {
            return nil
        }
    }

    /// 解析长桥 `/v1/quote/markets/trading-days` 响应（合并常规交易日与半日市）
    public static func parseTradingDaysResponse(data: Data) -> Set<String>? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let payload = (json["data"] as? [String: Any]) ?? json
        let fullDays = payload["trade_day"] as? [String]
        let halfDays = payload["half_trade_day"] as? [String]
        guard fullDays != nil || halfDays != nil else { return nil }

        var combined = Set<String>()
        if let fullDays { combined.formUnion(fullDays) }
        if let halfDays { combined.formUnion(halfDays) }
        return combined
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String, let d = Double(s) { return d }
        return nil
    }
}
