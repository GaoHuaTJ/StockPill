import SwiftUI
import UniformTypeIdentifiers

/// 展开态完整自选股列表、模糊搜索添加与拖拽排序视图
public struct ExpandedWatchlistView: View {
    @Bindable var appState: AppState
    let isDarkSurface: Bool
    let onCollapse: () -> Void

    @State private var searchText: String = ""
    @State private var searchResults: [StockSearchResult] = []
    @State private var isSearching: Bool = false
    @State private var searchTask: Task<Void, Never>?
    @State private var draggingSymbol: String?
    @State private var hoveredSymbol: String?
    @State private var hoveredToolbarId: String?
    @State private var rowHoverX: CGFloat = 0.5
    @Namespace private var rowLensNamespace
    @Namespace private var toolbarGlassNamespace

    private var useLiquidGlass: Bool {
        appState.isLiquidGlassActive && appState.displayMode != .dynamicIsland
    }

    /// Google Gemini 经典四色（蓝 · 绿 · 黄 · 红）
    private static let googleGeminiColors: [Color] = [
        Color(red: 0.26, green: 0.52, blue: 0.96), // Google Blue  #4285F4
        Color(red: 0.20, green: 0.66, blue: 0.33), // Google Green #34A853
        Color(red: 0.98, green: 0.74, blue: 0.02), // Google Yellow #FBBC05
        Color(red: 0.92, green: 0.26, blue: 0.21), // Google Red   #EA4335
        Color(red: 0.26, green: 0.52, blue: 0.96)  // Loop Blue
    ]

    public init(appState: AppState, isDarkSurface: Bool, onCollapse: @escaping () -> Void) {
        self.appState = appState
        self.isDarkSurface = isDarkSurface
        self.onCollapse = onCollapse
    }

