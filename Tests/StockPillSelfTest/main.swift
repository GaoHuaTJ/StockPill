import Foundation
import StockPillCore

func check(_ condition: Bool, _ message: String, file: String = #file, line: Int = #line) {
    if !condition {
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
        exit(1)
    }
}

// 1. 证券代码规范化
check(SymbolNormalizer.normalize("600519") == "600519.SH", "600519 -> .SH")
check(SymbolNormalizer.normalize("688981") == "688981.SH", "688981 -> .SH")
check(SymbolNormalizer.normalize("000001") == "000001.SZ", "000001 -> .SZ")
check(SymbolNormalizer.normalize("300750") == "300750.SZ", "300750 -> .SZ")
check(SymbolNormalizer.normalize("830799") == "830799.BJ", "830799 -> .BJ")
check(SymbolNormalizer.normalize("920001") == "920001.BJ", "920001 -> .BJ")
check(SymbolNormalizer.normalize("sh600519") == "600519.SH", "sh600519 -> 600519.SH")
check(SymbolNormalizer.normalize("sz399001") == "399001.SZ", "sz399001 -> 399001.SZ")
check(SymbolNormalizer.normalize("aapl") == "AAPL", "aapl -> AAPL")
check(SymbolNormalizer.normalize("700.hk") == "00700.HK", "700.hk -> 00700.HK")
check(SymbolNormalizer.normalize("hk09988") == "09988.HK", "hk09988 -> 09988.HK")
check(SymbolNormalizer.normalize("00700") == "00700.HK", "00700 -> 00700.HK")

// 2. 东方财富批量行情 JSON 解析
do {
    let json = """
    {
      "data": {
        "diff": [
          {"f2": 1520.5, "f3": 1.85, "f4": 27.6, "f12": "600519", "f13": 1, "f14": "贵州茅台", "f18": 1492.9},
          {"f2": 3350.2, "f3": -0.45, "f4": -15.1, "f12": "000001", "f13": 1, "f14": "上证指数", "f18": 3365.3}
        ]
      }
    }
    """
    let items = [
        "600519.SH": WatchlistItem(symbol: "600519.SH", name: "贵州茅台", market: .aShare),
        "000001.SH": WatchlistItem(symbol: "000001.SH", name: "上证指数", market: .index, isIndex: true)
    ]
    let parsed = EastMoneyProvider.parseBatchResponse(data: Data(json.utf8), itemsBySymbol: items)
    check(parsed.count == 2, "EastMoney batch count == 2")
    check(parsed["600519.SH"]?.price == 1520.5, "EastMoney price")
    check(parsed["600519.SH"]?.changePercent == 1.85, "EastMoney pct")
    check(parsed["000001.SH"]?.market == .index, "EastMoney index market")
}

// 3. 东方财富搜索结果解析
do {
    let json = """
    {
      "QuotationCodeTable": {
        "Data": [
          {"Code": "600519", "Name": "贵州茅台", "MktNum": "1", "SecurityTypeName": "沪A"},
          {"Code": "AAPL", "Name": "苹果", "MktNum": "105", "SecurityTypeName": "美股"}
        ]
      }
    }
    """
    let results = EastMoneyProvider.parseSearchResponse(data: Data(json.utf8))
    check(results.count == 2, "EastMoney search count == 2")
    check(results[0].symbol == "600519.SH", "Search SH symbol")
    check(results[0].market == .aShare, "Search A share market")
    check(results[1].symbol == "AAPL", "Search US symbol")
    check(results[1].market == .usStock, "Search US market")
}

// 4. 腾讯行情响应解析
do {
    var fields = Array(repeating: "0", count: 35)
    fields[1] = "贵州茅台"
    fields[2] = "600519"
    fields[3] = "1510.00"
    fields[4] = "1500.00"
    fields[31] = "10.00"
    fields[32] = "0.67"
    let line = "v_sh600519=\"\(fields.joined(separator: "~"))\";"

    let item = WatchlistItem(symbol: "600519.SH", name: "贵州茅台", market: .aShare)
    let parsed = TencentProvider.parseResponse(text: line, codeToItem: ["sh600519": item])
    check(parsed["600519.SH"]?.price == 1510.00, "Tencent price")
    check(parsed["600519.SH"]?.changePercent == 0.67, "Tencent pct")
}

