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
    @State private var hoverPoint: CGPoint = CGPoint(x: 112, y: 17)
    @State private var hoverEnteredAt: Date = .now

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
            let contentRectSize = CGSize(
                width: max(40, geo.size.width - outerPad * 2),
                height: max(20, geo.size.height - (isIsland ? outerPad : outerPad * 2))
            )

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isHovering || appState.isExpanded)) { timeline in
                let elapsed = isHovering ? timeline.date.timeIntervalSince(hoverEnteredAt) : 0
                let spinAngle = Angle.degrees(elapsed * 42.0)

                ZStack {
                    // 1. 悬停多彩外发光光晕（位于胶囊外围留白区，不被窗口边界裁切）
                    if isHovering && !appState.isExpanded {
                        hoverAuraLayer(size: contentRectSize, spinAngle: spinAngle)
                            .transition(.opacity)
                    }

                    // 2. 灵动岛顶部左右内凹融合圆角（Inverse Corners）
                    if isIsland {
                        islandTopEars(contentWidth: contentRectSize.width)
                    }

                    // 3. 主体胶囊 / 灵动岛内容
                    ZStack {
                        backgroundSurface(cornerRadius: activeCornerRadius, isIsland: isIsland)

                        // 桌面态立体液态玻璃内部高光光泽
                        if !isIsland {
                            liquidGlassSheen
                        }

                        // 悬停时内部跟随鼠标局部聚光高光（Spotlight）
                        if isHovering && !appState.isExpanded {
                            internalSpotlight(size: contentRectSize)
                        }

                        if appState.isExpanded {
                            ExpandedWatchlistView(
                                appState: appState,
                                isDarkSurface: isDarkSurface,
                                onCollapse: { setExpanded(false) }
                            )
                        } else {
                            CompactTickerView(
                                appState: appState,
                                isDarkSurface: isDarkSurface
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                setExpanded(true)
                            }
                        }
                    }
                    .frame(width: contentRectSize.width, height: contentRectSize.height)
                    .clipShape(containerShape)
                    .overlay(
                        borderOverlay(size: contentRectSize, spinAngle: spinAngle, isIsland: isIsland)
                    )
                    .shadow(
                        color: Color.black.opacity(isIsland ? 0.36 : 0.24),
                        radius: appState.isExpanded ? 10 : 6,
                        x: 0,
                        y: 3
                    )
                    .scaleEffect((isHovering && !appState.isExpanded) ? 1.02 : 1.0)
                    .animation(.spring(response: 0.26, dampingFraction: 0.72), value: isHovering)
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
                                onDragChanged(value.translation)
                            }
                            .onEnded { _ in
                                onDragEnded()
                            }
                    )
                    .contextMenu {
                        contextMenuItems
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isIsland ? .top : .center)
            }
        }
        .onChange(of: appState.tickToken) { _, _ in
            triggerTickGlow()
        }
    }

    // MARK: - 灵动岛顶部内凹融合圆角（Inverse Corners）
    private func islandTopEars(contentWidth: CGFloat) -> some View {
        let earSize: CGFloat = 8
        return HStack(spacing: 0) {
            NotchEarShape(isLeft: true)
                .fill(Color.black)
                .frame(width: earSize, height: earSize)
            Spacer()
                .frame(width: contentWidth)
            NotchEarShape(isLeft: false)
                .fill(Color.black)
                .frame(width: earSize, height: earSize)
        }
        .frame(width: contentWidth + earSize * 2, height: earSize, alignment: .top)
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
    private func borderOverlay(size: CGSize, spinAngle: Angle, isIsland: Bool) -> some View {
        let unitPoint = UnitPoint(
            x: max(0, min(1, hoverPoint.x / max(1, size.width))),
            y: max(0, min(1, hoverPoint.y / max(1, size.height)))
        )

        if isHovering && !appState.isExpanded {
            containerShape
                .strokeBorder(
                    AngularGradient(
                        colors: Self.aiRainbowColors,
                        center: unitPoint,
                        angle: spinAngle
                    ),
                    lineWidth: 1.5
                )
        } else if tickGlowOpacity > 0.05 {
            containerShape
                .strokeBorder(glowColor.opacity(tickGlowOpacity), lineWidth: 1.3)
        } else if !isIsland {
            // 桌面态液态玻璃顶部 1px 高光描边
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

    // MARK: - 背景材质（灵动岛纯黑 vs 桌面毛玻璃，严格圆角遮罩无方底纹）
    @ViewBuilder
    private func backgroundSurface(cornerRadius: CGFloat, isIsland: Bool) -> some View {
        if isIsland {
            Color.black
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
            .opacity(appState.pillOpacity)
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
        case .darkGlass: return true
        case .lightGlass: return false
        case .system: return systemColorScheme == .dark
        }
    }

    private var visualMaterial: NSVisualEffectView.Material {
        isDarkSurface ? .hudWindow : .popover
    }

    private var visualAppearanceName: NSAppearance.Name? {
        switch appState.appearanceMode {
        case .darkGlass: return .darkAqua
        case .lightGlass: return .aqua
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

/// 灵动岛顶部外侧反向内凹圆角形状
private struct NotchEarShape: Shape {
    let isLeft: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if isLeft {
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.maxY),
                control: CGPoint(x: rect.maxX, y: rect.minY)
            )
            path.closeSubpath()
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX, y: rect.maxY),
                control: CGPoint(x: rect.minX, y: rect.minY)
            )
            path.closeSubpath()
        }
        return path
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
