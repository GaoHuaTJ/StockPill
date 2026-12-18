import AppKit
import CoreGraphics
import Foundation
import ImageIO
import ScreenCaptureKit

public struct BackdropSampleResult: Sendable, Equatable {
    public let luminance: Double
    public let fromScreenCapture: Bool
    public let note: String
}

/// 背景明暗检测器：
/// 1. 优先使用 ScreenCaptureKit 单帧采样（SCScreenshotManager.captureImage，硬件下采样 64×32 像素，
///    抓完即释放，无常驻捕获流、几乎零常驻内存），精准感知胶囊背后的网页/App/壁纸实际明暗；
/// 2. 若尚未授予录屏权限或单帧采样失败，自动降级为 NSWorkspace.desktopImageURL 壁纸亮度采样。
public enum WallpaperBrightnessDetector {
    /// 复用静态 sRGB 色彩空间，避免每次采样重复创建 CoreGraphics 对象
    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)

    /// 是否已具备录屏权限（不弹窗）
    public static var hasScreenCapturePermission: Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// 主动向系统请求一次录屏权限（仅在用户选择“跟随背景”且尚未授权时调用）
    @discardableResult
    public static func requestScreenCapturePermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    /// 异步采样胶囊背后真实屏幕画面（排除 StockPill 自身窗口）并计算平均相对亮度（0.0 ~ 1.0）
    @MainActor
    public static func sampleBackdrop(for panelFrame: NSRect, on screen: NSScreen) async -> BackdropSampleResult? {
        if hasScreenCapturePermission {
            switch await captureRegionLuminance(for: panelFrame, on: screen) {
            case .success(let lum):
                return BackdropSampleResult(
                    luminance: lum,
                    fromScreenCapture: true,
                    note: "屏幕实时采样"
                )
            case .failure(let reason):
                if let wpLum = wallpaperLuminance(on: screen) {
                    return BackdropSampleResult(
                        luminance: wpLum,
                        fromScreenCapture: false,
                        note: "壁纸兜底（\(reason)）"
                    )
                }
                return nil
            }
        }

        if let wpLum = wallpaperLuminance(on: screen) {
            return BackdropSampleResult(
                luminance: wpLum,
                fromScreenCapture: false,
                note: "仅壁纸（需授权录屏并重启应用）"
            )
        }
        return nil
    }

    /// 根据平均亮度与当前状态（带滞回区间防止临界闪烁）判断是否为浅色背景
    /// 结合人眼 sRGB 感知特性：中浅灰/米灰（亮度 ≥ 0.42）即使用浅色主题（锐利黑字），仅深色背景使用深色主题
    public static func resolveIsLight(luminance: Double, previouslyLight: Bool?) -> Bool {
        switch previouslyLight {
        case .some(true):
            return luminance >= 0.38
        case .some(false):
            return luminance >= 0.45
        case .none:
            return luminance >= 0.42
        }
    }

    private enum CaptureOutcome {
        case success(Double)
        case failure(String)
    }

    /// 单帧 ScreenCaptureKit 区域采样（硬件直接输出 64×32 缩略图，零大图内存分配）
    @MainActor
    private static func captureRegionLuminance(for panelFrame: NSRect, on screen: NSScreen) async -> CaptureOutcome {
        guard let displayId = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else {
            return .failure("未识别显示器")
        }

        // 将 AppKit 左下角坐标转换为显示器的局部 Quartz 左上角坐标（points）
        let screenFrame = screen.frame
        let clampedRect = panelFrame.insetBy(dx: -12, dy: -12).intersection(screenFrame)
        guard !clampedRect.isNull, clampedRect.width >= 4, clampedRect.height >= 4 else {
            return .failure("区域越界")
        }

        let localX = clampedRect.minX - screenFrame.minX
        let localY = screenFrame.maxY - clampedRect.maxY
        let sourceRect = CGRect(x: localX, y: localY, width: clampedRect.width, height: clampedRect.height)

        let currentPid = ProcessInfo.processInfo.processIdentifier

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == displayId }) else {
                return .failure("未匹配 SCDisplay")
            }
            let ownWindows = content.windows.filter { $0.owningApplication?.processID == currentPid }
            let filter = SCContentFilter(display: display, excludingWindows: ownWindows)

            let config = SCStreamConfiguration()
            config.sourceRect = sourceRect
            config.width = 64
            config.height = 32
            config.showsCursor = false
            config.scalesToFit = true
            config.capturesAudio = false

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            if let lum = averageLuminance(of: cgImage) {
                return .success(lum)
            }
            return .failure("亮度解析失败")
        } catch {
            return .failure(error.localizedDescription)
        }
    }

    /// 零权限兜底：通过壁纸 URL 采样 16×16 平均亮度
    @MainActor
    public static func wallpaperLuminance(on screen: NSScreen) -> Double? {
        autoreleasepool {
            guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return nil
            }

            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 32,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceShouldCache: false
            ]

            guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return averageLuminance(of: thumb)
        }
    }

    private static func averageLuminance(of image: CGImage) -> Double? {
        autoreleasepool {
            let sampleSize = 16
            var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
            guard let colorSpace = sRGBColorSpace,
                  let ctx = CGContext(
                    data: &pixels,
                    width: sampleSize,
                    height: sampleSize,
                    bitsPerComponent: 8,
                    bytesPerRow: sampleSize * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else {
                return nil
            }

            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

            var totalLuminance: Double = 0
            let count = sampleSize * sampleSize
            for i in 0..<count {
                let offset = i * 4
                let r = Double(pixels[offset]) / 255.0
                let g = Double(pixels[offset + 1]) / 255.0
                let b = Double(pixels[offset + 2]) / 255.0
                totalLuminance += 0.2126 * r + 0.7152 * g + 0.0722 * b
            }
            return totalLuminance / Double(count)
        }
    }
}
