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
    public static let compactPillContentSize = CGSize(width: 224, height: 34)
    public static let expandedContentSize = CGSize(width: 348, height: 388)

    private let appState: AppState
    private let snapManager = DockSnapManager()
    private let panel: StockPillPanel
    private var settingsWindow: NSWindow?
    private var settingsWindowDelegate: SettingsWindowCloseDelegate?
    private var screenObserver: NSObjectProtocol?
    private var dragStartScreenPoint: NSPoint?
    private var dragStartPanelOrigin: NSPoint?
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
    }

    private func observeScreenChanges() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reconcileScreenBounds()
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
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
    }

    private func bindCallbacks() {
        appState.onDisplayModeChanged = { [weak self] mode in
            self?.transitionToMode(mode)
        }
        appState.onVisibilityChanged = { [weak self] visible in
            guard let self else { return }
            if visible {
                self.panel.orderFrontRegardless()
            } else {
                self.panel.orderOut(nil)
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
            targetFrame = snapManager.dynamicIslandFrame(contentSize: contentSize, on: screen)
        } else {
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
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.24
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(targetFrame, display: true)
        }

        if expanded {
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: false)
            installCollapseMonitors()
        } else {
            removeCollapseMonitors()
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
            ctx.duration = 0.26
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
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

        if dragStartScreenPoint == nil {
            dragStartScreenPoint = currentMouse
            dragStartPanelOrigin = panel.frame.origin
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
        dragStartScreenPoint = nil
        dragStartPanelOrigin = nil

        let mouse = NSEvent.mouseLocation
        let screen = snapManager.screen(for: mouse) ?? currentScreen()
        syncNotchInfo(for: screen)

        if snapManager.shouldSnapToIsland(panelFrame: panel.frame, on: screen) {
            appState.displayMode = .dynamicIsland
            transitionToMode(.dynamicIsland, on: screen)
        } else {
            appState.displayMode = .floatingPill
            let pillSize = Self.panelSize(
                forContentSize: targetContentSize(isIsland: false, expanded: appState.isExpanded, screen: screen),
                isIsland: false
            )
            let safeOrigin: NSPoint
            if snapManager.shouldSnapToBottomCenter(panelFrame: panel.frame, on: screen) {
                safeOrigin = snapManager.bottomCenterOrigin(panelSize: pillSize, on: screen)
            } else {
                safeOrigin = snapManager.clampedOrigin(panel.frame.origin, size: pillSize, on: screen)
            }
            let targetFrame = NSRect(origin: safeOrigin, size: pillSize)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(targetFrame, display: true)
            }
            snapManager.saveFloatingOrigin(safeOrigin)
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
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 520),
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
