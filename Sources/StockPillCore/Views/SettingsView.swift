import SwiftUI

/// 偏好设置窗口视图（无全局快捷键配置）
public struct SettingsView: View {
    @Bindable var appState: AppState

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        Form {
            Section("窗口形态与外观") {
                Picker("展示形态", selection: Binding(
                    get: { appState.displayMode },
                    set: { appState.setDisplayMode($0) }
                )) {
                    ForEach(DisplayMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("桌面主题", selection: $appState.appearanceMode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                HStack {
                    Text("桌面透明度")
                    Slider(value: $appState.pillOpacity, in: 0.45...1.0, step: 0.05)
                    Text("\(Int(appState.pillOpacity * 100))%")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 44, alignment: .trailing)
                }
            }

            Section("行情与展示") {
                Toggle("按交易时段分时显示（A股/美股自动切换）", isOn: $appState.filterByTradingSession)

                Toggle("红涨绿跌（关闭则为绿涨红跌）", isOn: $appState.upColorIsRed)

                HStack {
                    Text("交易时段刷新间隔")
                    Slider(value: $appState.refreshInterval, in: 1...30, step: 1)
                    Text("\(Int(appState.refreshInterval)) 秒")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 48, alignment: .trailing)
                }

                HStack {
                    Text("多股轮播间隔")
                    Slider(value: $appState.rotationInterval, in: 2...30, step: 1)
                    Text("\(Int(appState.rotationInterval)) 秒")
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 48, alignment: .trailing)
                }

                Text("非交易时段自动降频至 60 秒以降低功耗。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("长桥 OpenAPI（美股夜盘支持）") {
                Picker("服务节点", selection: $appState.longbridgeRegion) {
                    ForEach(LongbridgeRegion.allCases, id: \.self) { region in
                        Text(region.rawValue).tag(region)
                    }
                }
                .disabled(appState.isLongbridgeConnected || appState.isAuthorizingLongbridge)

                HStack {
                    if appState.isLongbridgeConnected {
                        Label("已连接长桥账户", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Spacer()
                        Button("断开授权", role: .destructive) {
                            appState.disconnectLongbridge()
                        }
                    } else {
                        Button {
                            appState.authorizeLongbridge()
                        } label: {
                            if appState.isAuthorizingLongbridge {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("等待浏览器授权...")
                                }
                            } else {
                                Text("通过网页授权连接长桥")
                            }
                        }
                        .disabled(appState.isAuthorizingLongbridge)
                    }
                }

                if let err = appState.longbridgeAuthError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Text("授权后美股自动启用长桥实时行情（含夜盘 20:00-03:50 ET、盘前、盘后），并在 A 股盘中同时展示美股夜盘。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("系统") {
                Toggle("开机自动启动", isOn: Binding(
                    get: { appState.launchAtLogin },
                    set: { appState.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
        .frame(width: 390, height: 520)
    }
}