// 5. Yahoo 美股盘前行情解析
do {
    let preStart: TimeInterval = 1_700_000_000
    let preEnd: TimeInterval = 1_700_019_800
    let regStart: TimeInterval = 1_700_019_800
    let regEnd: TimeInterval = 1_700_043_200
    let now = Date(timeIntervalSince1970: preStart + 120)

    let json = """
    {
      "chart": {
        "result": [{
          "meta": {
            "symbol": "AAPL",
            "shortName": "Apple Inc.",
            "regularMarketPrice": 220.0,
            "chartPreviousClose": 218.0,
            "currentTradingPeriod": {
              "pre": {"start": \(preStart), "end": \(preEnd)},
              "regular": {"start": \(regStart), "end": \(regEnd)},
              "post": {"start": \(regEnd), "end": \(regEnd + 14400)}
            }
          },
          "timestamp": [\(preStart + 60), \(preStart + 100)],
          "indicators": {
            "quote": [{
              "close": [221.5, 222.2]
            }]
          }
        }]
      }
    }
    """
    let item = WatchlistItem(symbol: "AAPL", name: "Apple", market: .usStock)
    let quote = YahooProvider.parseChartResponse(data: Data(json.utf8), item: item, now: now)
    check(quote != nil, "Yahoo quote not nil")
    check(quote?.session == .preMarket, "Yahoo preMarket session")
    check(quote?.price == 220.0, "Yahoo regular price")
    check(quote?.extendedPrice == 222.2, "Yahoo extended price")
    check(quote?.displayPrice == 222.2, "Yahoo displayPrice uses preMarket")
}

// 6. 休市自动降频间隔计算
do {
    var comps = DateComponents()
    comps.year = 2026
    comps.month = 12
    comps.day = 13
    comps.hour = 10
    comps.timeZone = TimeZone(identifier: "Asia/Shanghai")
    let sunday = Calendar(identifier: .gregorian).date(from: comps)!

    let interval = MarketHours.effectiveInterval(baseInterval: 3.0, items: WatchlistItem.defaults, at: sunday)
    check(interval == 3.0, "Weekend Hyperliquid 7x24 keeps base polling interval")
    check(MarketHours.isAllMarketsClosed(at: sunday), "All stock markets closed on Sunday")
    let weekendList = MarketHours.filteredWatchlist(from: WatchlistItem.defaults, at: sunday)
    check(weekendList.count == 9, "Non-trading watchlist has M7 + SPCX + QQQ (9 items)")
    check(weekendList.contains(where: { $0.symbol == "SPCX" }), "Non-trading watchlist includes SPCX")
    check(weekendList.contains(where: { $0.symbol == "QQQ" }), "Non-trading watchlist includes QQQ")
}

// 7. 分时展示过滤（A股盘中 + 美股夜盘同时显示；美股盘前/盘中/盘后仅显示美股）
do {
    var shComps = DateComponents()
    shComps.year = 2026
    shComps.month = 12
    shComps.day = 15 // 周二 10:30（A股盘中 + 美东周一 21:30 夜盘）
    shComps.hour = 10
    shComps.minute = 30
    shComps.timeZone = TimeZone(identifier: "Asia/Shanghai")
    let aShareAndOvernightTime = Calendar(identifier: .gregorian).date(from: shComps)!

    let bothFiltered = MarketHours.filteredWatchlist(from: WatchlistItem.defaults, at: aShareAndOvernightTime)
    check(bothFiltered.count == WatchlistItem.defaults.count, "A-share + US overnight shows both markets")

    var nyComps = DateComponents()
    nyComps.year = 2026
    nyComps.month = 12
    nyComps.day = 15 // 周二美东 05:00 盘前（A股已休市）
    nyComps.hour = 5
    nyComps.minute = 0
    nyComps.timeZone = TimeZone(identifier: "America/New_York")
    let usPreMarketTime = Calendar(identifier: .gregorian).date(from: nyComps)!

    let usFiltered = MarketHours.filteredWatchlist(from: WatchlistItem.defaults, at: usPreMarketTime)
    check(!usFiltered.isEmpty && usFiltered.allSatisfy { $0.isUSMarket }, "US pre-market shows only US items")
}

