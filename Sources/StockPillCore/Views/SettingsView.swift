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

                Picker("玻璃材质风格", selection: $appState.glassStyle) {
                    ForEach(GlassStyle.allCases, id: \.self) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                if AppState.supportsNativeLiquidGlass {
                    Text(appState.glassStyle == .liquidGlass
                         ? "已启用 macOS 26 原生 Liquid Glass：支持系统级光学折射、液滴融合过渡、悬停按压透镜形变与列表滑移透镜。"
                         : "经典毛玻璃模式（原版）：使用 NSVisualEffectView 磨砂背景与多彩悬停流光，可随时切换液态玻璃对比。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("当前 macOS 版本低于 26，液态玻璃选项将自动回退为经典毛玻璃。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("桌面主题", selection: $appState.appearanceMode) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }

                if appState.appearanceMode == .autoWallpaper {
                    if WallpaperBrightnessDetector.hasScreenCapturePermission {
                        Text(appState.backdropSampleStatus.isEmpty
                             ? "已启用背景实时适配：自动单帧采样胶囊背后画面明暗。"
                             : "当前检测：\(appState.backdropSampleStatus)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        HStack(spacing: 8) {
                            Text("未获录屏权限（勾选后需退出并重启 StockPill Liquid 生效，当前仅按壁纸适配）。")
                                .font(.caption)
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("去授权") {
                                WallpaperBrightnessDetector.requestScreenCapturePermission()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }

            Section("行情与展示") {
                Toggle("按交易时段分时显示（A股/美股自动切换）", isOn: $appState.filterByTradingSession)

                Toggle("红涨绿跌（关闭则为绿涨红跌）", isOn: $appState.upColorIsRed)

                Toggle("显示多股轮播微进度条", isOn: $appState.showRotationProgressBar)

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

                Text(appState.isLowPowerMode
                     ? "当前处于低电量模式：已自动延长刷新间隔并暂停旋转流光以延长续航。"
                     : "非交易时段自动降频至 60 秒；锁屏或休眠时自动暂停轮询以降低功耗。")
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
        .frame(width: 390, height: 525)
    }
}
