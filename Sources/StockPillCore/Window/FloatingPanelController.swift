import AppKit
import SwiftUI

/// 自定义无边框全屏置顶 NSPanel
final class StockPillPanel: NSPanel {
    var allowKeyFocus: Bool = false

    override var canBecomeKey: Bool { allowKeyFocus }
    override var canBecomeMain: Bool { false }
}

/// 悬浮窗控制器：管理 NSPanel 全屏置顶、展开/收起尺寸过渡与拖拽吸附
@MainActor
public final class FloatingPanelController {
    public static let compactPillContentSize = CGSize(width: 246, height: 34)
    public static let expandedContentSize = CGSize(width: 348, height: 388)

    private let appState: AppState
    private let snapManager = DockSnapManager()
    private let panel: StockPillPanel
    private var settingsWindow: NSWindow?
    private var settingsWindowDelegate: SettingsWindowCloseDelegate?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var activeAppObserver: NSObjectProtocol?
    private var backdropClickMonitor: Any?
    private var backdropSampleTask: Task<Void, Never>?
    private var isSystemSleeping: Bool = false
    private var lastBackdropSampleAt: Date = .distantPast
    private var dragStartScreenPoint: NSPoint?
    private var dragStartPanelOrigin: NSPoint?
    /// 拖拽末端速度追踪（用于底部中央吸附的惯性预测）
    private var lastDragSamplePoint: NSPoint?
    private var lastDragSampleTime: TimeInterval = 0
    private var dragVelocity: CGVector = .zero
    /// 记录桌面胶囊展开前的精确 frame，确保收缩时 100% 原路归位不发生被动移位
    private var preExpandPanelFrame: NSRect?
    private var outsideClickMonitor: Any?
    private var localEscapeMonitor: Any?

