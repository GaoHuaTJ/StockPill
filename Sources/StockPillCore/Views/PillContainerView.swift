import AppKit
import SwiftUI

/// 桌面胶囊与顶部灵动岛双态容器视图
public struct PillContainerView: View {
    @Bindable var appState: AppState
    let onExpandChanged: (Bool) -> Void
    let onDragChanged: (CGSize) -> Void
    let onDragEnded: () -> Void

    @Environment(\.colorScheme) private var systemColorScheme
    @State private var glowColor: Color = .clear
    @State private var tickGlowOpacity: Double = 0
    @State private var isHovering: Bool = false
    @State private var isDragging: Bool = false
    @State private var hoverPoint: CGPoint = CGPoint(x: 116, y: 19)
    @State private var hoverEnteredAt: Date = .now
    /// 水滴拖拽速度驱动的非等比果冻拉伸（x, y 相对 1.0 的形变量）
    @State private var dragStretch: CGSize = .zero
    @State private var lastDragScreenPoint: NSPoint?

    private let outerPad = DockSnapManager.outerGlowPadding

    /// Google AI 风格多彩流光色板
    private static let aiRainbowColors: [Color] = [
        Color(red: 0.26, green: 0.52, blue: 0.96), // Google Blue
        Color(red: 0.20, green: 0.78, blue: 0.95), // Cyan
        Color(red: 0.20, green: 0.66, blue: 0.33), // Green
        Color(red: 0.98, green: 0.74, blue: 0.02), // Yellow
        Color(red: 0.92, green: 0.26, blue: 0.21), // Red
        Color(red: 0.63, green: 0.26, blue: 0.96), // Purple
        Color(red: 0.26, green: 0.52, blue: 0.96)  // Loop Blue
    ]

    public init(
        appState: AppState,
        onExpandChanged: @escaping (Bool) -> Void,
        onDragChanged: @escaping (CGSize) -> Void,
        onDragEnded: @escaping () -> Void
    ) {
        self.appState = appState
        self.onExpandChanged = onExpandChanged
        self.onDragChanged = onDragChanged
        self.onDragEnded = onDragEnded
    }

