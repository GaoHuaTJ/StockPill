import AppKit
import Foundation

/// 硬件刘海几何信息
public struct NotchGeometry: Sendable, Equatable {
    public let hasNotch: Bool
    public let width: CGFloat
    public let height: CGFloat

    public static let none = NotchGeometry(hasNotch: false, width: 0, height: 0)
}

/// 桌面胶囊 ↔ 顶部灵动岛拖拽吸附与位置计算管理器
@MainActor
public final class DockSnapManager {
    /// 距离屏幕顶部多少 pt 以内触发灵动岛吸附
    public let snapThreshold: CGFloat = 24
    /// 灵动岛向下拖拽多少 pt 脱离吸附还原为桌面胶囊
    public let detachThreshold: CGFloat = 32
    /// 胶囊/灵动岛外围透明留白（给阴影与悬浮流光留出充足衰减空间，彻底避免被 NSPanel 裁成矩形阴影）
    public static let outerGlowPadding: CGFloat = 18

    private let lastOriginXKey = "StockPill.lastFloatingOriginX"
    private let lastOriginYKey = "StockPill.lastFloatingOriginY"

    public init() {}

    /// 检测目标屏幕是否存在硬件刘海并返回精确尺寸
    public func notchGeometry(for screen: NSScreen) -> NotchGeometry {
        guard screen.safeAreaInsets.top > 0,
              let left = screen.auxiliaryTopLeftArea,
              let right = screen.auxiliaryTopRightArea else {
            return .none
        }
        let notchW = max(0, screen.frame.width - left.width - right.width)
        let notchH = max(screen.safeAreaInsets.top, max(left.height, right.height))
        guard notchW > 20 else { return .none }
        return NotchGeometry(hasNotch: true, width: notchW, height: notchH)
    }

    /// 计算灵动岛态的内容尺寸（含两侧翼区，自动避开刘海）
    public func compactIslandContentSize(for screen: NSScreen) -> CGSize {
        let notch = notchGeometry(for: screen)
        if notch.hasNotch {
            // 左右翼各 124pt，为左侧圆形官方 Logo+蓄力圆弧、标的简称与右侧价格留出舒展空间
            let wingWidth: CGFloat = 124
            return CGSize(width: notch.width + wingWidth * 2, height: max(34, notch.height))
        }
        return CGSize(width: 266, height: 34)
    }

    /// 计算灵动岛态在目标屏幕顶部居中的 Panel Frame（底部与左右留出光晕余量，顶部贴紧屏幕最上沿）
    public func dynamicIslandFrame(contentSize: CGSize, on screen: NSScreen) -> NSRect {
        let pad = Self.outerGlowPadding
        let panelWidth = contentSize.width + pad * 2
        let panelHeight = contentSize.height + pad
        let x = round(screen.frame.midX - panelWidth / 2)
        let y = screen.frame.maxY - panelHeight
        return NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
    }