    public var body: some View {
        VStack(spacing: 0) {
            if appState.displayMode == .dynamicIsland && appState.notchHeight > 0 {
                // 为 MacBook 物理刘海预留顶部避让空间
                Spacer()
                    .frame(height: appState.notchHeight)
            }
            headerBar
            Divider().opacity(isDarkSurface ? 0.16 : 0.25)
            if !appState.isNonTradingMode {
                searchBar
                Divider().opacity(isDarkSurface ? 0.12 : 0.2)
            }

            if !appState.isNonTradingMode && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchResultList
            } else {
                watchlistScrollView
            }

            footerBar
        }
        .shadow(
            color: (useLiquidGlass && isDarkSurface)
                ? Color.black.opacity(0.45)
                : .clear,
            radius: (useLiquidGlass && isDarkSurface) ? 1.5 : 0,
            x: 0,
            y: (useLiquidGlass && isDarkSurface) ? 0.5 : 0
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, isDarkSurface ? .dark : .light)
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
            searchResults = []
            searchText = ""
        }
    }

    // MARK: - 顶部标题与快捷控制栏
    private var headerBar: some View {
        HStack(spacing: 4) {
            Text("StockPill")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(primaryTextColor)

            if appState.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
            }

            // 中间空白区域支持单击/双击直接收起列表
            Color.clear
                .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                .contentShape(Rectangle())
                .onTapGesture {
                    onCollapse()
                }
                .help("点击此处收起列表")

            headerToolbarButtons
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var headerToolbarButtons: some View {
        if useLiquidGlass {
            HStack(spacing: 4) {
                liquidToolbarButton(
                    id: "mode",
                    systemName: appState.displayMode == .dynamicIsland ? "macwindow.on.rectangle" : "dock.rectangle",
                    help: appState.displayMode == .dynamicIsland ? "切换为桌面胶囊" : "吸附为顶部灵动岛"
                ) {
                    appState.toggleDisplayMode()
                }

                liquidToolbarButton(
                    id: "refresh",
                    systemName: "arrow.clockwise",
                    help: "立即刷新行情"
                ) {
                    Task { await appState.refreshNow() }
                }

                liquidToolbarButton(
                    id: "settings",
                    systemName: "gearshape",
                    help: "偏好设置"
                ) {
                    appState.onOpenSettings?()
                }

                liquidToolbarButton(
                    id: "collapse",
                    systemName: "chevron.up",
                    weight: .semibold,
                    help: "收起"
                ) {
                    onCollapse()
                }
            }
        } else {
            Button {
                appState.toggleDisplayMode()
            } label: {
                Image(systemName: appState.displayMode == .dynamicIsland ? "macwindow.on.rectangle" : "dock.rectangle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(appState.displayMode == .dynamicIsland ? "切换为桌面胶囊" : "吸附为顶部灵动岛")

            Button {
                Task { await appState.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("立即刷新行情")

            Button {
                appState.onOpenSettings?()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("偏好设置")

            Button {
                onCollapse()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("收起")
        }
    }

    private func liquidToolbarButton(
        id: String,
        systemName: String,
        weight: Font.Weight = .regular,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let isHovered = hoveredToolbarId == id
        return Button(action: action) {
            ZStack {
                if isHovered {
                    Circle()
                        .fill(isDarkSurface ? Color.white.opacity(0.16) : Color.black.opacity(0.09))
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    Color.white.opacity(isDarkSurface ? 0.35 : 0.65),
                                    lineWidth: 0.75
                                )
                        )
                        .matchedGeometryEffect(id: "toolbar.hover", in: toolbarGlassNamespace)
                }

                Image(systemName: systemName)
                    .font(.system(size: 11.5, weight: weight))
                    .foregroundStyle(isHovered ? primaryTextColor : secondaryTextColor)
            }
            .frame(width: 25, height: 25)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaleEffect(isHovered ? 1.08 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isHovered)
        .onHover { hovering in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.74)) {
                if hovering {
                    hoveredToolbarId = id
                } else if hoveredToolbarId == id {
                    hoveredToolbarId = nil
                }
            }
        }
        .help(help)
    }

    // MARK: - 模糊搜索框
    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(secondaryTextColor)

            TextField("搜索代码 / 中文名 / 拼音添加...", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(primaryTextColor)
                .onChange(of: searchText) { _, newValue in
                    triggerSearch(query: newValue)
                }
                .onSubmit {
                    if let firstAvailable = searchResults.first(where: { res in
                        !appState.watchlist.contains(where: { $0.symbol == res.symbol })
                    }) {
                        appState.addItem(firstAvailable)
                        searchText = ""
                        searchResults = []
                    }
                }

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryTextColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(searchBarBackground)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    @ViewBuilder
    private var searchBarBackground: some View {
        if useLiquidGlass {
            Capsule()
                .fill(isDarkSurface ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                .overlay(
                    Capsule()
                        .strokeBorder(
                            isDarkSurface ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                            lineWidth: 0.65
                        )
                )
        } else {
            RoundedRectangle(cornerRadius: 7)
                .fill(isDarkSurface ? Color.white.opacity(0.07) : Color.black.opacity(0.05))
        }
    }

    // MARK: - 搜索结果列表
    private var searchResultList: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 2) {
                if isSearching && searchResults.isEmpty {
                    Text("正在搜索...")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryTextColor)
                        .padding(.top, 24)
                } else if searchResults.isEmpty {
                    Text("未找到匹配标的")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryTextColor)
                        .padding(.top, 24)
                } else {
                    ForEach(searchResults) { result in
                        let alreadyAdded = appState.watchlist.contains { $0.symbol == result.symbol }
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(result.name)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(primaryTextColor)
                                    .lineLimit(1)
                                HStack(spacing: 4) {
                                    Text(result.symbol)
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(secondaryTextColor)
                                    Text(result.market.rawValue)
                                        .font(.system(size: 9))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 0.5)
                                        .background(isDarkSurface ? Color.white.opacity(0.1) : Color.black.opacity(0.08))
                                        .foregroundStyle(secondaryTextColor)
                                        .clipShape(RoundedRectangle(cornerRadius: 3))
                                }
                            }

                            Spacer()

                            Button {
                                appState.addItem(result)
                                searchText = ""
                                searchResults = []
                            } label: {
                                Image(systemName: alreadyAdded ? "checkmark.circle.fill" : "plus.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(alreadyAdded ? Color.green : Color.accentColor)
                            }
                            .buttonStyle(.plain)
                            .disabled(alreadyAdded)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isDarkSurface ? Color.white.opacity(0.04) : Color.black.opacity(0.03))
                        )
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    // MARK: - 自选股主列表（支持点击钉选、拖拽排序、悬停删除与 Google 四色流光）
    private var watchlistScrollView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                ForEach(appState.visibleWatchlist) { item in
                    watchlistRow(item)
                        .onDrag {
                            draggingSymbol = item.symbol
                            return NSItemProvider(object: item.symbol as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: WatchlistDropDelegate(
                                targetSymbol: item.symbol,
                                draggingSymbol: $draggingSymbol,
                                appState: appState
                            )
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    private func watchlistRow(_ item: WatchlistItem) -> some View {
        let quote = appState.quotes[item.symbol]
        let isPinned = appState.pinnedSymbol == item.symbol
        let isHovered = hoveredSymbol == item.symbol
        let isGlowActive = (isPinned || isHovered) && !appState.isLowPowerMode
        let changePct = quote?.displayChangePercent ?? 0
        let changeVal = quote?.displayChange ?? 0
        let quoteColor = quote != nil ? appState.color(for: changePct, isDarkSurface: isDarkSurface) : secondaryTextColor
        let focusUnit = UnitPoint(x: isHovered ? rowHoverX : 0.5, y: 0.5)

        let isCurrentActive = appState.activeItem?.symbol == item.symbol
        let activeGlowColor: Color? = {
            guard isCurrentActive else { return nil }
            if changePct > 0.0001 {
                return Color(red: 0.22, green: 0.88, blue: 0.50)
            } else if changePct < -0.0001 {
                return Color(red: 1.0, green: 0.34, blue: 0.32)
            }
            return Color(red: 0.32, green: 0.82, blue: 0.98)
        }()

        return HStack(spacing: 8) {
            TickerLogoBadgeView(
                item: item,
                quoteName: quote?.name,
                size: 19,
                highlightRingColor: activeGlowColor
            )

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                    Text(quote?.name ?? item.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(primaryTextColor)
                        .lineLimit(1)

                    if let quote, quote.session == .preMarket || quote.session == .postMarket || quote.session == .overnight || quote.session == .hyperliquid7x24 {
                        let badgeColor: Color = switch quote.session {
                        case .overnight: .indigo
                        case .hyperliquid7x24: .teal
                        default: .orange
                        }
                        Text(quote.session.rawValue)
                            .font(.system(size: 8.5, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 0.5)
                            .background(badgeColor.opacity(0.24))
                            .foregroundStyle(badgeColor)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                }

                Text(item.symbol)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(secondaryTextColor)
            }

            Spacer(minLength: 4)

            if let history = appState.priceHistory[item.symbol], history.count >= 2 {
                SparklineView(
                    points: history,
                    lineColor: quoteColor
                )
                .frame(width: 46, height: 18)
                .padding(.trailing, 4)
            }

            if let quote {
                let tickDir = appState.lastTickDirection[item.symbol] ?? 0
                VStack(alignment: .trailing, spacing: 1.5) {
                    Text(String(format: "%.2f", quote.displayPrice))
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(primaryTextColor)
                        .contentTransition(.numericText(countsDown: tickDir < 0))

                    HStack(spacing: 4) {
                        Text(formatSigned(changeVal))
                        Text(formatPercent(changePct))
                    }
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(quoteColor)
                    .contentTransition(.numericText(countsDown: tickDir < 0))
                }
            } else {
                Text("--")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(secondaryTextColor)
            }

            if isHovered && !appState.isNonTradingMode {
                Button {
                    appState.removeItem(item)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                }
                .buttonStyle(.plain)
                .help("移除自选")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(rowBackground(isPinned: isPinned, isHovered: isHovered, isGlowActive: isGlowActive, focusUnit: focusUnit))
        .overlay(rowOverlay(isPinned: isPinned, isHovered: isHovered, isGlowActive: isGlowActive, focusUnit: focusUnit))
        .scaleEffect(isHovered ? (useLiquidGlass ? 1.014 : 1.008) : 1.0)
        .animation(
            useLiquidGlass
                ? .spring(response: 0.24, dampingFraction: 0.72)
                : .easeOut(duration: 0.15),
            value: isHovered
        )
        .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isPinned)
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                rowHoverX = max(0.08, min(0.92, location.x / 320.0))
                if hoveredSymbol != item.symbol {
                    if useLiquidGlass {
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.76)) {
                            hoveredSymbol = item.symbol
                        }
                    } else {
                        hoveredSymbol = item.symbol
                    }
                }
            case .ended:
                if hoveredSymbol == item.symbol {
                    if useLiquidGlass {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                            hoveredSymbol = nil
                        }
                    } else {
                        hoveredSymbol = nil
                    }
                }
            }
        }
        .onTapGesture {
            appState.togglePin(item.symbol)
        }
    }

    @ViewBuilder
    private func rowBackground(
        isPinned: Bool,
        isHovered: Bool,
        isGlowActive: Bool,
        focusUnit: UnitPoint
    ) -> some View {
        if useLiquidGlass, #available(macOS 26.0, *) {
            let rowShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            ZStack {
                if isGlowActive {
                    GoogleFlowGlowView(
                        colors: Self.googleGeminiColors,
                        focusUnit: focusUnit,
                        isHovered: isHovered,
                        isPinned: isPinned,
                        isAuraOnly: true,
                        cornerRadius: 10
                    )
                }

                if isPinned && !isHovered {
                    rowShape
                        .fill(Color.accentColor.opacity(isDarkSurface ? 0.14 : 0.10))
                        .glassEffect(.clear.tint(Color.accentColor.opacity(0.12)), in: rowShape)
                }

                // 滑移玻璃透镜（Travel Lens）：清澈光学透镜 + 顶部反光弧在列表行间平滑游走
                if isHovered {
                    ZStack {
                        rowShape
                            .fill(isDarkSurface ? Color.white.opacity(0.05) : Color.white.opacity(0.14))
                            .glassEffect(
                                isPinned
                                    ? .clear.tint(Color.accentColor.opacity(0.16))
                                    : .clear,
                                in: rowShape
                            )

                        rowShape
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isDarkSurface ? 0.45 : 0.78),
                                        Color.white.opacity(isDarkSurface ? 0.08 : 0.18)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    }
                    .matchedGeometryEffect(id: "liquidHoverLens", in: rowLensNamespace)
                }
            }
        } else {
            ZStack {
                if isGlowActive {
                    GoogleFlowGlowView(
                        colors: Self.googleGeminiColors,
                        focusUnit: focusUnit,
                        isHovered: isHovered,
                        isPinned: isPinned,
                        isAuraOnly: true,
                        cornerRadius: 8
                    )
                }

                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isPinned
                          ? Color(red: 0.26, green: 0.52, blue: 0.96).opacity(isDarkSurface ? 0.14 : 0.10)
                          : (isHovered ? (isDarkSurface ? Color.white.opacity(0.08) : Color.black.opacity(0.05)) : .clear))
            }
        }
    }

    @ViewBuilder
    private func rowOverlay(
        isPinned: Bool,
        isHovered: Bool,
        isGlowActive: Bool,
        focusUnit: UnitPoint
    ) -> some View {
        if isGlowActive {
            GoogleFlowGlowView(
                colors: Self.googleGeminiColors,
                focusUnit: focusUnit,
                isHovered: isHovered,
                isPinned: isPinned,
                isAuraOnly: false,
                cornerRadius: useLiquidGlass ? 10 : 8
            )
        }
    }

    // MARK: - 底部状态栏（时段提示 + 长桥连接状态轻提示 + 更新时间）
    private var footerBar: some View {
        HStack(spacing: 6) {
            Text((appState.isNonTradingMode || appState.filterByTradingSession) ? MarketHours.activeMarketLabel() : "显示全部自选股")
                .font(.system(size: 9.5))
                .foregroundStyle(secondaryTextColor)
                .lineLimit(1)

            if !appState.isNonTradingMode {
                longbridgeStatusBadge
            }

            Spacer()
            if let updated = appState.lastUpdatedAt {
                Text("更新 \(updated, format: .dateTime.hour().minute().second())")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(secondaryTextColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isDarkSurface ? Color.white.opacity(0.03) : Color.black.opacity(0.02))
    }

    private var longbridgeStatusBadge: some View {
        let (dotColor, labelText): (Color, String) = {
            switch appState.longbridgeStatus {
            case .connected:
                return (.green, "长桥实时")
            case .expired:
                return (.orange, "长桥需重连")
            case .disconnected:
                return (secondaryTextColor.opacity(0.65), "免费源")
            }
        }()

        return Button {
            appState.onOpenSettings?()
        } label: {
            HStack(spacing: 3.5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5.5, height: 5.5)
                Text(labelText)
                    .font(.system(size: 9))
                    .foregroundStyle(appState.longbridgeStatus == .expired ? .orange : secondaryTextColor)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(statusBadgeBackground)
        }
        .buttonStyle(.plain)
        .help("点击打开设置管理长桥行情连接")
    }

    @ViewBuilder
    private var statusBadgeBackground: some View {
        if useLiquidGlass, #available(macOS 26.0, *) {
            Capsule()
                .fill(isDarkSurface ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.white.opacity(isDarkSurface ? 0.22 : 0.45), lineWidth: 0.6)
                )
        } else {
            Capsule()
                .fill(isDarkSurface ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
        }
    }

    private func triggerSearch(query: String) {
        searchTask?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            searchResults = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let results = await appState.searchStocks(query: trimmed)
            guard !Task.isCancelled else { return }
            searchResults = results
            isSearching = false
        }
    }

    private var primaryTextColor: Color {
        isDarkSurface ? .white : Color.black.opacity(0.92)
    }

    private var secondaryTextColor: Color {
        isDarkSurface ? Color.white.opacity(0.58) : Color.black.opacity(0.60)
    }

    private func formatSigned(_ val: Double) -> String {
        let sign = val > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", val))"
    }

    private func formatPercent(_ pct: Double) -> String {
        let sign = pct > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", pct))%"
    }
}

