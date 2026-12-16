import Foundation

/// 所属市场类型
public enum MarketType: String, Codable, Sendable, CaseIterable {
    case aShare = "A股"
    case hkStock = "港股"
    case usStock = "美股"
    case crypto = "加密"
    case index = "指数"
}

/// 交易时段状态
public enum MarketSession: String, Codable, Sendable {
    case regular = "盘中"
    case preMarket = "盘前"
    case postMarket = "盘后"
    case overnight = "夜盘"
    case hyperliquid7x24 = "7×24"
    case closed = "休市"
}

/// 统一实时行情模型
public struct StockQuote: Codable, Sendable, Equatable, Identifiable {
    public var id: String { symbol }

    /// 规范化证券代码（A股带 .SH/.SZ/.BJ 后缀，美股为 Ticker 如 AAPL）
    public let symbol: String
    /// 证券简称
    public let name: String
    /// 市场类型
    public let market: MarketType
    /// 当前最新价（常规时段或最新成交价）
    public let price: Double
    /// 昨收价
    public let previousClose: Double
    /// 涨跌额
    public let change: Double
    /// 涨跌幅（百分比数值，例如 2.35 表示 +2.35%）
    public let changePercent: Double
    /// 当前交易时段
    public let session: MarketSession
    /// 盘前/盘后扩展时段价格（仅美股适用）
    public let extendedPrice: Double?
    /// 盘前/盘后扩展时段涨跌幅（百分比数值）
    public let extendedChangePercent: Double?
    /// 更新时间
    public let updatedAt: Date
    /// 数据源标识
    public let source: String

    public init(
        symbol: String,
        name: String,
        market: MarketType,
        price: Double,
        previousClose: Double,
        change: Double,
        changePercent: Double,
        session: MarketSession = .regular,
        extendedPrice: Double? = nil,
        extendedChangePercent: Double? = nil,
        updatedAt: Date = Date(),
        source: String
    ) {
        self.symbol = symbol
        self.name = name
        self.market = market
        self.price = price
        self.previousClose = previousClose
        self.change = change
        self.changePercent = changePercent
        self.session = session
        self.extendedPrice = extendedPrice
        self.extendedChangePercent = extendedChangePercent
        self.updatedAt = updatedAt
        self.source = source
    }

    /// 紧凑展示用价格（美股盘前/盘后/夜盘优先展示扩展时段价格，若有）
    public var displayPrice: Double {
        if (session == .preMarket || session == .postMarket || session == .overnight), let ext = extendedPrice, ext > 0 {
            return ext
        }
        return price
    }

    /// 紧凑展示用涨跌幅%
    public var displayChangePercent: Double {
        if (session == .preMarket || session == .postMarket || session == .overnight), let extPct = extendedChangePercent {
            return extPct
        }
        return changePercent
    }

    /// 紧凑展示用涨跌额
    public var displayChange: Double {
        if (session == .preMarket || session == .postMarket || session == .overnight), let ext = extendedPrice, ext > 0, price > 0 {
            return ext - price
        }
        return change
    }
}

/// 证券代码规范化工具
public enum SymbolNormalizer {
    /// 将输入代码规范化为标准格式：
    /// - A 股 6 位数字：60/688/689 -> .SH，00/30 -> .SZ，8/4/92 -> .BJ
    /// - 已有后缀则统一转为大写后缀
    public static func normalize(_ raw: String, marketHint: MarketType? = nil) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if trimmed.isEmpty { return trimmed }

        if trimmed.hasSuffix(".SH") || trimmed.hasSuffix(".SZ") || trimmed.hasSuffix(".BJ") {
            return trimmed
        }

        // 港股规范化为 5 位数字 + .HK（如 700.HK / 0700.HK -> 00700.HK）
        if trimmed.hasSuffix(".HK") {
            let code = String(trimmed.dropLast(3))
            if code.allSatisfy(\.isNumber), !code.isEmpty, code.count <= 5 {
                let padded = String(repeating: "0", count: max(0, 5 - code.count)) + code
                return "\(padded).HK"
            }
            return trimmed
        }

