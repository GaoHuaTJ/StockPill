import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// 公司官方 Logo 预置加载、磁盘缓存与后台按需拉取服务
/// - 优先级：内存 NSCache → Bundle.module 预置 PNG → ~/Library/Caches/StockPill/StockLogos/ → 免费公开源后台拉取（108×108 PNG）
/// - 严格去重：已预置或磁盘已缓存的标的绝不重复下载；SPCX 强制走深空蓝矢量 X 徽标不拉取网络图
@MainActor
@Observable
public final class LogoService {
    public static let shared = LogoService()

    /// 每次有新 Logo 下载完成写入缓存时自增，驱动相关视图轻量刷新
    public private(set) var revision: Int = 0

    /// 预置在 StockPillCore 资源中的官方 Logo 集合（不重复联网拉取）
    public static let presetKeys: Set<String> = [
        "AAPL", "MSFT", "GOOGL", "AMZN", "NVDA", "META", "TSLA", "QQQ", "BTC", "ETH", "SOL"
    ]

    private let memoryCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 80
        return cache
    }()

    private var inFlightKeys: Set<String> = []
    private var failedKeys: Set<String> = []
    private let fetcher = LogoNetworkFetcher()

    private let diskCacheDir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("StockPill/StockLogos", isDirectory: true)
    }()

    private init() {}

    /// 归一化 Logo 查找键（处理加密货币后缀、Hyperliquid XYZ100 等映射）
    public static func canonicalKey(for symbol: String) -> String {
        let upper = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if upper == "XYZ100" || upper == "NDX" {
            return "QQQ"
        }
        if upper.hasSuffix("-USD") {
            return String(upper.dropLast(4))
        }
        if upper.hasSuffix("-USDT") {
            return String(upper.dropLast(5))
        }
        return upper
    }

    /// SPCX 专用矢量徽标标识（禁止从网络拉取同代码 ETF 图标）
    public static func isSpaceXVectorLogo(symbol: String) -> Bool {
        canonicalKey(for: symbol) == "SPCX"
    }

    /// 同步获取已就绪的 Logo（命中内存、Bundle 预置或本地磁盘缓存时直接返回，否则返回 nil）
    public func cachedImage(for symbol: String) -> NSImage? {
        let key = Self.canonicalKey(for: symbol)
        guard !key.isEmpty, !Self.isSpaceXVectorLogo(symbol: key) else { return nil }

        if let mem = memoryCache.object(forKey: key as NSString) {
            return mem
        }

        if let bundled = loadBundledLogo(forKey: key) {
            memoryCache.setObject(bundled, forKey: key as NSString)
            return bundled
        }

        if let disk = loadDiskLogo(forKey: key) {
            memoryCache.setObject(disk, forKey: key as NSString)
            return disk
        }

        return nil
    }

    /// 若尚未预置且未落盘缓存，后台异步拉取并存为 108×108 PNG（严格去重）
    public func prefetchIfNeeded(for item: WatchlistItem) {
        let key = Self.canonicalKey(for: item.symbol)
        guard !key.isEmpty,
              !Self.isSpaceXVectorLogo(symbol: key),
              !Self.presetKeys.contains(key),
              !inFlightKeys.contains(key),
              !failedKeys.contains(key) else {
            return
        }

        // 若已命中内存/预置/磁盘，绝不重复下载
        if cachedImage(for: key) != nil {
            return
        }

        // A 股、港股、指数等在公开美股源无图，直接走品牌色首字兜底，避免无效网络请求
        guard shouldFetchFromRemote(key: key, market: item.market, isIndex: item.isIndex) else {
            failedKeys.insert(key)
            return
        }

        inFlightKeys.insert(key)
        let targetURL = diskCacheFileURL(forKey: key)
        let cacheDir = diskCacheDir

        Task { [weak self] in
            let pngData = await self?.fetcher.fetchScaledPNG(forTicker: key, targetPixelSize: 108)
            guard let self else { return }
            self.inFlightKeys.remove(key)

            if let pngData, let image = NSImage(data: pngData) {
                try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                try? pngData.write(to: targetURL, options: .atomic)
                self.memoryCache.setObject(image, forKey: key as NSString)
                self.revision &+= 1
            } else {
                self.failedKeys.insert(key)
            }
        }
    }

    /// 批量后台预热自选股列表（仅拉取未预置、未缓存的美股/加密标的）
    public func prefetchAll(for items: [WatchlistItem]) {
        for item in items {
            prefetchIfNeeded(for: item)
        }
    }

    /// 判断是否适合向免费美股/加密公开源发起拉取
    private func shouldFetchFromRemote(key: String, market: MarketType, isIndex: Bool) -> Bool {
        if isIndex { return false }
        if market == .aShare || market == .hkStock || market == .index {
            return false
        }
        if key.hasSuffix(".SH") || key.hasSuffix(".SZ") || key.hasSuffix(".BJ") || key.hasSuffix(".HK") {
            return false
        }
        return key.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
    }

    private func diskCacheFileURL(forKey key: String) -> URL {
        let safeName = key.replacingOccurrences(of: "/", with: "_")
        return diskCacheDir.appendingPathComponent("\(safeName).png")
    }

    private func loadDiskLogo(forKey key: String) -> NSImage? {
        let url = diskCacheFileURL(forKey: key)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }

    private func loadBundledLogo(forKey key: String) -> NSImage? {
        // 1. 优先从 SwiftPM 自动生成的 Bundle.module 读取
        if let url = Bundle.module.url(forResource: key, withExtension: "png", subdirectory: "StockLogos"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        if let url = Bundle.module.url(forResource: key, withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }

        // 2. 独立 .app Bundle 兜底查找
        if let resURL = Bundle.main.resourceURL {
            let candidates = [
                resURL.appendingPathComponent("StockPill_StockPillCore.bundle/StockLogos/\(key).png"),
                resURL.appendingPathComponent("StockPill_StockPillCore.bundle/Contents/Resources/StockLogos/\(key).png"),
                resURL.appendingPathComponent("StockLogos/\(key).png")
            ]
            for url in candidates where FileManager.default.fileExists(atPath: url.path) {
                if let img = NSImage(contentsOf: url) {
                    return img
                }
            }
        }
        return nil
    }
}

