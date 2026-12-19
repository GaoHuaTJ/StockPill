import AppKit
import SwiftUI

/// 公司圆形官方 Logo + 外圈发光顺时针蓄力圆弧（紧凑态胶囊 / 顶部灵动岛专用）
public struct TickerLogoRingView: View {
    @Bindable var appState: AppState
    let item: WatchlistItem
    let quote: StockQuote?
    let isDarkSurface: Bool
    var ringDiameter: CGFloat = 19.5
    var logoDiameter: CGFloat = 14.0
    var lineWidth: CGFloat = 1.55

    public init(
        appState: AppState,
        item: WatchlistItem,
        quote: StockQuote?,
        isDarkSurface: Bool,
        ringDiameter: CGFloat = 19.5,
        logoDiameter: CGFloat = 14.0,
        lineWidth: CGFloat = 1.55
    ) {
        self.appState = appState
        self.item = item
        self.quote = quote
        self.isDarkSurface = isDarkSurface
        self.ringDiameter = ringDiameter
        self.logoDiameter = logoDiameter
        self.lineWidth = lineWidth
    }

    private var changePercent: Double {
        quote?.displayChangePercent ?? 0
    }

    /// 发光圆弧语义配色：上涨薄荷绿、下跌暖红、平盘科技冰青
    private var ringColor: Color {
        if changePercent > 0.0001 {
            return Color(red: 0.22, green: 0.88, blue: 0.50)
        } else if changePercent < -0.0001 {
            return Color(red: 1.0, green: 0.34, blue: 0.32)
        } else {
            return Color(red: 0.32, green: 0.82, blue: 0.98)
        }
    }

    private var trackColor: Color {
        isDarkSurface ? Color.white.opacity(0.11) : Color.black.opacity(0.10)
    }

    /// 钉选、单股或低电量模式下仅展示静态微光环，零动画唤醒
    private var isStaticRingMode: Bool {
        appState.pinnedSymbol != nil
            || appState.visibleWatchlist.count <= 1
            || appState.isLowPowerMode
    }

    /// 悬停、展开或系统休眠/隐藏/锁屏时暂停 TimelineView 刷新
    private var shouldPauseAnimation: Bool {
        appState.isHoveringPill || appState.isExpanded || appState.isPowerPaused
    }

    public var body: some View {
        ZStack {
            // 1. 玻璃暗底轨
            Circle()
                .stroke(trackColor, lineWidth: lineWidth)
                .frame(width: ringDiameter, height: ringDiameter)

            // 2. 外圈顺时针发光蓄力圆弧（局部 TimelineView，绝不触发整窗重绘）
            if isStaticRingMode {
                Circle()
                    .stroke(
                        ringColor.opacity(appState.isLowPowerMode ? 0.55 : 0.85),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .frame(width: ringDiameter, height: ringDiameter)
                    .shadow(color: ringColor.opacity(appState.isLowPowerMode ? 0.25 : 0.65), radius: 2.5)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPauseAnimation)) { timeline in
                    let interval = max(2.0, appState.rotationInterval)
                    let elapsed = max(0, timeline.date.timeIntervalSince(appState.rotationCycleStartedAt))
                    let progress = min(1.0, elapsed / interval)

                    Circle()
                        .trim(from: 0, to: max(0.02, progress))
                        .stroke(
                            ringColor,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                        .frame(width: ringDiameter, height: ringDiameter)
                        .shadow(color: ringColor.opacity(0.65), radius: 2.5)
                }
            }

            // 3. 居中圆形官方 Logo（与外环之间保留约 1pt 呼吸间隙，切股时轻盈弹入）
            TickerLogoBadgeView(
                item: item,
                quoteName: quote?.name,
                size: logoDiameter
            )
            .id(item.symbol)
            .transition(.scale(scale: 0.82).combined(with: .opacity))
            .animation(.spring(response: 0.28, dampingFraction: 0.74), value: item.symbol)
        }
        .frame(width: ringDiameter + 3, height: ringDiameter + 3)
        .allowsHitTesting(false)
    }
}

/// 简洁圆形公司官方 Logo（支持预置 PNG / 磁盘缓存 / SPCX 深空蓝 X 矢量徽标 / 品牌色首字兜底）
public struct TickerLogoBadgeView: View {
    let item: WatchlistItem
    let quoteName: String?
    let size: CGFloat
    var highlightRingColor: Color? = nil

    private var logoService: LogoService { LogoService.shared }

    public init(
        item: WatchlistItem,
        quoteName: String? = nil,
        size: CGFloat = 19,
        highlightRingColor: Color? = nil
    ) {
        self.item = item
        self.quoteName = quoteName
        self.size = size
        self.highlightRingColor = highlightRingColor
    }

    public var body: some View {
        // 读取 revision 以在后台首次拉取完成落盘后轻量自动刷新
        let _ = logoService.revision
        let image = logoService.cachedImage(for: item.symbol)

        ZStack {
            if LogoService.isSpaceXVectorLogo(symbol: item.symbol) {
                spaceXVectorBadge
            } else if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .background(Color.white.opacity(0.92))
                    .clipShape(Circle())
            } else {
                fallbackMonogramBadge
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
        )
        .overlay {
            if let highlightRingColor {
                Circle()
                    .stroke(highlightRingColor.opacity(0.85), lineWidth: 1.35)
                    .frame(width: size + 3.2, height: size + 3.2)
                    .shadow(color: highlightRingColor.opacity(0.55), radius: 2.2)
            }
        }
        .onAppear {
            logoService.prefetchIfNeeded(for: item)
        }
    }

    /// SPCX（SpaceX）专属深空蓝渐变圆形 X 矢量徽标
    private var spaceXVectorBadge: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.19, blue: 0.42),
                    Color(red: 0.03, green: 0.08, blue: 0.20)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Text("X")
                .font(.system(size: size * 0.58, weight: .bold, design: .rounded))
                .foregroundStyle(
                    LinearGradient(
                        colors: [.white, Color(red: 0.76, green: 0.90, blue: 1.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
    }

    /// 无图标的（A 股/港股/冷门标的）：固定尺寸品牌色圆圈 + 居中首字/首字母优雅兜底
    private var fallbackMonogramBadge: some View {
        let palette: [(Color, Color)] = [
            (Color(red: 0.22, green: 0.48, blue: 0.88), Color(red: 0.12, green: 0.30, blue: 0.68)),
            (Color(red: 0.16, green: 0.62, blue: 0.56), Color(red: 0.09, green: 0.42, blue: 0.38)),
            (Color(red: 0.68, green: 0.28, blue: 0.46), Color(red: 0.48, green: 0.16, blue: 0.32)),
            (Color(red: 0.78, green: 0.44, blue: 0.18), Color(red: 0.58, green: 0.28, blue: 0.10)),
            (Color(red: 0.44, green: 0.34, blue: 0.80), Color(red: 0.28, green: 0.20, blue: 0.60)),
            (Color(red: 0.24, green: 0.54, blue: 0.68), Color(red: 0.14, green: 0.36, blue: 0.48))
        ]
        let hash = item.symbol.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let pair = palette[abs(hash) % palette.count]

        let displayName = (quoteName?.isEmpty == false ? quoteName! : item.name)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let glyph: String = {
            if let first = displayName.first {
                return String(first).uppercased()
            }
            if let first = item.symbol.first {
                return String(first).uppercased()
            }
            return "•"
        }()

        return ZStack {
            LinearGradient(
                colors: [pair.0, pair.1],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Text(glyph)
                .font(.system(size: size * 0.52, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}
