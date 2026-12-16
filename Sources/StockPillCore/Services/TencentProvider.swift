import Foundation

/// 腾讯行情备用数据源（支持 A 股、指数与美股兜底）
public struct TencentProvider: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchQuotes(for items: [WatchlistItem]) async -> [String: StockQuote] {
        guard !items.isEmpty else { return [:] }

        var codeToItem: [String: WatchlistItem] = [:]
        var tencentCodes: [String] = []
        for item in items {
            let tCode = SymbolNormalizer.tencentCode(for: item.symbol)
            codeToItem[tCode] = item
            tencentCodes.append(tCode)
        }

        let urlString = "https://qt.gtimg.cn/q=\(tencentCodes.joined(separator: ","))"
        guard let url = URL(string: urlString) else { return [:] }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return [:]
            }
            let gbkEncoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            let text = String(data: data, encoding: gbkEncoding) ?? String(data: data, encoding: .utf8) ?? ""
            return Self.parseResponse(text: text, codeToItem: codeToItem)
        } catch {
            return [:]
        }
    }

    /// 解析腾讯行情文本响应
    public static func parseResponse(text: String, codeToItem: [String: WatchlistItem]) -> [String: StockQuote] {
        var results: [String: StockQuote] = [:]
        let lines = text.components(separatedBy: "\n")

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("v_"), let eqIndex = trimmed.firstIndex(of: "=") else { continue }

            let tCode = String(trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<eqIndex])
            guard let item = codeToItem[tCode] else { continue }

            let payloadPart = trimmed[trimmed.index(after: eqIndex)...]
            guard
                let firstQuote = payloadPart.firstIndex(of: "\""),
                let lastQuote = payloadPart.lastIndex(of: "\""),
                firstQuote < lastQuote
            else { continue }

            let payload = String(payloadPart[payloadPart.index(after: firstQuote)..<lastQuote])
            let fields = payload.components(separatedBy: "~")
            guard fields.count > 32 else { continue }

            let name = fields[1].isEmpty ? item.name : fields[1]
            guard let price = Double(fields[3]), price > 0 else { continue }
            let prevClose = Double(fields[4]) ?? 0
            let change = Double(fields[31]) ?? (prevClose > 0 ? price - prevClose : 0)
            let changePct = Double(fields[32]) ?? (prevClose > 0 ? (price - prevClose) / prevClose * 100 : 0)

            let session: MarketSession
            if item.isHKMarket {
                session = MarketHours.hkSession()
            } else if item.isUSMarket {
                session = MarketHours.usSession()
            } else {
                session = MarketHours.aShareSession()
            }

            results[item.symbol] = StockQuote(
                symbol: item.symbol,
                name: name,
                market: item.market,
                price: price,
                previousClose: prevClose,
                change: change,
                changePercent: changePct,
                session: session,
                source: "Tencent"
            )
        }
        return results
    }
}