    public var body: some View {
        GeometryReader { geo in
            let isIsland = (appState.displayMode == .dynamicIsland)
            let useLiquidGlass = appState.isLiquidGlassActive && !isIsland
            let contentRectSize = CGSize(
                width: max(40, geo.size.width - outerPad * 2),
                height: max(20, geo.size.height - (isIsland ? outerPad : outerPad * 2))
            )

            ZStack {
                // 1. 悬停多彩外发光光晕（低电量模式下自动关闭以省电；TimelineView 仅局限于流光层本身）
                if !appState.isLowPowerMode && !isDragging && isHovering && !appState.isExpanded {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                        let elapsed = timeline.date.timeIntervalSince(hoverEnteredAt)
                        let spinAngle = Angle.degrees(elapsed * 42.0)
                        hoverAuraLayer(size: contentRectSize, spinAngle: spinAngle)
                    }
                    .transition(.opacity)
                }

                // 2. 主体胶囊 / 灵动岛内容（将外框阴影仅挂在背景层，避免把前景文字打包进离屏阴影层导致发虚）
                ZStack {
                    // 桌面态高光层：液态玻璃用 3D 凸透镜曲面反光 + 棱镜厚度；经典模式用原版线性光泽
                    if !isIsland {
                        if useLiquidGlass {
                            liquidOpticsOverlay(size: contentRectSize)
                        } else {
                            liquidGlassSheen
                        }
                    }

                    // 悬停时内部跟随鼠标局部聚光高光（Spotlight / 曲面水滴高光）
                    if !isDragging && isHovering && !appState.isExpanded {
                        if useLiquidGlass {
                            liquidLensCaustic(size: contentRectSize)
                        } else {
                            internalSpotlight(size: contentRectSize)
                        }
                    }

                    if appState.isExpanded {
                        ExpandedWatchlistView(
                            appState: appState,
                            isDarkSurface: isDarkSurface,
                            onCollapse: { setExpanded(false) }
                        )
                        .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    } else {
                        CompactTickerView(
                            appState: appState,
                            isDarkSurface: isDarkSurface
                        )
                        .overlay(alignment: .bottom) {
                            if appState.showRotationProgressBar
                                && !appState.isLowPowerMode
                                && appState.pinnedSymbol == nil
                                && appState.visibleWatchlist.count > 1 {
                                rotationProgressLine(width: contentRectSize.width)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            setExpanded(true)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                    }
                }
                .animation(.spring(response: 0.38, dampingFraction: 0.86), value: appState.isExpanded)
                .frame(width: contentRectSize.width, height: contentRectSize.height)
                .clipShape(containerShape)
                .background {
                    backgroundSurface(
                        cornerRadius: activeCornerRadius,
                        isIsland: isIsland,
                        useLiquidGlass: useLiquidGlass
                    )
                    .frame(width: contentRectSize.width, height: contentRectSize.height)
                    .clipShape(containerShape)
                    .shadow(
                        color: Color.black.opacity(isIsland ? 0.34 : (useLiquidGlass ? (isDragging ? 0.16 : 0.11) : 0.22)),
                        radius: appState.isExpanded ? 8 : (useLiquidGlass ? (isDragging ? 7 : 5) : 5),
                        x: 0,
                        y: useLiquidGlass ? (isDragging ? 4 : 2.5) : 2.5
                    )
                }
                .overlay(
                    borderOverlay(
                        size: contentRectSize,
                        isIsland: isIsland,
                        useLiquidGlass: useLiquidGlass
                    )
                )
                    .scaleEffect(
                        x: pillScaleSize(useLiquidGlass: useLiquidGlass).width,
                        y: pillScaleSize(useLiquidGlass: useLiquidGlass).height
                    )
                    .animation(
                        useLiquidGlass
                            ? .spring(response: 0.30, dampingFraction: 0.56)
                            : .spring(response: 0.26, dampingFraction: 0.72),
                        value: isHovering
                    )
                    .animation(.spring(response: 0.34, dampingFraction: 0.48), value: isDragging)
                    .animation(.spring(response: 0.22, dampingFraction: 0.56), value: dragStretch)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            hoverPoint = location
                            if !isHovering {
                                hoverEnteredAt = Date()
                                appState.isHoveringPill = true
                                withAnimation(.easeOut(duration: 0.18)) {
                                    isHovering = true
                                }
                            }
                        case .ended:
                            appState.isHoveringPill = false
                            withAnimation(.easeOut(duration: 0.22)) {
                                isHovering = false
                            }
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 5)
                            .onChanged { value in
                                let nowMouse = NSEvent.mouseLocation
                                if !isDragging {
                                    isDragging = true
                                    lastDragScreenPoint = nowMouse
                                } else if let prev = lastDragScreenPoint, useLiquidGlass && !appState.isExpanded {
                                    let vx = nowMouse.x - prev.x
                                    let vy = nowMouse.y - prev.y
                                    lastDragScreenPoint = nowMouse
                                    // 面积守恒的果冻挤压拉伸：横向快拖则横向拉长/纵向微扁，反之亦然
                                    let normX = max(-1.0, min(1.0, vx / 26.0))
                                    let normY = max(-1.0, min(1.0, vy / 26.0))
                                    let sx = abs(normX) * 0.075 - abs(normY) * 0.045
                                    let sy = abs(normY) * 0.065 - abs(normX) * 0.055
                                    dragStretch = CGSize(
                                        width: max(-0.05, min(0.075, sx)),
                                        height: max(-0.06, min(0.065, sy))
                                    )
                                }
                                onDragChanged(value.translation)
                            }
                            .onEnded { _ in
                                isDragging = false
                                lastDragScreenPoint = nil
                                dragStretch = .zero
                                onDragEnded()
                            }
                    )
                .contextMenu {
                    contextMenuItems
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isIsland ? .top : .center)
        }
        .onChange(of: appState.tickToken) { _, _ in
            triggerTickGlow()
        }
    }