    /// 获取或初始化桌面悬浮胶囊的安全 Panel 原点
    public func restoredFloatingOrigin(panelSize: CGSize, on screen: NSScreen) -> NSPoint {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: lastOriginXKey) != nil,
           defaults.object(forKey: lastOriginYKey) != nil {
            let saved = NSPoint(
                x: defaults.double(forKey: lastOriginXKey),
                y: defaults.double(forKey: lastOriginYKey)
            )
            return clampedOrigin(saved, size: panelSize, on: screen)
        }
        let visible = screen.visibleFrame
        return NSPoint(
            x: visible.maxX - panelSize.width - 24,
            y: visible.maxY - panelSize.height - 16
        )
    }

    public func saveFloatingOrigin(_ origin: NSPoint) {
        UserDefaults.standard.set(origin.x, forKey: lastOriginXKey)
        UserDefaults.standard.set(origin.y, forKey: lastOriginYKey)
    }

    /// 根据鼠标全局坐标查找所在显示器
    public func screen(for point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) }
    }

    /// 跨多显示器拖拽时限制窗口不完全脱离所有屏幕的联合边界
    public func clampedToAllScreens(_ origin: NSPoint, size: CGSize) -> NSPoint {
        let screens = NSScreen.screens
        guard let first = screens.first else { return origin }
        let union = screens.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        return NSPoint(
            x: min(max(origin.x, union.minX + 4), union.maxX - size.width - 4),
            y: min(max(origin.y, union.minY + 4), union.maxY - size.height)
        )
    }

    /// 限制窗口不超出目标屏幕可见边界
    public func clampedOrigin(_ origin: NSPoint, size: CGSize, on screen: NSScreen) -> NSPoint {
        let frame = screen.frame
        let minX = frame.minX + 4
        let maxX = frame.maxX - size.width - 4
        let minY = frame.minY + 4
        let maxY = frame.maxY - size.height
        return NSPoint(
            x: min(max(origin.x, minX), maxX),
            y: min(max(origin.y, minY), maxY)
        )
    }

    /// 判断当前窗口位置是否应当吸附为灵动岛
    public func shouldSnapToIsland(panelFrame: NSRect, on screen: NSScreen) -> Bool {
        let distanceToTop = screen.frame.maxY - panelFrame.maxY
        return distanceToTop <= snapThreshold
    }

    /// 判断灵动岛是否已被拖离顶部
    public func shouldDetachFromIsland(panelFrame: NSRect, on screen: NSScreen) -> Bool {
        let distanceToTop = screen.frame.maxY - panelFrame.maxY
        return distanceToTop >= detachThreshold
    }

    /// 判断当前窗口是否应当吸附到目标屏幕下边缘中央（结合静态距离 + 拖拽末端速度惯性预测 + 向上脱离防误吸）
    /// - Parameters:
    ///   - panelFrame: 松手时窗口当前 frame
    ///   - velocity: 拖拽末端速度（pt/s，AppKit 坐标系：向上为正、向下为负）
    ///   - screen: 目标显示器
    public func shouldSnapToBottomCenter(
        panelFrame: NSRect,
        velocity: CGVector = .zero,
        on screen: NSScreen
    ) -> Bool {
        let visualBottom = panelFrame.minY + Self.outerGlowPadding
        let distanceToBottom = visualBottom - screen.visibleFrame.minY
        let horizontalTolerance = max(160, screen.frame.width * 0.18)

        // 若用户明显向上拖离底部，避免粘手误吸
        if velocity.dy > 80 {
            return false
        }

        // 1. 静态磁吸区：距离底部 68pt 内且处于水平中央区域
        if distanceToBottom <= 68 && abs(panelFrame.midX - screen.frame.midX) <= horizontalTolerance {
            return true
        }

        // 2. 动态惯性预测区：从正上方 / 左上方 / 右上方朝底部中央拖或轻甩时，结合速度预测落点
        let maxDynamicCatchDistance = max(180, screen.visibleFrame.height * 0.24)
        if velocity.dy < -80 && distanceToBottom <= maxDynamicCatchDistance {
            let projectedDx = max(-220, min(220, velocity.dx * 0.16))
            let projectedDy = max(-190, velocity.dy * 0.18) // 负值表示向下延伸
            let projectedMidX = panelFrame.midX + projectedDx
            let projectedDistanceToBottom = distanceToBottom + projectedDy
            let dynamicHorizontalTolerance = horizontalTolerance * 1.18

            if projectedDistanceToBottom <= 72 && abs(projectedMidX - screen.frame.midX) <= dynamicHorizontalTolerance {
                return true
            }
        }

        return false
    }

    /// 计算吸附到目标屏幕下边缘中央时的 Panel 原点（保持 14pt 视觉呼吸间距）
    public func bottomCenterOrigin(panelSize: CGSize, on screen: NSScreen) -> NSPoint {
        let bottomGap: CGFloat = 14
        let x = round(screen.frame.midX - panelSize.width / 2)
        let y = screen.visibleFrame.minY + bottomGap - Self.outerGlowPadding
        return clampedOrigin(NSPoint(x: x, y: y), size: panelSize, on: screen)
    }
}
