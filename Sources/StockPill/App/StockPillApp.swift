import AppKit
import StockPillCore
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var appState: AppState!
    private var panelController: FloatingPanelController!
    private var statusItem: NSStatusItem?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var powerStateObserver: NSObjectProtocol?

    static func main() {
        // 单实例防重复启动
        if let bundleId = Bundle.main.bundleIdentifier {
            let currentPid = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
                .filter { $0.processIdentifier != currentPid }
            if !others.isEmpty {
                exit(0)
            }
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        appState = AppState()
        panelController = FloatingPanelController(appState: appState)
        setupMenuBarItem()
        observeSystemSleepAndWake()
        panelController.show()
        appState.startServices()
    }

    func applicationWillTerminate(_ notification: Notification) {
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
        workspaceObservers.removeAll()

        let distCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers {
            distCenter.removeObserver(observer)
        }
        distributedObservers.removeAll()

        if let powerStateObserver {
            NotificationCenter.default.removeObserver(powerStateObserver)
            self.powerStateObserver = nil
        }

        appState?.stopServices()
    }

    private func observeSystemSleepAndWake() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification
        ]
        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification
        ]

        for name in sleepNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.appState.setSystemSleeping(true)
                }
            }
            workspaceObservers.append(obs)
        }
        for name in wakeNames {
            let obs = wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.appState.setSystemSleeping(false)
                }
            }
            workspaceObservers.append(obs)
        }

        // 监听系统锁屏/解锁，锁屏瞬间立刻暂停轮询与轮播，省电零唤醒
        let distCenter = DistributedNotificationCenter.default()
        let lockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.appState.setScreenLocked(true)
            }
        }
        let unlockObs = distCenter.addObserver(
            forName: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.appState.setScreenLocked(false)
            }
        }
        distributedObservers.append(contentsOf: [lockObs, unlockObs])

        // 监听 macOS 低电量模式切换，自动降频并暂停非必要流光动画
        appState.setLowPowerMode(ProcessInfo.processInfo.isLowPowerModeEnabled)
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            Task { @MainActor [weak self] in
                self?.appState.setLowPowerMode(lowPower)
            }
        }
    }

    private func setupMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "chart.line.uptrend.xyaxis", accessibilityDescription: "StockPill")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let toggleVisTitle = appState.isVisible ? "隐藏悬浮窗" : "显示悬浮窗"
        let visItem = NSMenuItem(title: toggleVisTitle, action: #selector(toggleVisibility), keyEquivalent: "")
        visItem.target = self
        menu.addItem(visItem)

        let modeTitle = (appState.displayMode == .dynamicIsland) ? "切换为桌面胶囊" : "吸附为顶部灵动岛"
        let modeItem = NSMenuItem(title: modeTitle, action: #selector(toggleDisplayMode), keyEquivalent: "")
        modeItem.target = self
        menu.addItem(modeItem)

        if AppState.supportsNativeLiquidGlass && appState.displayMode != .dynamicIsland {
            let glassTitle = (appState.glassStyle == .liquidGlass) ? "玻璃风格：液态玻璃（点此切回经典）" : "玻璃风格：经典毛玻璃（点此切换液态）"
            let glassItem = NSMenuItem(title: glassTitle, action: #selector(toggleGlassStyle), keyEquivalent: "")
            glassItem.target = self
            menu.addItem(glassItem)
        }

        let refreshItem = NSMenuItem(title: "立即刷新行情", action: #selector(refreshQuotes), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "偏好设置...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 StockPill", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleVisibility() {
        panelController.toggleVisibility()
    }

    @objc private func toggleDisplayMode() {
        appState.toggleDisplayMode()
    }

    @objc private func toggleGlassStyle() {
        appState.toggleGlassStyle()
    }

    @objc private func refreshQuotes() {
        Task { await appState.refreshNow() }
    }

    @objc private func openSettings() {
        panelController.showSettingsWindow()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