        // 处理 hk00700 / hk700 格式
        if trimmed.hasPrefix("HK"), trimmed.dropFirst(2).allSatisfy(\.isNumber), !trimmed.dropFirst(2).isEmpty, trimmed.count <= 7 {
            let code = String(trimmed.dropFirst(2))
            let padded = String(repeating: "0", count: max(0, 5 - code.count)) + code
            return "\(padded).HK"
        }

        // 处理 sh600519 / sz000001 / bj830799 格式
        if trimmed.hasPrefix("SH"), trimmed.dropFirst(2).allSatisfy(\.isNumber), trimmed.count == 8 {
            return "\(trimmed.dropFirst(2)).SH"
        }
        if trimmed.hasPrefix("SZ"), trimmed.dropFirst(2).allSatisfy(\.isNumber), trimmed.count == 8 {
            return "\(trimmed.dropFirst(2)).SZ"
        }
        if trimmed.hasPrefix("BJ"), trimmed.dropFirst(2).allSatisfy(\.isNumber), trimmed.count == 8 {
            return "\(trimmed.dropFirst(2)).BJ"
        }

        // 纯 6 位数字 A 股代码补全交易所后缀
        if trimmed.count == 6, trimmed.allSatisfy(\.isNumber) {
            if trimmed.hasPrefix("60") || trimmed.hasPrefix("68") || trimmed.hasPrefix("51") || trimmed.hasPrefix("58") {
                return "\(trimmed).SH"
            } else if trimmed.hasPrefix("00") || trimmed.hasPrefix("30") || trimmed.hasPrefix("15") || trimmed.hasPrefix("16") || trimmed.hasPrefix("39") {
                return "\(trimmed).SZ"
            } else if trimmed.hasPrefix("8") || trimmed.hasPrefix("4") || trimmed.hasPrefix("92") {
                return "\(trimmed).BJ"
            }
        }

        // 纯 5 位数字视为港股代码（如 00700 -> 00700.HK）
        if trimmed.count == 5, trimmed.allSatisfy(\.isNumber) {
            return "\(trimmed).HK"
        }

        if marketHint == .hkStock && trimmed.allSatisfy(\.isNumber) && trimmed.count <= 5 {
            let padded = String(repeating: "0", count: max(0, 5 - trimmed.count)) + trimmed
            return "\(padded).HK"
        }

        if marketHint == .aShare && trimmed.allSatisfy(\.isNumber) {
            return "\(trimmed).SH"
        }

        return trimmed
    }

    /// 根据规范化代码推断市场类型
    public static func inferMarket(from symbol: String, isIndex: Bool = false) -> MarketType {
        if isIndex { return .index }
        let upper = symbol.uppercased()
        if upper.hasSuffix(".SH") || upper.hasSuffix(".SZ") || upper.hasSuffix(".BJ") {
            return .aShare
        }
        if upper.hasSuffix(".HK") {
            return .hkStock
        }
        if upper.hasSuffix("-USD") || upper.hasSuffix("-USDT") || upper.hasSuffix("-HKD") || upper.hasSuffix("-EUR") || upper.hasSuffix("-CNY") {
            return .crypto
        }
        return .usStock
    }

    /// 转换为东方财富 secid（沪市 1.xxxxxx，深/北交所 0.xxxxxx，港股 116.xxxxx）
    public static func eastMoneySecId(for symbol: String) -> String? {
        let upper = symbol.uppercased()
        if upper.hasSuffix(".SH") {
            return "1.\(upper.dropLast(3))"
        } else if upper.hasSuffix(".SZ") || upper.hasSuffix(".BJ") {
            return "0.\(upper.dropLast(3))"
        } else if upper.hasSuffix(".HK") {
            return "116.\(upper.dropLast(3))"
        }
        return nil
    }

    /// 转换为腾讯行情代码（sh600519 / sz000001 / bj830799 / hk00700 / usAAPL）
    public static func tencentCode(for symbol: String) -> String {
        let upper = symbol.uppercased()
        if upper.hasSuffix(".SH") {
            return "sh\(upper.dropLast(3))"
        } else if upper.hasSuffix(".SZ") {
            return "sz\(upper.dropLast(3))"
        } else if upper.hasSuffix(".BJ") {
            return "bj\(upper.dropLast(3))"
        } else if upper.hasSuffix(".HK") {
            return "hk\(upper.dropLast(3))"
        } else {
            return "us\(upper)"
        }
    }
}