    private func pillScaleSize(useLiquidGlass: Bool) -> CGSize {
        guard !appState.isExpanded else { return CGSize(width: 1.0, height: 1.0) }
        if useLiquidGlass {
            if isDragging {
                return CGSize(
                    width: 1.02 + dragStretch.width,
                    height: 1.02 + dragStretch.height
                )
            }
            if isHovering {
                // 非等比饱满微胀，营造水滴张力感
                return CGSize(width: 1.026, height: 1.036)
            }
            return CGSize(width: 1.0, height: 1.0)
        }
        let s: CGFloat = isHovering ? 1.02 : 1.0
        return CGSize(width: s, height: s)
    }

    @available(macOS 26.0, *)
    private var nativeLiquidGlassMaterial: Glass {
        // 按实际深浅表面内置最佳光学着色浓度，最大化水滴折射与文字对比度平衡
        switch appState.appearanceMode {
        case .darkGlass:
            return Glass.clear.tint(Color.black.opacity(0.08))
        case .lightGlass:
            return Glass.clear.tint(Color.white.opacity(0.14))
        case .autoWallpaper:
            return isDarkSurface
                ? Glass.clear.tint(Color.black.opacity(0.08))
                : Glass.clear.tint(Color.white.opacity(0.14))
        case .system:
            return Glass.clear
        }
    }

    /// 经典毛玻璃模式按桌面主题内置的最佳透明度
    private var optimalClassicOpacity: Double {
        switch appState.appearanceMode {
        case .darkGlass: return 0.86
        case .lightGlass: return 0.88
        case .autoWallpaper: return isDarkSurface ? 0.86 : 0.88
        case .system: return 0.86
        }
    }

    /// 液态玻璃 3D 凸透镜光学层：中心可读性托底 + 顶部弧面反光（Meniscus）+ 底部折射亮带 + 内凹玻璃厚度感
    private func liquidOpticsOverlay(size: CGSize) -> some View {
        ZStack {
            // 0. 中心径向对比度托底：边缘 100% 保持清澈光学折射，中心区域提供柔和对比度
            RadialGradient(
                colors: isDarkSurface
                    ? [Color.black.opacity(appState.isExpanded ? 0.34 : 0.28), Color.black.opacity(appState.isExpanded ? 0.18 : 0.12), Color.clear]
                    : [Color.white.opacity(appState.isExpanded ? 0.38 : 0.30), Color.white.opacity(appState.isExpanded ? 0.18 : 0.12), Color.clear],
                center: .center,
                startRadius: 4,
                endRadius: max(size.width, size.height) * 0.62
            )

            // 1. 顶部水滴曲面镜面高光带（营造 3D 鼓起的凸透镜质感）
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDarkSurface ? 0.34 : 0.62),
                        Color.white.opacity(isDarkSurface ? 0.10 : 0.22),
                        Color.clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: appState.isExpanded ? 26 : max(10, size.height * 0.46))

                Spacer(minLength: 0)

                // 2. 底部二次内反射微亮带（模拟光线从凸透镜底部折返）
                LinearGradient(
                    colors: [
                        Color.clear,
                        Color(red: 0.68, green: 0.88, blue: 1.0).opacity(isDarkSurface ? 0.10 : 0.18),
                        Color.white.opacity(isDarkSurface ? 0.14 : 0.28)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: appState.isExpanded ? 14 : max(6, size.height * 0.24))
            }