/// 后台无状态 Logo 下载与 108×108 缩放器（零缓存 URLSession + autoreleasepool 防止内存堆积）
private actor LogoNetworkFetcher {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    func fetchScaledPNG(forTicker ticker: String, targetPixelSize: Int) async -> Data? {
        let encoded = ticker.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ticker
        let candidateURLs: [String] = [
            "https://assets.parqet.com/logos/symbol/\(encoded)?format=png",
            "https://static2.finnhub.io/file/publicdatany/finnhubimage/stock_logo/\(encoded).png",
            "https://financialmodelingprep.com/image-stock/\(encoded).png"
        ]

        for raw in candidateURLs {
            guard let url = URL(string: raw) else { continue }
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      data.count >= 256,
                      data.count <= 2 * 1024 * 1024 else {
                    continue
                }
                if let scaled = Self.validateAndScaleToPNG(data: data, pixelSize: targetPixelSize) {
                    return scaled
                }
            } catch {
                continue
            }
        }
        return nil
    }

    /// 校验有效图片并缩放居中裁剪为固定 108×108 PNG，避免存储大图浪费磁盘与内存
    private static func validateAndScaleToPNG(data: Data, pixelSize: Int) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
                  cgImage.width >= 16, cgImage.height >= 16 else {
                return nil
            }

            let target = CGFloat(pixelSize)
            guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let ctx = CGContext(
                    data: nil,
                    width: pixelSize,
                    height: pixelSize,
                    bitsPerComponent: 8,
                    bytesPerRow: pixelSize * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }

            ctx.interpolationQuality = .high
            ctx.clear(CGRect(x: 0, y: 0, width: target, height: target))

            // 居中 AspectFill 绘制，保持比例不拉伸变形
            let srcW = CGFloat(cgImage.width)
            let srcH = CGFloat(cgImage.height)
            let scale = max(target / srcW, target / srcH)
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawRect = CGRect(
                x: (target - drawW) / 2.0,
                y: (target - drawH) / 2.0,
                width: drawW,
                height: drawH
            )
            ctx.draw(cgImage, in: drawRect)

            guard let scaledCG = ctx.makeImage() else { return nil }
            let rep = NSBitmapImageRep(cgImage: scaledCG)
            return rep.representation(using: .png, properties: [:])
        }
    }
}
