import AppKit
import SwiftUI

/// 极致紧凑的单股轮播胶囊视图：简称/代码 + 现价 + 涨跌幅%（刘海屏灵动岛自动分置左右翼）
public struct CompactTickerView: View {
    @Bindable var appState: AppState
    let isDarkSurface: Bool

    @State private var isBadgePulsing: Bool = false

    public init(appState: AppState, isDarkSurface: Bool) {
        self.appState = appState
        self.isDarkSurface = isDarkSurface
    }

    private var isNotchIsland: Bool {
        appState.displayMode == .dynamicIsland && appState.notchWidth > 0
    }

    public var body: some View {
        ZStack {
            ScrollWheelDetector { deltaY in
                if deltaY > 0 {
                    appState.previousTicker()
                } else if deltaY < 0 {
                    appState.nextTicker()
                }
            }

            if let item = appState.activeItem {
                let quote = appState.quotes[item.symbol]
                let changePct = quote?.displayChangePercent ?? 0
                let priceColor = quote != nil ? appState.color(for: changePct, isDarkSurface: isDarkSurface) : secondaryTextColor

                Group {
                    if isNotchIsland {
                        notchWingLayout(item: item, quote: quote, changePct: changePct, priceColor: priceColor)
                    } else {
                        standardPillLayout(item: item, quote: quote, changePct: changePct, priceColor: priceColor)
                    }
                }
                .id(item.symbol)
                .transition(
                    .asymmetric(
                        insertion: .move(edge: appState.scrollDirection >= 0 ? .bottom : .top)
                            .combined(with: .opacity),
                        removal: .move(edge: appState.scrollDirection >= 0 ? .top : .bottom)
                            .combined(with: .opacity)
                    )
                )
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: item.symbol)
            } else {
                Text("暂无自选股")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryTextColor)
            }
        }
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .shadow(
            color: (appState.isLiquidGlassActive && appState.displayMode != .dynamicIsland && isDarkSurface)
                ? Color.black.opacity(0.48)
                : .clear,
            radius: (appState.isLiquidGlassActive && appState.displayMode != .dynamicIsland && isDarkSurface) ? 1.6 : 0,
            x: 0,
            y: (appState.isLiquidGlassActive && appState.displayMode != .dynamicIsland && isDarkSurface) ? 0.5 : 0
        )
        .environment(\.colorScheme, isDarkSurface ? .dark : .light)
        .onChange(of: appState.tickToken) { _, _ in
            triggerBadgePulse()
        }
    }

    private func triggerBadgePulse() {
        guard let symbol = appState.activeItem?.symbol,
              let dir = appState.lastTickDirection[symbol],
              dir != 0 else { return }
        withAnimation(.easeOut(duration: 0.14)) {
            isBadgePulsing = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.easeOut(duration: 0.24)) {
                isBadgePulsing = false
            }
        }
    }

    /// 桌面胶囊 / 无刘海屏灵动岛的单行布局
    private func standardPillLayout(item: WatchlistItem, quote: StockQuote?, changePct: Double, priceColor: Color) -> some View {
        HStack(spacing: 5) {
            leftTickerLabel(item: item, quote: quote, compactWing: false)

            if let quote {
                extendedBadge(quote: quote)
                Spacer(minLength: 2)
                rightPriceBlock(item: item, quote: quote, changePct: changePct, priceColor: priceColor)
            } else {
                Spacer(minLength: 2)
                Text("--")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(secondaryTextColor)
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 11)
        .animation(.easeInOut(duration: 0.2), value: quote?.displayPrice)
    }

    /// 刘海屏顶部灵动岛：左翼显示 Logo+蓄力环与标的简称，中间物理刘海留空，右翼显示现价与涨跌幅
    private func notchWingLayout(item: WatchlistItem, quote: StockQuote?, changePct: Double, priceColor: Color) -> some View {
        HStack(spacing: 0) {
            // 左翼
            HStack(spacing: 3.5) {
                leftTickerLabel(item: item, quote: quote, compactWing: true)
                if let quote {
                    extendedBadge(quote: quote)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
            .padding(.trailing, 3)
            .frame(maxWidth: .infinity, alignment: .leading)

            // 物理刘海区（不放置任何文字，避免被刘海遮挡）
            Spacer()
                .frame(width: appState.notchWidth)

            // 右翼
            HStack(spacing: 3) {
                Spacer(minLength: 0)
                if let quote {
                    rightPriceBlock(item: item, quote: quote, changePct: changePct, priceColor: priceColor, compactWing: true)
                } else {
                    Text("--")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(secondaryTextColor)
                }
            }
            .padding(.leading, 1)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .animation(.easeInOut(duration: 0.2), value: quote?.displayPrice)
    }

    @ViewBuilder
    private func leftTickerLabel(item: WatchlistItem, quote: StockQuote?, compactWing: Bool) -> some View {
        TickerLogoRingView(
            appState: appState,
            item: item,
            quote: quote,
            isDarkSurface: isDarkSurface,
            ringDiameter: compactWing ? 18.0 : 19.5,
            logoDiameter: compactWing ? 13.0 : 14.0,
            lineWidth: compactWing ? 1.45 : 1.55
        )

        if appState.pinnedSymbol == item.symbol {
            Image(systemName: "pin.fill")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.orange)
        }

        Text(shortDisplayName(for: item, quote: quote))
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(primaryTextColor)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    @ViewBuilder
    private func extendedBadge(quote: StockQuote) -> some View {
        if quote.session == .preMarket || quote.session == .postMarket || quote.session == .overnight || quote.session == .hyperliquid7x24 {
            let badgeColor: Color = switch quote.session {
            case .overnight: .indigo
            case .hyperliquid7x24: .teal
            default: .orange
            }
            Text(quote.session.rawValue)
                .font(.system(size: 8, weight: .semibold))
                .padding(.horizontal, 3.5)
                .padding(.vertical, 1)
                .background(badgeColor.opacity(0.24))
                .foregroundStyle(badgeColor)
                .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    @ViewBuilder
    private func rightPriceBlock(
        item: WatchlistItem,
        quote: StockQuote,
        changePct: Double,
        priceColor: Color,
        compactWing: Bool = false
    ) -> some View {
        let tickDir = appState.lastTickDirection[item.symbol] ?? 0
        let baseBadgeOpacity = isDarkSurface ? 0.18 : 0.14
        let activeBadgeOpacity = isBadgePulsing ? (isDarkSurface ? 0.38 : 0.28) : baseBadgeOpacity

        HStack(spacing: compactWing ? 3 : 5) {
            Text(formatPrice(quote.displayPrice))
                .font(.system(size: compactWing ? 11 : 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(primaryTextColor)
                .contentTransition(.numericText(countsDown: tickDir < 0))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .allowsTightening(true)

            Text(formatPercent(changePct))
                .font(.system(size: compactWing ? 10 : 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(priceColor)
                .padding(.horizontal, compactWing ? 3.5 : 5)
                .padding(.vertical, 1.5)
                .background(priceColor.opacity(activeBadgeOpacity))
                .clipShape(Capsule())
                .scaleEffect(isBadgePulsing ? 1.06 : 1.0)
                .contentTransition(.numericText(countsDown: tickDir < 0))
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .allowsTightening(true)
        }
    }

    private var primaryTextColor: Color {
        isDarkSurface ? .white : Color.black.opacity(0.92)
    }

    private var secondaryTextColor: Color {
        isDarkSurface ? Color.white.opacity(0.62) : Color.black.opacity(0.62)
    }

    private func shortDisplayName(for item: WatchlistItem, quote: StockQuote?) -> String {
        let name = quote?.name ?? item.name
        if item.market == .crypto {
            return item.symbol.hasSuffix("-USD") ? String(item.symbol.dropLast(4)) : item.symbol
        }
        if item.market == .usStock {
            return item.symbol
        }
        return name.count > 4 ? String(name.prefix(4)) : name
    }

    private func formatPrice(_ price: Double) -> String {
        String(format: "%.2f", price)
    }

    private func formatPercent(_ pct: Double) -> String {
        let sign = pct > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", pct))%"
    }
}

/// 捕获鼠标滚轮事件以切换轮播标的
private struct ScrollWheelDetector: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ScrollCatcherNSView {
        let view = ScrollCatcherNSView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: ScrollCatcherNSView, context: Context) {
        nsView.onScroll = onScroll
    }

    final class ScrollCatcherNSView: NSView {
        var onScroll: ((CGFloat) -> Void)?
        private var lastFireTime: Date = .distantPast

        override func scrollWheel(with event: NSEvent) {
            let delta = event.scrollingDeltaY
            guard abs(delta) > 1.5 else {
                super.scrollWheel(with: event)
                return
            }
            let now = Date()
            if now.timeIntervalSince(lastFireTime) > 0.18 {
                lastFireTime = now
                onScroll?(delta)
            }
        }
    }
}