    public init(appState: AppState) {
        self.appState = appState

        let initialScreen = NSScreen.main ?? NSScreen.screens.first!
        let notch = snapManager.notchGeometry(for: initialScreen)
        appState.notchWidth = notch.width
        appState.notchHeight = notch.height

        let initialFrame: NSRect
        if appState.displayMode == .dynamicIsland {
            let contentSize = snapManager.compactIslandContentSize(for: initialScreen)
            initialFrame = snapManager.dynamicIslandFrame(contentSize: contentSize, on: initialScreen)
        } else {
            let panelSize = Self.panelSize(forContentSize: Self.compactPillContentSize, isIsland: false)
            let origin = snapManager.restoredFloatingOrigin(panelSize: panelSize, on: initialScreen)
            initialFrame = NSRect(origin: origin, size: panelSize)
        }

        self.panel = StockPillPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        configurePanel()
        bindCallbacks()
        installRootView()
        observeScreenChanges()
        scheduleBackdropSample(delayMs: 120)
        syncBackdropMonitors()
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileScreenBounds()
                self?.scheduleBackdropSample(delayMs: 180)
            }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // 切桌面空间动画落稳后单帧采样胶囊背后实际画面明暗
                self?.scheduleBackdropSample(delayMs: 220)
            }
        }
        activeAppObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // 忽略 StockPill 自身激活（如展开列表/打开设置）引起的无效采样
            if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
               app.processIdentifier == ProcessInfo.processInfo.processIdentifier {
                return
            }
            Task { @MainActor [weak self] in
                self?.scheduleBackdropSample(delayMs: 180)
            }
        }
    }

    /// 事件驱动单帧采样胶囊背后画面明暗（防抖合并 + 休眠静默，抓完即释放，零后台定时轮询）
    private func scheduleBackdropSample(delayMs: UInt64 = 150, respectCooldown: Bool = false) {
        guard appState.appearanceMode == .autoWallpaper,
              appState.displayMode != .dynamicIsland,
              appState.isVisible,
              !isSystemSleeping else { return }

        if respectCooldown && Date().timeIntervalSince(lastBackdropSampleAt) < 0.8 {
            return
        }

        backdropSampleTask?.cancel()
        backdropSampleTask = Task { @MainActor [weak self] in
            if delayMs > 0 {
                try? await Task.sleep(for: .milliseconds(delayMs))
            }
            guard !Task.isCancelled, let self else { return }
            guard self.appState.appearanceMode == .autoWallpaper,
                  self.appState.displayMode != .dynamicIsland,
                  self.appState.isVisible,
                  !self.isSystemSleeping else { return }

            self.lastBackdropSampleAt = Date()
            let screen = self.panel.screen ?? self.currentScreen()
            let result = await WallpaperBrightnessDetector.sampleBackdrop(for: self.panel.frame, on: screen)
            guard !Task.isCancelled else { return }

            if let result {
                let pct = Int((result.luminance * 100).rounded())
                let newIsLight = WallpaperBrightnessDetector.resolveIsLight(
                    luminance: result.luminance,
                    previouslyLight: self.appState.isWallpaperLight
                )
                self.appState.backdropSampleStatus = "\(result.note) · 亮度 \(pct)% → \(newIsLight ? "浅色" : "深色")"
                if self.appState.isWallpaperLight != newIsLight {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        self.appState.isWallpaperLight = newIsLight
                    }
                }
            }
        }
    }

    /// 按需启停全局点击轻监听（仅在“跟随背景”且非休眠/非隐藏时启用，用于感知浏览器切标签等交互；静止时零唤醒）
    private func syncBackdropMonitors() {
        let shouldMonitor = appState.appearanceMode == .autoWallpaper
            && appState.displayMode != .dynamicIsland
            && appState.isVisible
            && !isSystemSleeping

        if shouldMonitor {
            if backdropClickMonitor == nil {
                backdropClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self, self.dragStartScreenPoint == nil else { return }
                        self.scheduleBackdropSample(delayMs: 400, respectCooldown: true)
                    }
                }
            }
        } else {
            backdropSampleTask?.cancel()
            backdropSampleTask = nil
            if let monitor = backdropClickMonitor {
                NSEvent.removeMonitor(monitor)
                backdropClickMonitor = nil
            }
        }
    }

    /// 显示器插拔或分辨率切换时自动归位，防止窗口落到不可见坐标外
    private func reconcileScreenBounds() {
        guard let fallbackScreen = NSScreen.main ?? NSScreen.screens.first else { return }
        let matchedScreen = NSScreen.screens.first { $0.frame.intersects(panel.frame) } ?? fallbackScreen
        syncNotchInfo(for: matchedScreen)

        if appState.displayMode == .dynamicIsland {
            let contentSize = targetContentSize(isIsland: true, expanded: appState.isExpanded, screen: matchedScreen)
            let frame = snapManager.dynamicIslandFrame(contentSize: contentSize, on: matchedScreen)
            panel.setFrame(frame, display: true)
        } else {
            let contentSize = targetContentSize(isIsland: false, expanded: appState.isExpanded, screen: matchedScreen)
            let panelSize = Self.panelSize(forContentSize: contentSize, isIsland: false)
            let safeOrigin = snapManager.clampedOrigin(panel.frame.origin, size: panelSize, on: matchedScreen)
            panel.setFrame(NSRect(origin: safeOrigin, size: panelSize), display: true)
            snapManager.saveFloatingOrigin(safeOrigin)
            // 拖拽落位后采样新位置背后的真实画面明暗
            scheduleBackdropSample(delayMs: 220)
        }
    }

    private static func panelSize(forContentSize contentSize: CGSize, isIsland: Bool) -> CGSize {
        let pad = DockSnapManager.outerGlowPadding
        if isIsland {
            return CGSize(width: contentSize.width + pad * 2, height: contentSize.height + pad)
        }
        return CGSize(width: contentSize.width + pad * 2, height: contentSize.height + pad * 2)
    }

    private func configurePanel() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // 使用 .statusBar 层级（避免 .screenSaver 高于 Dock 空间合成层导致普通多桌面切换闪烁重排）
        panel.level = .statusBar
        // 加入 .stationary + animationBehavior = .none，尽量保持切换普通桌面空间时固定在表层
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
    }

    private func bindCallbacks() {
        appState.onDisplayModeChanged = { [weak self] mode in
            self?.transitionToMode(mode)
            self?.syncBackdropMonitors()
            if mode == .floatingPill {
                self?.scheduleBackdropSample(delayMs: 300)
            }
        }
        appState.onAppearanceModeChanged = { [weak self] mode in
            guard let self else { return }
            self.syncBackdropMonitors()
            guard mode == .autoWallpaper else { return }
            if !WallpaperBrightnessDetector.hasScreenCapturePermission {
                WallpaperBrightnessDetector.requestScreenCapturePermission()
            }
            self.scheduleBackdropSample(delayMs: 80)
        }
        appState.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.panel.orderFrontRegardless()
                self.scheduleBackdropSample(delayMs: 120)
            } else {
                self.panel.orderOut(nil)
            }
            self.syncBackdropMonitors()
        }
        appState.onSystemSleepChanged = { [weak self] sleeping in
            guard let self else { return }
            self.isSystemSleeping = sleeping
            self.syncBackdropMonitors()
            if !sleeping {
                self.scheduleBackdropSample(delayMs: 300)
            }
        }
        appState.onOpenSettings = { [weak self] in
            self?.showSettingsWindow()
        }
    }

    private func installRootView() {
        let rootView = PillContainerView(
            appState: appState,
            onExpandChanged: { [weak self] expanded in
                self?.updateExpandedState(expanded)
            },
            onDragChanged: { [weak self] translation in
                self?.handleDrag(translation: translation)
            },
            onDragEnded: { [weak self] in
                self?.handleDragEnd()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = hosting
    }

    public func show() {
        appState.isVisible = true
        panel.orderFrontRegardless()
    }

    public func toggleVisibility() {
        appState.setVisibility(!appState.isVisible)
    }

    // MARK: - 展开 / 收起尺寸调整
    private func updateExpandedState(_ expanded: Bool) {
        panel.allowKeyFocus = expanded
        let screen = currentScreen()
        syncNotchInfo(for: screen)
        let currentFrame = panel.frame

        let isIsland = (appState.displayMode == .dynamicIsland)
        let contentSize = targetContentSize(isIsland: isIsland, expanded: expanded, screen: screen)
        let targetPanelSize = Self.panelSize(forContentSize: contentSize, isIsland: isIsland)

        let targetFrame: NSRect
        if isIsland {
            preExpandPanelFrame = nil
            targetFrame = snapManager.dynamicIslandFrame(contentSize: contentSize, on: screen)
        } else if expanded {
            preExpandPanelFrame = currentFrame
            let isNearBottom = currentFrame.midY < screen.frame.midY
            let wasHorizontallyCentered = abs(currentFrame.midX - screen.frame.midX) <= 18
            let targetX = wasHorizontallyCentered
                ? round(screen.frame.midX - targetPanelSize.width / 2)
                : currentFrame.minX
            let targetY = isNearBottom
                ? currentFrame.minY
                : (currentFrame.maxY - targetPanelSize.height)
            let rawOrigin = NSPoint(x: targetX, y: targetY)
            let clamped = snapManager.clampedOrigin(rawOrigin, size: targetPanelSize, on: screen)
            targetFrame = NSRect(origin: clamped, size: targetPanelSize)
        } else {
            // 收缩时优先精确回到展开前记录的原始位置，彻底避免“向上展开却向下/向上错位收缩”
            if let savedFrame = preExpandPanelFrame {
                let clamped = snapManager.clampedOrigin(savedFrame.origin, size: targetPanelSize, on: screen)
                targetFrame = NSRect(origin: clamped, size: targetPanelSize)
                preExpandPanelFrame = nil
            } else {
                let isNearBottom = currentFrame.midY < screen.frame.midY
                let wasHorizontallyCentered = abs(currentFrame.midX - screen.frame.midX) <= 18
                let targetX = wasHorizontallyCentered
                    ? round(screen.frame.midX - targetPanelSize.width / 2)
                    : currentFrame.minX
                let targetY = isNearBottom
                    ? currentFrame.minY
                    : (currentFrame.maxY - targetPanelSize.height)
                let clamped = snapManager.clampedOrigin(NSPoint(x: targetX, y: targetY), size: targetPanelSize, on: screen)
                targetFrame = NSRect(origin: clamped, size: targetPanelSize)
            }
        }

        NSAnimationContext.runAnimationGroup { ctx in
            // 刘海态与桌面胶囊统一采用从容丝滑的展开/收缩曲线
            ctx.duration = expanded ? 0.38 : 0.32
            ctx.timingFunction = expanded
                ? CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.30, 1.0)
                : CAMediaTimingFunction(controlPoints: 0.32, 0.0, 0.20, 1.0)
            panel.animator().setFrame(targetFrame, display: true)
        }

        if expanded {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: false)
            installCollapseMonitors()
        } else {
            removeCollapseMonitors()
            appState.pruneInactiveQuoteCaches()
        }
    }

    private func installCollapseMonitors() {
        removeCollapseMonitors()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.appState.isExpanded else { return }
                let clickLoc = NSEvent.mouseLocation
                if !self.panel.frame.contains(clickLoc) {
                    self.collapseFromExternalEvent()
                }
            }
        }
        localEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, let self, self.appState.isExpanded {
                self.collapseFromExternalEvent()
                return nil
            }
            return event
        }
    }

    private func removeCollapseMonitors() {
        if let monitor = outsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            outsideClickMonitor = nil
        }
        if let monitor = localEscapeMonitor {
            NSEvent.removeMonitor(monitor)
            localEscapeMonitor = nil
        }
    }

    private func collapseFromExternalEvent() {
        guard appState.isExpanded else { return }
        appState.isExpanded = false
        updateExpandedState(false)
    }

    // MARK: - 形态切换动画
    private func transitionToMode(_ mode: DisplayMode, on targetScreen: NSScreen? = nil) {
        let screen = targetScreen ?? currentScreen()
        syncNotchInfo(for: screen)
        let isIsland = (mode == .dynamicIsland)
        let contentSize = targetContentSize(isIsland: isIsland, expanded: appState.isExpanded, screen: screen)

        let targetFrame: NSRect
        if isIsland {
            targetFrame = snapManager.dynamicIslandFrame(contentSize: contentSize, on: screen)
        } else {
            let panelSize = Self.panelSize(forContentSize: contentSize, isIsland: false)
            let origin = snapManager.restoredFloatingOrigin(panelSize: panelSize, on: screen)
            targetFrame = NSRect(origin: origin, size: panelSize)
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private func targetContentSize(isIsland: Bool, expanded: Bool, screen: NSScreen) -> CGSize {
        if expanded {
            if isIsland {
                let notch = snapManager.notchGeometry(for: screen)
                let minW = max(Self.expandedContentSize.width, notch.hasNotch ? notch.width + 160 : 348)
                let extraH: CGFloat = notch.hasNotch ? notch.height : 0
                return CGSize(width: minW, height: Self.expandedContentSize.height + extraH)
            }
            return Self.expandedContentSize
        } else {
            return isIsland
                ? snapManager.compactIslandContentSize(for: screen)
                : Self.compactPillContentSize
        }
    }

    private func syncNotchInfo(for screen: NSScreen) {
        let notch = snapManager.notchGeometry(for: screen)
        appState.notchWidth = notch.width
        appState.notchHeight = notch.height
    }

    // MARK: - 拖拽移动与跨屏顶部吸附检测（支持展开态起拖自动收起为胶囊）
    private func handleDrag(translation: CGSize) {
        let currentMouse = NSEvent.mouseLocation
        let screen = snapManager.screen(for: currentMouse) ?? currentScreen()
        syncNotchInfo(for: screen)

        // 若在展开状态下开始拖拽，立即收起为紧凑胶囊并居中吸附到鼠标下方，保证跟手不跳变
        if appState.isExpanded {
            preExpandPanelFrame = nil
            appState.isExpanded = false
            panel.allowKeyFocus = false
            let isIsland = (appState.displayMode == .dynamicIsland)
            let compactSize = Self.panelSize(
                forContentSize: targetContentSize(isIsland: isIsland, expanded: false, screen: screen),
                isIsland: isIsland
            )
            let recentered = NSPoint(
                x: currentMouse.x - compactSize.width / 2,
                y: currentMouse.y - compactSize.height / 2
            )
            let safeOrigin = snapManager.clampedToAllScreens(recentered, size: compactSize)
            panel.setFrame(NSRect(origin: safeOrigin, size: compactSize), display: true)
            dragStartScreenPoint = currentMouse
            dragStartPanelOrigin = safeOrigin
        }

        let nowTime = ProcessInfo.processInfo.systemUptime
        if dragStartScreenPoint == nil {
            dragStartScreenPoint = currentMouse
            dragStartPanelOrigin = panel.frame.origin
            lastDragSamplePoint = currentMouse
            lastDragSampleTime = nowTime
            dragVelocity = .zero
        } else if let prevPoint = lastDragSamplePoint {
            let dt = nowTime - lastDragSampleTime
            if dt >= 0.006 {
                let instVx = (currentMouse.x - prevPoint.x) / dt
                let instVy = (currentMouse.y - prevPoint.y) / dt
                // 指数平滑滤波，既灵敏跟手又过滤单帧鼠标抖动
                let alpha: CGFloat = 0.45
                dragVelocity = CGVector(
                    dx: dragVelocity.dx * (1 - alpha) + instVx * alpha,
                    dy: dragVelocity.dy * (1 - alpha) + instVy * alpha
                )
                lastDragSamplePoint = currentMouse
                lastDragSampleTime = nowTime
            }
        }
        guard let startMouse = dragStartScreenPoint, let startOrigin = dragStartPanelOrigin else { return }

        let dx = currentMouse.x - startMouse.x
        let dy = currentMouse.y - startMouse.y

        let proposed = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
        let clamped = snapManager.clampedToAllScreens(proposed, size: panel.frame.size)
        panel.setFrameOrigin(clamped)

        let frame = panel.frame
        if appState.displayMode == .floatingPill && snapManager.shouldSnapToIsland(panelFrame: frame, on: screen) {
            appState.displayMode = .dynamicIsland
        } else if appState.displayMode == .dynamicIsland && snapManager.shouldDetachFromIsland(panelFrame: frame, on: screen) {
            appState.displayMode = .floatingPill
            let pillSize = Self.panelSize(
                forContentSize: targetContentSize(isIsland: false, expanded: appState.isExpanded, screen: screen),
                isIsland: false
            )
            // 脱离灵动岛时立即恢复桌面胶囊标准尺寸，并以鼠标为中心对齐
            let recentered = NSPoint(
                x: currentMouse.x - pillSize.width / 2,
                y: currentMouse.y - pillSize.height / 2
            )
            let safeRecentered = snapManager.clampedToAllScreens(recentered, size: pillSize)
            panel.setFrame(NSRect(origin: safeRecentered, size: pillSize), display: true)
            dragStartScreenPoint = currentMouse
            dragStartPanelOrigin = safeRecentered
        }
    }

    private func handleDragEnd() {
        let nowTime = ProcessInfo.processInfo.systemUptime
        // 若松手前已停顿超过 120ms，认为用户主动悬停轻放，清空惯性速度避免误吸
        let releaseVelocity: CGVector = (nowTime - lastDragSampleTime <= 0.12) ? dragVelocity : .zero

        dragStartScreenPoint = nil
        dragStartPanelOrigin = nil
        lastDragSamplePoint = nil
        dragVelocity = .zero

        let mouse = NSEvent.mouseLocation
        let screen = snapManager.screen(for: mouse) ?? currentScreen()
        syncNotchInfo(for: screen)

        if snapManager.shouldSnapToIsland(panelFrame: panel.frame, on: screen) {
            appState.displayMode = .dynamicIsland
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            transitionToMode(.dynamicIsland, on: screen)
        } else {
            appState.displayMode = .floatingPill
            let pillSize = Self.panelSize(
                forContentSize: targetContentSize(isIsland: false, expanded: appState.isExpanded, screen: screen),
                isIsland: false
            )
            let safeOrigin: NSPoint
            let snappedBottom: Bool
            if snapManager.shouldSnapToBottomCenter(panelFrame: panel.frame, velocity: releaseVelocity, on: screen) {
                safeOrigin = snapManager.bottomCenterOrigin(panelSize: pillSize, on: screen)
                snappedBottom = true
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            } else {
                safeOrigin = snapManager.clampedOrigin(panel.frame.origin, size: pillSize, on: screen)
                snappedBottom = false
            }
            let targetFrame = NSRect(origin: safeOrigin, size: pillSize)
            let moveDistance = hypot(safeOrigin.x - panel.frame.origin.x, safeOrigin.y - panel.frame.origin.y)
            let duration = snappedBottom ? min(0.34, max(0.22, 0.20 + Double(moveDistance) / 1400.0)) : 0.18
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.timingFunction = snappedBottom
                    ? CAMediaTimingFunction(controlPoints: 0.18, 1.0, 0.32, 1.0)
                    : CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
            snapManager.saveFloatingOrigin(safeOrigin)
            // 拖拽落位后采样新位置背后的真实画面明暗
            scheduleBackdropSample(delayMs: 220)
        }
    }

    private func currentScreen() -> NSScreen {
        snapManager.screen(for: NSEvent.mouseLocation) ?? panel.screen ?? NSScreen.main ?? NSScreen.screens.first!
    }

    // MARK: - 设置窗口
    public func showSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 525),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "StockPill 偏好设置"
        window.center()
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(appState: appState))

        // 关闭窗口时释放强引用，立即回收 SwiftUI Form 视图树与显存
        let delegate = SettingsWindowCloseDelegate { [weak self] in
            self?.settingsWindow?.contentView = nil
            self?.settingsWindow = nil
            self?.settingsWindowDelegate = nil
        }
        window.delegate = delegate
        self.settingsWindowDelegate = delegate
        self.settingsWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private final class SettingsWindowCloseDelegate: NSObject, NSWindowDelegate {
    private let onClose: @MainActor () -> Void

    init(onClose: @escaping @MainActor () -> Void) {
        self.onClose = onClose
    }

    func windowWillClose(_ notification: Notification) {
        Task { @MainActor in
            onClose()
        }
    }
}
