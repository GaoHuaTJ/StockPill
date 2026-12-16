import Foundation

/// 东方财富行情与搜索数据源（主源：A股与指数实时行情 + 模糊搜索）
public struct EastMoneyProvider: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// 批量拉取 A 股 / 港股 / 指数行情
    public func fetchQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        let targetItems = items.filter { $0.isAShareMarket || $0.isHKMarket }
        guard !targetItems.isEmpty else { return [:] }

        var secIdToItem: [String: WatchlistItem] = [:]
        var secIds: [String] = []
        for item in targetItems {
            if let secId = SymbolNormalizer.eastMoneySecId(for: item.symbol) {
                secIdToItem[secId] = item
                secIds.append(secId)
            }
        }
        guard !secIds.isEmpty else { return [:] }

        var components = URLComponents(string: "https://push2.eastmoney.com/api/qt/ulist.np/get")
        components?.queryItems = [
            URLQueryItem(name: "fltt", value: "2"),
            URLQueryItem(name: "invt", value: "2"),
            URLQueryItem(name: "fields", value: "f2,f3,f4,f12,f13,f14,f18"),
            URLQueryItem(name: "secids", value: secIds.joined(separator: ","))
        ]
        guard let url = components?.url else { return [:] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return [:]
            }
            return Self.parseBatchResponse(data: data, itemsBySymbol: Dictionary(uniqueKeysWithValues: targetItems.map { ($0.symbol, $0) }))
        } catch {
            return [:]
        }
    }

    /// 解析东方财富批量行情 JSON（提取为纯函数便于单元测试）
    public static func parseBatchResponse(data: Data, itemsBySymbol: [String: WatchlistItem]) -> [String: StockQuote] {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let dataObj = json["data"] as? [String: Any],
            let diff = dataObj["diff"] as? [[String: Any]]
        else {
            return [:]
        }

        var result: [String: StockQuote] = [:]
        for row in diff {
            guard let rawCode = row["f12"] as? String else { continue }
            let marketNum = (row["f13"] as? Int) ?? (row["f13"] as? String).flatMap(Int.init) ?? 0
            let symbol: String
            if marketNum == 1 {
                symbol = "\(rawCode.uppercased()).SH"
            } else if marketNum == 116 {
                symbol = SymbolNormalizer.normalize(rawCode, marketHint: .hkStock)
            } else {
                // 0 可能为深市或北交所，按代码规则区分
                let normalized = SymbolNormalizer.normalize(rawCode)
                symbol = normalized.hasSuffix(".BJ") ? normalized : "\(rawCode.uppercased()).SZ"
            }
            let name = (row["f14"] as? String) ?? itemsBySymbol[symbol]?.name ?? symbol

            let prevClose = doubleValue(row["f18"]) ?? 0
            let price = doubleValue(row["f2"]) ?? prevClose
            guard price > 0 else { continue }

            let change = doubleValue(row["f4"]) ?? (prevClose > 0 ? price - prevClose : 0)
            let changePct = doubleValue(row["f3"]) ?? (prevClose > 0 ? (price - prevClose) / prevClose * 100 : 0)
            let itemMarket = itemsBySymbol[symbol]?.market ?? SymbolNormalizer.inferMarket(from: symbol)
            let session = symbol.hasSuffix(".HK") ? MarketHours.hkSession() : MarketHours.aShareSession()

            result[symbol] = StockQuote(
                symbol: symbol,
                name: name,
                market: itemMarket,
                price: price,
                previousClose: prevClose,
                change: change,
                changePercent: changePct,
                session: session,
                source: "EastMoney"
            )
        }
        return result
    }

    /// 模糊搜索（支持证券代码、中文名称、拼音首字母）
    public func search(query: String) async -> [StockSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://searchapi.eastmoney.com/api/suggest/get")
        components?.queryItems = [
            URLQueryItem(name: "input", value: trimmed),
            URLQueryItem(name: "type", value: "14"),
            URLQueryItem(name: "token", value: "D43BF722C8E33BDC906FB84D85E756E8"),
            URLQueryItem(name: "count", value: "12")
        ]
        guard let url = components?.url else { return [] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            return Self.parseSearchResponse(data: data)
        } catch {
            return []
        }
    }

    public static func parseSearchResponse(data: Data) -> [StockSearchResult] {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let table = json["QuotationCodeTable"] as? [String: Any],
            let rows = table["Data"] as? [[String: Any]]
        else {
            return []
        }

        var results: [StockSearchResult] = []
        var seen: Set<String> = []

        for row in rows {
            guard
                let code = row["Code"] as? String,
                let name = row["Name"] as? String
            else { continue }

            let mktNum = (row["MktNum"] as? String) ?? ""
            let secType = (row["SecurityTypeName"] as? String) ?? ""
            let isIndex = secType.contains("指数")

            let symbol: String
            let market: MarketType

            switch mktNum {
            case "1":
                symbol = "\(code.uppercased()).SH"
                market = isIndex ? .index : .aShare
            case "0":
                let norm = SymbolNormalizer.normalize(code)
                symbol = norm.hasSuffix(".BJ") ? norm : "\(code.uppercased()).SZ"
                market = isIndex ? .index : .aShare
            case "105", "106", "107":
                symbol = code.uppercased()
                market = isIndex ? .index : .usStock
            case "116":
                symbol = SymbolNormalizer.normalize(code, marketHint: .hkStock)
                market = isIndex ? .index : .hkStock
            default:
                if secType.contains("美") {
                    symbol = code.uppercased()
                    market = .usStock
                } else if secType.contains("港") {
                    symbol = SymbolNormalizer.normalize(code, marketHint: .hkStock)
                    market = isIndex ? .index : .hkStock
                } else {
                    continue
                }
            }

            guard !seen.contains(symbol) else { continue }
            seen.insert(symbol)

            results.append(StockSearchResult(
                symbol: symbol,
                name: name,
                market: market,
                isIndex: isIndex
            ))
        }
        return results
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String, s != "-", let d = Double(s) { return d }
        return nil
    }
}