            // 3. 边缘微弱内阴影（增强玻璃厚壁与折射边界立体感）
            containerShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDarkSurface ? 0.22 : 0.45),
                            Color.clear,
                            Color.black.opacity(isDarkSurface ? 0.16 : 0.08)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 2.0
                )
                .blur(radius: 1.0)
        }
        .allowsHitTesting(false)
    }

    /// 液态玻璃模式：随指针滑行的曲面镜面高光斑（模拟水珠表面追踪光源）
    private func liquidLensCaustic(size: CGSize) -> some View {
        let unitPoint = UnitPoint(
            x: max(0, min(1, hoverPoint.x / max(1, size.width))),
            y: max(0, min(1, hoverPoint.y / max(1, size.height)))
        )
        return ZStack {
            RadialGradient(
                colors: [
                    Color.white.opacity(isDarkSurface ? 0.26 : 0.44),
                    Color(red: 0.55, green: 0.82, blue: 1.0).opacity(isDarkSurface ? 0.10 : 0.16),
                    .clear
                ],
                center: unitPoint,
                startRadius: 1,
                endRadius: 72
            )

            // 顶部边缘追踪反光弧
            RadialGradient(
                colors: [
                    Color.white.opacity(isDarkSurface ? 0.36 : 0.62),
                    .clear
                ],
                center: UnitPoint(x: unitPoint.x, y: 0.0),
                startRadius: 1,
                endRadius: 56
            )
        }
        .allowsHitTesting(false)
    }

    /// 紧凑态底部极细 1px 多股轮播微进度指示条（悬停或拖拽时自动暂停，切股瞬间重置）
    private func rotationProgressLine(width: CGFloat) -> some View {
        let trackWidth = max(24, width - 36)
        let interval = max(2.0, appState.rotationInterval)
        return TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: isHovering || isDragging)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(appState.rotationCycleStartedAt))
            let progress = min(1.0, elapsed / interval)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isDarkSurface ? Color.white.opacity(0.08) : Color.black.opacity(0.06))
                    .frame(width: trackWidth, height: 1.2)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: isDarkSurface
                                ? [Color.white.opacity(0.22), Color.white.opacity(0.55)]
                                : [Color.black.opacity(0.18), Color.black.opacity(0.42)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(2, trackWidth * progress), height: 1.2)
            }
            .padding(.bottom, 2.5)
        }
        .allowsHitTesting(false)
    }

    // MARK: - 桌面态液态玻璃内部高光与顶部 1px 描边
    private var liquidGlassSheen: some View {
        LinearGradient(
            colors: isDarkSurface
                ? [Color.white.opacity(0.10), Color.white.opacity(0.01), Color.clear]
                : [Color.white.opacity(0.45), Color.white.opacity(0.08), Color.clear],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private func internalSpotlight(size: CGSize) -> some View {
        let unitPoint = UnitPoint(
            x: max(0, min(1, hoverPoint.x / max(1, size.width))),
            y: max(0, min(1, hoverPoint.y / max(1, size.height)))
        )
        return RadialGradient(
            colors: [
                Color.white.opacity(isDarkSurface ? 0.14 : 0.30),
                Color(red: 0.26, green: 0.62, blue: 0.98).opacity(0.08),
                .clear
            ],
            center: unitPoint,
            startRadius: 2,
            endRadius: 85
        )
        .allowsHitTesting(false)
    }

    // MARK: - 悬停跟随多彩发光层（Google AI 模式风格 + 缓速自转）
    @ViewBuilder
    private func hoverAuraLayer(size: CGSize, spinAngle: Angle) -> some View {
        let unitPoint = UnitPoint(
            x: max(0, min(1, hoverPoint.x / max(1, size.width))),
            y: max(0, min(1, hoverPoint.y / max(1, size.height)))
        )

        ZStack {
            containerShape
                .stroke(
                    AngularGradient(
                        colors: Self.aiRainbowColors,
                        center: unitPoint,
                        angle: spinAngle
                    ),
                    lineWidth: 5
                )
                .blur(radius: 7)
                .opacity(0.65)

            containerShape
                .stroke(
                    RadialGradient(
                        colors: [
                            Color.white.opacity(0.75),
                            Color(red: 0.26, green: 0.62, blue: 0.98).opacity(0.45),
                            .clear
                        ],
                        center: unitPoint,
                        startRadius: 2,
                        endRadius: 90
                    ),
                    lineWidth: 3
                )
                .blur(radius: 4)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func borderOverlay(
        size: CGSize,
        isIsland: Bool,
        useLiquidGlass: Bool
    ) -> some View {
        let unitPoint = UnitPoint(
            x: max(0, min(1, hoverPoint.x / max(1, size.width))),
            y: max(0, min(1, hoverPoint.y / max(1, size.height)))
        )

        if !appState.isLowPowerMode && !isDragging && isHovering && !appState.isExpanded {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let elapsed = timeline.date.timeIntervalSince(hoverEnteredAt)
                let spinAngle = Angle.degrees(elapsed * 42.0)
                containerShape
                    .strokeBorder(
                        AngularGradient(
                            colors: Self.aiRainbowColors,
                            center: unitPoint,
                            angle: spinAngle
                        ),
                        lineWidth: 1.5
                    )
            }
            .allowsHitTesting(false)
        } else if tickGlowOpacity > 0.05 {
            containerShape
                .strokeBorder(glowColor.opacity(tickGlowOpacity), lineWidth: 1.3)
        } else if useLiquidGlass {
            // 液态玻璃常态：菲涅耳亮边 + 细微棱镜色散光边（青/白/紫微光过渡）
            ZStack {
                containerShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDarkSurface ? 0.68 : 0.92),
                                Color(red: 0.56, green: 0.86, blue: 1.0).opacity(isDarkSurface ? 0.34 : 0.45),
                                Color(red: 0.85, green: 0.65, blue: 1.0).opacity(isDarkSurface ? 0.24 : 0.30),
                                Color.white.opacity(isDarkSurface ? 0.42 : 0.72)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.1
                    )
            }
            .allowsHitTesting(false)
        } else if !isIsland {
            // 桌面态经典毛玻璃顶部 1px 高光描边
            containerShape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDarkSurface ? 0.30 : 0.65),
                            defaultBorderColor
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
        } else {
            containerShape
                .strokeBorder(defaultBorderColor, lineWidth: 0.75)
        }
    }

    // MARK: - 背景材质（灵动岛纯黑 vs 原生液态玻璃 vs 经典毛玻璃）
    @ViewBuilder
    private func backgroundSurface(cornerRadius: CGFloat, isIsland: Bool, useLiquidGlass: Bool) -> some View {
        if isIsland {
            Color.black
        } else if useLiquidGlass, #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(nativeLiquidGlassMaterial, in: containerShape)
        } else {
            ZStack {
                VisualEffectView(
                    material: visualMaterial,
                    blendingMode: .behindWindow,
                    appearanceName: visualAppearanceName,
                    cornerRadius: cornerRadius
                )
                tintOverlay
            }
            .opacity(optimalClassicOpacity)
        }
    }

    private var activeCornerRadius: CGFloat {
        if appState.displayMode == .dynamicIsland {
            return appState.isExpanded ? 18 : 14
        }
        return appState.isExpanded ? 14 : 17
    }

    private var isDarkSurface: Bool {
        if appState.displayMode == .dynamicIsland { return true }
        switch appState.appearanceMode {
        case .darkGlass:
            return true
        case .lightGlass:
            return false
        case .autoWallpaper:
            if let isLight = appState.isWallpaperLight {
                return !isLight
            }
            return systemColorScheme == .dark
        case .system:
            return systemColorScheme == .dark
        }
    }

    private var visualMaterial: NSVisualEffectView.Material {
        isDarkSurface ? .hudWindow : .popover
    }

    private var visualAppearanceName: NSAppearance.Name? {
        switch appState.appearanceMode {
        case .darkGlass: return .darkAqua
        case .lightGlass: return .aqua
        case .autoWallpaper: return isDarkSurface ? .darkAqua : .aqua
        case .system: return nil
        }
    }

    private var tintOverlay: Color {
        isDarkSurface ? Color.black.opacity(0.28) : Color.white.opacity(0.25)
    }

    private var containerShape: AnyInsettableShape {
        if appState.displayMode == .dynamicIsland {
            let radius: CGFloat = appState.isExpanded ? 18 : 14
            return AnyInsettableShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 0,
                    bottomLeadingRadius: radius,
                    bottomTrailingRadius: radius,
                    topTrailingRadius: 0
                )
            )
        } else {
            let radius: CGFloat = appState.isExpanded ? 14 : 17
            return AnyInsettableShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private var defaultBorderColor: Color {
        if appState.displayMode == .dynamicIsland {
            return Color.white.opacity(0.12)
        }
        return isDarkSurface ? Color.white.opacity(0.14) : Color.black.opacity(0.12)
    }

    // MARK: - 右键菜单
    @ViewBuilder
    private var contextMenuItems: some View {
        Button(appState.displayMode == .dynamicIsland ? "切换为桌面胶囊" : "吸附为顶部灵动岛") {
            appState.toggleDisplayMode()
        }

        if AppState.supportsNativeLiquidGlass && appState.displayMode != .dynamicIsland {
            Button(appState.glassStyle == .liquidGlass ? "切换为经典毛玻璃" : "切换为原生液态玻璃") {
                appState.toggleGlassStyle()
            }
        }

        if let active = appState.activeItem {
            let isPinned = appState.pinnedSymbol == active.symbol
            Button(isPinned ? "取消锁定 \(active.name)" : "锁定显示 \(active.name)") {
                appState.togglePin(active.symbol)
            }
        }

        Button(appState.isExpanded ? "收起列表" : "展开自选股列表") {
            setExpanded(!appState.isExpanded)
        }

        Button("立即刷新行情") {
            Task { await appState.refreshNow() }
        }

        Divider()

        Button("偏好设置...") {
            appState.onOpenSettings?()
        }

        Button("隐藏悬浮窗") {
            appState.setVisibility(false)
        }

        Divider()

        Button("退出 StockPill") {
            NSApp.terminate(nil)
        }
    }

    private func setExpanded(_ expanded: Bool) {
        guard appState.isExpanded != expanded else { return }
        appState.isExpanded = expanded
        onExpandChanged(expanded)
    }

    private func triggerTickGlow() {
        guard let symbol = appState.activeItem?.symbol,
              let dir = appState.lastTickDirection[symbol],
              dir != 0 else { return }

        let pct: Double = dir > 0 ? 1.0 : -1.0
        glowColor = appState.color(for: pct)
        withAnimation(.easeOut(duration: 0.15)) {
            tickGlowOpacity = 0.65
        }
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            withAnimation(.easeIn(duration: 0.35)) {
                tickGlowOpacity = 0
            }
        }
    }
}

/// 包装 NSVisualEffectView 并强制圆角裁剪，彻底消除四角方底纹
private struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode
    let appearanceName: NSAppearance.Name?
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.state = .active
        view.material = material
        view.blendingMode = blendingMode
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        if let appearanceName {
            view.appearance = NSAppearance(named: appearanceName)
        }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.wantsLayer = true
        nsView.layer?.cornerRadius = cornerRadius
        nsView.layer?.cornerCurve = .continuous
        nsView.layer?.masksToBounds = true
        nsView.appearance = appearanceName.flatMap { NSAppearance(named: $0) }
    }
}

/// 类型擦除 InsettableShape，便于统一切换不同圆角形态
private struct AnyInsettableShape: InsettableShape, @unchecked Sendable {
    private let _path: (CGRect) -> Path
    private let _inset: (CGFloat) -> AnyInsettableShape

    init<S: InsettableShape>(_ shape: S) {
        _path = { rect in shape.path(in: rect) }
        _inset = { amount in AnyInsettableShape(shape.inset(by: amount)) }
    }

    func path(in rect: CGRect) -> Path {
        _path(rect)
    }

    func inset(by amount: CGFloat) -> AnyInsettableShape {
        _inset(amount)
    }
}