// 8. 长桥美股夜盘 JSON 解析
do {
    var nyOvernight = DateComponents()
    nyOvernight.year = 2026
    nyOvernight.month = 12
    nyOvernight.day = 14 // 周一美东 22:00 夜盘
    nyOvernight.hour = 22
    nyOvernight.minute = 0
    nyOvernight.timeZone = TimeZone(identifier: "America/New_York")
    let overnightDate = Calendar(identifier: .gregorian).date(from: nyOvernight)!

    let json = """
    {
      "code": 0,
      "data": {
        "secu_quote": [
          {
            "symbol": "NVDA.US",
            "last_done": "125.00",
            "prev_close": "124.00",
            "over_night_quote": {
              "last_done": "126.50",
              "prev_close": "125.00"
            }
          }
        ]
      }
    }
    """
    let items = ["NVDA": WatchlistItem(symbol: "NVDA", name: "NVIDIA", market: .usStock)]
    let parsed = LongbridgeProvider.parseQuotesResponse(data: Data(json.utf8), itemsBySymbol: items, now: overnightDate)
    check(parsed["NVDA"]?.session == .overnight, "Longbridge overnight session")
    check(parsed["NVDA"]?.displayPrice == 126.50, "Longbridge overnight displayPrice")
}

// 9. 港股分时过滤（15:30 北京时间：A股已休市、港股盘中，仅显示港股；09:45：A股+港股并行）
do {
    let mixed = [
        WatchlistItem(symbol: "600519.SH", name: "贵州茅台", market: .aShare),
        WatchlistItem(symbol: "00700.HK", name: "腾讯控股", market: .hkStock),
        WatchlistItem(symbol: "AAPL", name: "Apple", market: .usStock)
    ]

    var hkOnlyComps = DateComponents()
    hkOnlyComps.year = 2026
    hkOnlyComps.month = 12
    hkOnlyComps.day = 15 // 周二 15:30 HKT（A股 15:05 已休市，港股 16:00 才休市，美东 02:30 为夜盘）
    hkOnlyComps.hour = 15
    hkOnlyComps.minute = 30
    hkOnlyComps.timeZone = TimeZone(identifier: "Asia/Hong_Kong")
    let hkAndOvernight = Calendar(identifier: .gregorian).date(from: hkOnlyComps)!
    let filtered1530 = MarketHours.filteredWatchlist(from: mixed, at: hkAndOvernight)
    check(filtered1530.contains(where: { $0.symbol == "00700.HK" }), "HK active at 15:30")
    check(!filtered1530.contains(where: { $0.symbol == "600519.SH" }), "A-share closed at 15:30")

    // 周五 15:30 HKT? Wait: 周六 15:30 closed; 验证 hkSession(15:30) == .regular
    check(MarketHours.hkSession(at: hkAndOvernight) == .regular, "HK session regular at 15:30")
}

// 10. 加密货币 BTC-USD Yahoo Finance 解析与 7×24 全天候过滤
do {
    check(SymbolNormalizer.inferMarket(from: "BTC-USD") == .crypto, "BTC-USD inferred as crypto")
    let btcItem = WatchlistItem(symbol: "BTC-USD", name: "比特币 Bitcoin")
    check(btcItem.isCryptoMarket, "btcItem.isCryptoMarket")
    check(!btcItem.isUSMarket, "btcItem is not US market")

    let json = """
    {
      "chart": {
        "result": [{
          "meta": {
            "shortName": "Bitcoin USD",
            "regularMarketPrice": 104523.45,
            "chartPreviousClose": 102000.0
          }
        }]
      }
    }
    """
    let btcQuote = YahooProvider.parseChartResponse(data: Data(json.utf8), item: btcItem)
    check(btcQuote != nil, "BTC-USD quote parsed")
    check(btcQuote?.market == .crypto, "BTC-USD market is crypto")
    check(btcQuote?.session == .regular, "BTC-USD session always regular")
    check(btcQuote?.price == 104523.45, "BTC-USD price parsed")
    check(btcQuote?.source == "Yahoo", "BTC-USD source is Yahoo")

    let mixed = [
        WatchlistItem(symbol: "600519.SH", name: "贵州茅台", market: .aShare),
        btcItem
    ]
    var cnCal = Calendar(identifier: .gregorian)
    cnCal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
    let aShareOpen = cnCal.date(from: DateComponents(year: 2026, month: 4, day: 15, hour: 10, minute: 0))!
    let filtered = MarketHours.filteredWatchlist(from: mixed, at: aShareOpen)
    check(filtered.contains(where: { $0.symbol == "600519.SH" }), "A-share active during CN hours")
    check(filtered.contains(where: { $0.symbol == "BTC-USD" }), "Crypto remains active 24/7 during CN hours")
}

