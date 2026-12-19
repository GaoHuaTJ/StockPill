# StockPill

> 一款极简、轻量的 macOS 原生悬浮股票胶囊应用——支持**桌面液态玻璃胶囊**与**顶部灵动岛**双态无缝切换，实时追踪 A 股、港股、美股（含盘前/盘后/夜盘）、加密货币，并在周末休市时段自动切换 Hyperliquid 7×24 报价。

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)
![Language](https://img.shields.io/badge/language-Swift%206-orange)
![UI](https://img.shields.io/badge/UI-SwiftUI%20%2B%20AppKit-blue)
![Status](https://img.shields.io/badge/status-MVP%20Ready-brightgreen)

---

## 产品功能演示视频

https://github.com/GaoHuaTJ/StockPill/releases/download/v1.0-media/stockpill-intro.mp4

---

## 效果演示

<p align="center">
  <img src="docs/images/demo.gif" width="760" alt="StockPill 交互演示" />
</p>

| 灵动岛 · 紧凑态 | 灵动岛 · 展开态 |
| :---: | :---: |
| <img src="docs/images/1.jpg" width="420" alt="灵动岛紧凑态" /> | <img src="docs/images/2.jpg" width="420" alt="灵动岛展开态" /> |

| 桌面液态玻璃 · 紧凑态 | 桌面液态玻璃 · 展开态 |
| :---: | :---: |
| <img src="docs/images/3.jpg" width="420" alt="桌面液态玻璃紧凑态" /> | <img src="docs/images/4.jpg" width="420" alt="桌面液态玻璃展开态" /> |

---

## 设计理念

不想打开笨重的行情软件，也不想切屏打断当前工作流。**StockPill** 以极小的视觉占用常驻桌面或屏幕顶部刘海区，一眼掌握自选股与大盘动态：

- **想放桌面就放桌面**：自由拖拽停靠在多显示器任意位置，立体液态玻璃质感（顶部高光描边 + 半透明涨跌微胶囊），融入壁纸不抢眼。
- **想放灵动岛就放灵动岛**：拖至屏幕顶部自动吸附并化身为纯黑灵动岛，自动识别 MacBook 物理刘海并分置左右翼；拖离顶部即还原为标准桌面胶囊。

---

## 核心特性

### 1. 桌面胶囊 × 灵动岛双态融合（多显示器支持）
- **原生 Liquid Glass 液态玻璃 & 经典毛玻璃双风格切换**：在 macOS 26+ 原生支持 `.glassEffect(Glass.clear)` 系统级光学折射与双态丝滑过渡（低版本自动回退），并在偏好设置、右键菜单与菜单栏提供一键切换「液态玻璃 / 经典毛玻璃」；
- **水滴果冻物理拖拽 & 惯性预测吸附**：拖拽时随速度产生面积守恒的非等比果冻挤压拉伸与低阻尼 Q 弹回正；拖至任意显示器顶部自动吸附为纯黑灵动岛，拖离顶部还原为桌面胶囊；拖至任意显示器底部中央时结合**静态距离 + 拖拽末端速度惯性预测**（兼顾向上脱离防粘手）顺势吸附并触发触控板微震动反馈（`NSHapticFeedbackManager`）；
- **展开态随拖即收 & 原路精准归位**：展开态直接按住拖拽即可立即收起并跟手跨屏移动；桌面胶囊展开前自动记录原始坐标，收缩时原路严丝合缝归位，彻底杜绝被动移位；
- **硬件刘海原生避让 & 多屏防闪烁**：自动读取 `NSScreen` 刘海几何尺寸分置左右翼；基于 AppKit `NSPanel`（`.statusBar` + `.stationary` + `animationBehavior = .none`）实现稳定置顶与多显示器热插拔自动归位。

### 2. 多市场实时行情、长桥夜盘与休市 7×24 双模式
- **覆盖市场**：
  - **A 股**：上证（`.SH`）、深证（`.SZ`）、北交所（`.BJ`）
  - **港股**：常规及午休时段（`.HK`）
  - **美股**：常规盘中 + 盘前 + 盘后 + **夜盘（Overnight，20:00–03:55 ET）**
  - **加密货币**：`BTC-USD`、`ETH-USD`、`SOL-USD` 等 7×24 全天候行情（Yahoo Finance）
  - **大盘指数与 ETF**：上证指数、深证成指、沪深 300 及主流 ETF
- **开箱即用 + 长桥 OAuth 2.0 增强**：
  - 默认内置免费公开数据源（东方财富 / 腾讯行情互备，Yahoo Finance / 腾讯），无需任何配置即可运行。
  - 在偏好设置中支持**长桥 OpenAPI OAuth 2.0 网页授权**（PKCE + 本地回环回调 + Keychain 安全存储），授权后自动启用长桥实时行情并解锁美股**夜盘**实时报价。
- **交易日 / 非交易日自动双模式切换**：
  - **交易日模式**：按活跃交易时段自动过滤展示（例如 A 股 + 港股 + 美股夜盘并行展示，加密货币全天候显示），保留搜索添加与悬停删除管理。
  - **非交易日模式（Hyperliquid `xyz` 7×24）**：当 A 股、港股、美股全部休市（周末或法定节假日）时，自动锁定展示 **七姐妹（AAPL / MSFT / GOOGL / AMZN / NVDA / META / TSLA）+ SPCX + QQQ (XYZ100)**（并自动保留你自选中的加密货币），从 Hyperliquid `xyz` 市场拉取 7×24 实时报价并打上 `7×24` 标签（自动隐藏搜索框与删除按钮）；周一进入夜盘或开盘后自动切回交易日自选股与常规数据源。
  - **长桥交易日历感知**：授权长桥后后台异步同步 25 天内 `CN` / `HK` / `US` 交易日历（7 天本地持久化缓存 + 启动后避让首屏连接池），精准识别法定节假日休市。

### 3. 极致紧凑的信息展示与动效交互
- **常态（收起态）**：
  - 极致紧凑的单股胶囊，左侧内置 **公司圆形官方 Logo + 外圈发光顺时针蓄力圆弧**（上涨薄荷绿 / 下跌暖红 / 平盘冰青微光，随轮播周期从 12 点钟方向顺时针画满，切股轻盈弹入，悬停/钉选/低电量自动停帧省电）；
  - SF Pro + `.monospacedDigit()` 等宽数字对齐 + **方向感知数字滚动**（涨上滚/跌下滚）+ 价格跳动涨跌幅微胶囊呼吸脉冲；
  - 支持自动轮播（垂直翻页过渡动画 + 底部极细 **1px 轮播微进度条**，可开关）、鼠标滚轮切股、**悬停自动暂停轮播**；
  - **鼠标悬停多彩流光**：悬停时呈现 Google AI 模式风格的环绕炫彩渐变流光、低速自转与内部聚光高光反馈。
- **展开态**：
  - 点击胶囊以类弹簧阻尼曲线平滑展开完整自选股列表，点击顶部标题栏空白处、外部桌面或按 `Esc` 键自动收起；
  - **官方圆形 Logo & 自动缓存**：内置七姐妹 / QQQ / 主流加密货币 11 枚高清官方 Logo（`SPCX` 专属深空蓝渐变圆形 `X` 矢量徽标），新增美股自选时自动后台从免费公开源拉取并缩放存为 `108×108` PNG 本地去重缓存，无图 A 股/港股自动使用品牌色首字圆标兜底；当前轮播高亮行附带静态微光外环；
  - **原生迷你走势线（Sparkline）**：每行自选股内置纯 SwiftUI `Path` 绘制的近期走势折线、渐变底纹与最新价微亮点（单股上限 40 点，总内存不足 10 KB）；
  - **模糊搜索添加**：支持按证券代码、中文名称、拼音首字母搜索，按回车可直接添加第一条匹配标的；
  - **灵活管理**：支持点击锁定钉选（暂停轮播）、拖拽排序与悬停删除，悬停/选定行呈现滑移玻璃透镜与 Google 四色流光效果。
- **智能背景适配与偏好设置**：
  - 桌面主题支持 **深色 / 浅色 / 跟随背景 / 跟随系统** 四档：「跟随背景」通过事件驱动 `ScreenCaptureKit` 单帧区域采样（仅在切桌面、切应用、拖拽落位或点击防抖后抓取 `64×32` 缩略图并即时释放，未授权时降级按壁纸采样），在浅色背景自动切换锐利深黑文字，深色背景自动切换高对比白色文字；
  - 默认**红涨绿跌**（支持一键切换绿涨红跌，深浅背景自动校准红绿对比度）、刷新/轮播间隔自定义、开机自启（`SMAppService`）与菜单栏常驻控制。

### 4. 轻量低耗与原生稳定性
- **极低内存占用**：全链路行情请求采用零缓存 `.ephemeral` `URLSession`；`MarketHours` 复用静态 `Calendar`/`TimeZone` 并对 `visibleWatchlist` 做分钟级缓存；定时与收起时自动裁剪不活跃行情与历史序列，偏好设置窗口关闭即释放整个 SwiftUI 视图树，常驻内存曲线平稳。
- **全场景智能节能（休眠 / 锁屏 / 低电量）**：监听系统休眠、息屏与 **锁屏（`com.apple.screenIsLocked`）** 事件，以及「隐藏悬浮窗」时彻底暂停轮询、轮播与背景监听；接入 **macOS 低电量模式（`NSProcessInfoPowerStateDidChange`）** 自动将刷新间隔延长 2.5 倍并暂停非必要流光动画；长桥 OAuth 状态改为 60 秒低频复核，最大限度减少后台唤醒。
- **网络自适应与单实例保护**：接入 `NWPathMonitor` 实现断网静默暂停、弱网指数退避（上限 30 秒）与联网自动恢复；内置单实例检测防止重复启动。

---

## 技术栈与项目结构

- **开发语言与框架**：Swift 6 + SwiftUI + AppKit（`NSPanel` / `NSStatusItem`）+ `Network` + `CryptoKit` + `Security`
- **构建方式**：Swift Package Manager（纯原生零第三方依赖，可打包为独立 `.app` Bundle）
- **运行环境**：macOS 14+（Apple Silicon / Intel）

```text
StockPill/
├── Package.swift
├── README.md
├── Sources/
│   ├── StockPillCore/
│   │   ├── App/
│   │   │   └── AppState.swift               # 全局状态、分时过滤、长桥授权状态与持久化
│   │   ├── Window/
│   │   │   ├── FloatingPanelController.swift    # NSPanel 悬浮窗、展开归位、事件驱动背景采样与跨屏控制
│   │   │   ├── DockSnapManager.swift            # 多显示器拖拽、速度惯性吸附与刘海几何检测
│   │   │   └── WallpaperBrightnessDetector.swift# ScreenCaptureKit 单帧背景明暗采样与壁纸兜底
│   │   ├── Models/
│   │   │   ├── StockQuote.swift             # 统一行情模型（A股/美股盘前盘后夜盘/指数）
│   │   │   └── WatchlistItem.swift          # 自选股配置模型
│   │   ├── Services/
│   │   │   ├── QuoteService.swift           # 多源调度、分时过滤与休市降频
│   │   │   ├── LogoService.swift            # 预置官方 Logo 加载、磁盘去重缓存与 108×108 自动拉取
│   │   │   ├── LongbridgeOAuthManager.swift # 长桥 OAuth 2.0 (PKCE + 本地回环 + Keychain)
│   │   │   ├── LongbridgeProvider.swift     # 长桥实时行情与美股夜盘数据源
│   │   │   ├── EastMoneyProvider.swift      # 东方财富行情 & 搜索接口
│   │   │   ├── TencentProvider.swift        # 腾讯行情备用源
│   │   │   ├── YahooProvider.swift          # Yahoo Finance 美股盘前盘后与加密货币源
│   │   │   └── HyperliquidProvider.swift    # Hyperliquid xyz 休市 7×24 永续数据源
│   │   ├── Resources/
│   │   │   └── StockLogos/                  # 预置高清官方 PNG Logo（11 枚）
│   │   └── Views/
│   │       ├── PillContainerView.swift      # 液态玻璃/灵动岛双态容器与悬停流光
│   │       ├── TickerLogoRingView.swift     # 圆形官方 Logo、SPCX 矢量徽标与外圈发光蓄力圆弧
│   │       ├── CompactTickerView.swift      # 紧凑单股轮播、垂直翻页与刘海左右翼布局
│   │       ├── ExpandedWatchlistView.swift  # 展开态列表、回车快捷添加与拖拽排序
│   │       └── SettingsView.swift           # 偏好设置与长桥网页授权入口
│   └── StockPill/
│       └── App/
│           └── StockPillApp.swift           # 应用入口与菜单栏管理
├── Tests/
│   └── StockPillSelfTest/
│       └── main.swift                       # 核心解析、分时过滤与夜盘逻辑自测套件
├── Resources/
│   └── AppIcon.icns                         # macOS 原生应用图标
├── docs/
│   └── images/                              # README 演示截图与动图
└── Scripts/
    ├── build_app.sh                         # 编译并打包经典版 StockPill.app 与 StockPill.dmg
    └── build_liquid_app.sh                  # 编译并打包液态玻璃版 StockPill Liquid.app 与 StockPill-Liquid.dmg
```

---

## 下载与安装

### 直接安装（推荐）
前往 [GitHub Releases](https://github.com/GaoHuaTJ/StockPill/releases) 下载最新的 `StockPill.dmg`，双击打开后将 `StockPill.app` 拖入「应用程序（Applications）」即可。

> 注：因应用采用本地签名，首次打开如遇 macOS 提示“无法验证开发者”，可在「系统设置 → 隐私与安全性」中点击「仍要打开」。

### 从源码构建

```bash
# 运行核心单元测试
swift run --disable-sandbox StockPillSelfTest

# 编译 Release 版本并打包为 StockPill Liquid.app（液态玻璃版，推荐）
./Scripts/build_liquid_app.sh

# 启动应用
open "build/StockPill Liquid.app"
```

---

## 开发路线图（Roadmap）

- [x] **Phase 1：基础窗口与双态骨架**
- [x] **Phase 2：多市场行情引擎（A 股 / 美股盘前盘后与夜盘 / 休市降频）**
- [x] **Phase 3：紧凑交互与自选股管理（垂直翻页、悬停暂停、回车搜索添加、拖拽排序）**
- [x] **Phase 4：视觉打磨、长桥 OAuth 2.0 与低耗稳定性加固（液态玻璃、悬停流光、零缓存网络、休眠暂停、多屏归位、单实例保护）**
- [x] **Phase 5：macOS 26 原生 Liquid Glass、实时背景明暗适配、Sparkline 走势线、果冻物理拖拽、公司圆形官方 Logo + 发光蓄力圆弧与深度功耗内存优化（锁屏暂停、低电量降频、速度惯性吸附）**

---

## License

MIT License
