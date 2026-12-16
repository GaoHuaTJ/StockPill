import Foundation

/// 自选股配置条目
public struct WatchlistItem: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String { symbol }

    /// 规范化证券代码（如 600519.SH、000001.SZ、AAPL）
    public let symbol: String
    /// 展示名称
    public var name: String
    /// 市场类型
    public var market: MarketType
    /// 是否为指数
    public var isIndex: Bool

    public init(symbol: String, name: String, market: MarketType? = nil, isIndex: Bool = false) {
        let normalized = SymbolNormalizer.normalize(symbol, marketHint: market)
        self.symbol = normalized
        self.name = name
        self.isIndex = isIndex
        self.market = market ?? SymbolNormalizer.inferMarket(from: normalized, isIndex: isIndex)
    }

    /// 是否属于 A 股市场（含沪深北个股及 A 股指数）
    public var isAShareMarket: Bool {
        market == .aShare || (market == .index && (symbol.hasSuffix(".SH") || symbol.hasSuffix(".SZ") || symbol.hasSuffix(".BJ")))
    }

    /// 是否属于港股市场（含港股个股及港股指数）
    public var isHKMarket: Bool {
        market == .hkStock || (market == .index && symbol.hasSuffix(".HK"))
    }

    /// 是否属于加密货币市场（7×24 全天候）
    public var isCryptoMarket: Bool {
        market == .crypto
    }

    /// 是否属于美股市场（含美股个股及美股指数）
    public var isUSMarket: Bool {
        !isAShareMarket && !isHKMarket && !isCryptoMarket
    }

    /// 默认自选股列表（覆盖 A 股指数、代表性 A 股及美股科技股）
    public static let defaults: [WatchlistItem] = [
        WatchlistItem(symbol: "000001.SH", name: "上证指数", market: .index, isIndex: true),
        WatchlistItem(symbol: "399001.SZ", name: "深证成指", market: .index, isIndex: true),
        WatchlistItem(symbol: "000300.SH", name: "沪深300", market: .index, isIndex: true),
        WatchlistItem(symbol: "600519.SH", name: "贵州茅台", market: .aShare),
        WatchlistItem(symbol: "AAPL", name: "Apple", market: .usStock),
        WatchlistItem(symbol: "NVDA", name: "NVIDIA", market: .usStock)
    ]

    /// 非交易日（全市场休市）固定锁定标的：七姐妹 + SPCX + QQQ（Hyperliquid 7×24）
    public static let nonTradingWatchlist: [WatchlistItem] = [
        WatchlistItem(symbol: "AAPL", name: "Apple", market: .usStock),
        WatchlistItem(symbol: "MSFT", name: "Microsoft", market: .usStock),
        WatchlistItem(symbol: "GOOGL", name: "Alphabet", market: .usStock),
        WatchlistItem(symbol: "AMZN", name: "Amazon", market: .usStock),
        WatchlistItem(symbol: "NVDA", name: "NVIDIA", market: .usStock),
        WatchlistItem(symbol: "META", name: "Meta", market: .usStock),
        WatchlistItem(symbol: "TSLA", name: "Tesla", market: .usStock),
        WatchlistItem(symbol: "SPCX", name: "SpaceX", market: .usStock),
        WatchlistItem(symbol: "QQQ", name: "QQQ (XYZ100)", market: .usStock)
    ]
}

/// 搜索建议结果
public struct StockSearchResult: Identifiable, Sendable, Equatable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let market: MarketType
    public let isIndex: Bool
}