// 11. Hyperliquid xyz 7×24 解析（NVDA / SPCX / QQQ->XYZ100）
do {
    let hlJSON = """
    [
      {
        "universe": [
          { "name": "xyz:NVDA" },
          { "name": "xyz:SPCX" },
          { "name": "xyz:XYZ100" }
        ]
      },
      [
        { "markPx": "142.50", "prevDayPx": "140.00" },
        { "markPx": "188.20", "prevDayPx": "180.00" },
        { "markPx": "21500.00", "prevDayPx": "21250.00" }
      ]
    ]
    """
    let parsed = HyperliquidProvider.parseResponse(
        data: Data(hlJSON.utf8),
        items: WatchlistItem.nonTradingWatchlist
    )
    check(parsed["NVDA"]?.price == 142.50, "Hyperliquid NVDA price")
    check(parsed["NVDA"]?.session == .hyperliquid7x24, "Hyperliquid NVDA session is 7x24")
    check(parsed["NVDA"]?.source == "Hyperliquid", "Hyperliquid source tag")
    check(parsed["SPCX"]?.price == 188.20, "Hyperliquid SPCX price")
    check(parsed["QQQ"]?.price == 21500.00, "Hyperliquid QQQ fallback to XYZ100")
    check(parsed["QQQ"]?.name == "QQQ (XYZ100)", "Hyperliquid QQQ display name")
}

// 12. 长桥交易日历节假日判定与非交易日保留自选加密货币
do {
    let tdJSON = """
    {
      "code": 0,
      "data": {
        "trade_day": ["20261224", "20261228"],
        "half_trade_day": ["20261224"]
      }
    }
    """
    let parsedDays = LongbridgeProvider.parseTradingDaysResponse(data: Data(tdJSON.utf8))
    check(parsedDays == Set(["20261224", "20261228"]), "Longbridge trading-days parsed")

    // 2026-12-25 周五圣诞节（美/港休市，若A股也不在交易日历内则全休市）
    let cal = TradingDayCalendar(
        cnTradeDays: ["20261224"],
        hkTradeDays: ["20261224"],
        usTradeDays: ["20261224"],
        coveredDates: ["20261224", "20261225", "20261226"]
    )
    var nyCal = Calendar(identifier: .gregorian)
    nyCal.timeZone = TimeZone(identifier: "America/New_York")!
    let xmasMorning = nyCal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10, minute: 0))!
    check(MarketHours.isAllMarketsClosed(at: xmasMorning, calendar: cal), "Holiday detected as all markets closed")

    let userItems = WatchlistItem.defaults + [WatchlistItem(symbol: "BTC-USD", name: "比特币", market: .crypto)]
    let holidayFiltered = MarketHours.filteredWatchlist(from: userItems, at: xmasMorning, calendar: cal)
    check(holidayFiltered.count == 10, "Non-trading list (9) + user BTC-USD (1)")
    check(holidayFiltered.contains(where: { $0.symbol == "BTC-USD" }), "User crypto preserved in non-trading mode")
}

// 13. 预置官方 Logo 加载、归一化映射与 SPCX 矢量保护验证
do {
    check(LogoService.canonicalKey(for: "BTC-USD") == "BTC", "BTC-USD canonicalizes to BTC")
    check(LogoService.canonicalKey(for: "XYZ100") == "QQQ", "XYZ100 canonicalizes to QQQ")
    check(LogoService.isSpaceXVectorLogo(symbol: "SPCX"), "SPCX uses dedicated SpaceX vector badge")

    let service = MainActor.assumeIsolated { LogoService.shared }
    for key in ["AAPL", "MSFT", "GOOGL", "AMZN", "NVDA", "META", "TSLA", "QQQ", "BTC", "ETH", "SOL"] {
        let img = MainActor.assumeIsolated { service.cachedImage(for: key) }
        check(img != nil, "Bundled preset logo loaded for \(key)")
    }
    let spcxImg = MainActor.assumeIsolated { service.cachedImage(for: "SPCX") }
    check(spcxImg == nil, "SPCX does not return bitmap logo")
}

print("All 13 StockPillCore test suites passed!")