private struct WatchlistDropDelegate: DropDelegate {
    let targetSymbol: String
    @Binding var draggingSymbol: String?
    let appState: AppState

    func dropEntered(info: DropInfo) {
        guard let draggingSymbol, draggingSymbol != targetSymbol else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            appState.moveItem(from: draggingSymbol, to: targetSymbol)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingSymbol = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

/// 极简原生迷你走势线（Sparkline）：基于近期采样点绘制平滑折线 + 底部微光渐变 + 末端亮点，零额外内存负担
private struct SparklineView: View {
    let points: [Double]
    let lineColor: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let minVal = points.min() ?? 0
            let maxVal = points.max() ?? 0
            let span = maxVal - minVal
            let insetY: CGFloat = 2.5
            let usableH = max(1, h - insetY * 2)

            let coords: [CGPoint] = points.enumerated().map { idx, val in
                let x = points.count > 1 ? w * CGFloat(idx) / CGFloat(points.count - 1) : w / 2
                let ratio: CGFloat = span > 1e-9 ? CGFloat((val - minVal) / span) : 0.5
                let y = insetY + usableH * (1.0 - ratio)
                return CGPoint(x: x, y: y)
            }

            ZStack {
                // 底部极浅面积渐变
                Path { path in
                    guard let first = coords.first, let last = coords.last else { return }
                    path.move(to: CGPoint(x: first.x, y: h))
                    path.addLine(to: first)
                    for pt in coords.dropFirst() {
                        path.addLine(to: pt)
                    }
                    path.addLine(to: CGPoint(x: last.x, y: h))
                    path.closeSubpath()
                }
                .fill(
                    LinearGradient(
                        colors: [lineColor.opacity(0.24), lineColor.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                // 主走势折线
                Path { path in
                    guard let first = coords.first else { return }
                    path.move(to: first)
                    for pt in coords.dropFirst() {
                        path.addLine(to: pt)
                    }
                }
                .stroke(
                    lineColor.opacity(0.92),
                    style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                )

                // 末端最新价亮点
                if let last = coords.last {
                    Circle()
                        .fill(lineColor)
                        .frame(width: 3.2, height: 3.2)
                        .position(last)
                }
            }
        }
        .allowsHitTesting(false)
    }
}

/// 仅对当前悬停/选定行生效的 Google 四色流光视图（避免整表重绘，保持交互丝滑）
private struct GoogleFlowGlowView: View {
    let colors: [Color]
    let focusUnit: UnitPoint
    let isHovered: Bool
    let isPinned: Bool
    let isAuraOnly: Bool
    var cornerRadius: CGFloat = 8

    @State private var startDate: Date = .now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            let elapsed = timeline.date.timeIntervalSince(startDate)
            let angle = Angle.degrees(elapsed * 72.0)

            if isAuraOnly {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        AngularGradient(
                            colors: colors,
                            center: focusUnit,
                            angle: angle
                        ),
                        lineWidth: isHovered ? 2.8 : 2.0
                    )
                    .blur(radius: 4)
                    .opacity(isHovered ? 0.58 : 0.36)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        AngularGradient(
                            colors: colors,
                            center: focusUnit,
                            angle: angle
                        ),
                        lineWidth: isPinned ? 1.4 : 1.2
                    )
            }
        }
        .allowsHitTesting(false)
    }
}
