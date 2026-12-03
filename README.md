# 路线选优 iOS App（TrollStore 版）v3

把「导航路线选优工具」做成 iPhone **原生 App**（SwiftUI 原生控件 + 高德原生地图），通过 TrollStore 永久安装（无需签名、不过期、无需 Apple 开发者账号）。

## v3 相比 v2 的变化（2026-12-03）

| 能力 | v2 | v3（现在） |
|---|---|---|
| 底图 | WKWebView 承载高德 JS API | **高德原生 SDK（MAMapKit 9.7.0）**，用 **iOS 平台 Key**（安全码 / Bundle ID：`com.routeoptimizer.app`） |
| 算路 / 搜索 / 地理编码 | 高德 REST（JS Key + 安全密钥） | 不变，仍走 REST（iOS Key 不能调 Web 服务，实测 `USERKEY_PLAT_NOMATCH`） |
| 路线配色 | 按策略取色 → 同策略的多条备选撞色 | **每条路线独立颜色**（按序号取 8 色调色板），地图 / 卡片 / 底部条一致 |
| 手绘路线 | 无 | **点地图加节点，相邻节点之间自动沿道路匹配**（驾车 / 步行 / 骑行），节点数不限；可撤销 / 清空；完成后作为一条候选路线，可整条发送到高德（节点作为途经点） |
| 兜底 | JS 地图失败自动切苹果地图 | 顶部按钮手动切换苹果地图（MapKit），功能与高德地图一致 |
| 依赖 | 无 | CocoaPods：`AMap3DMap`（IPA 约 30MB） |

## 两把 Key 的分工（`AMapConfig.swift`）

| Key | 类型 | 用途 |
|---|---|---|
| `iosKey` | iOS 平台，安全码 = `com.routeoptimizer.app` | 原生地图 SDK（底图、折线、标注、点击） |
| `jsKey` + `securityJsCode` | Web端(JS API) + 安全密钥 | REST：算路 / POI 搜索 / 地理编码 / 步行 / 骑行 |

> TrollStore 只是绕过了苹果签名，**Bundle ID 仍然存在**，必须和高德控制台里 iOS Key 的安全码完全一致，否则地图空白。

## 功能

- **原生 UI**：起终点 / 途经点输入、路线策略多选、道路占比结果、AI 智能规划、语音按钮、路线卡片全部原生控件
- **地图底层 + 浮层控件**：地图在最底层，设置面板浮在上方；算路完成自动收起面板露出路线，底部显示摘要条 + 「去高德导航」
- **多色路线**：多条候选路线各一色，选中的更粗；点地图线条或卡片切换；起 / 终 / 途经点打标；自动适配视野
- **手绘路线**：右上角「手绘」→ 点地图加节点（绿=起点、蓝=中间、红=终点，按序号标注）→ 每段自动沿道路匹配（白边深色实线；未匹配前先画灰线）→ 「完成」后成为候选路线
- **AI 智能规划**：豆包解析描述 → 回填起终点/途经点/策略 → 自动多策略算路 → 豆包择优
- **道路占比**：选中路线的真实里程占比（高速 / 国道 / 省道 / 县乡）
- **发送到高德**：`iosamap://path` → `amapuri://route/plan/` → 网页版 三级兜底；手绘路线节点作为途经点传入（高德对途经点数量有上限，最多传 16 个）

## 源码结构（`RouteOptimizer/`）

| 文件 | 作用 |
|---|---|
| `AppDelegate.swift` | 入口：初始化高德 SDK（隐私合规 + iOS Key） |
| `RootView.swift` | 全部界面：顶部栏、状态提示、手绘工具条、底部浮层、路线卡片 |
| `RouteModel.swift` | 数据模型 + `RoutePalette` 调色板 + `DrawTravel` 出行方式 |
| `RouteViewModel.swift` | 状态与流程：smartPlan、planRoutes、手绘（beginDraw / addDrawPoint / undo / clear / endDraw）、sendToAMap |
| `AMapConfig.swift` | **两把 Key**（改 Key 只改这里）+ `ObjCCall` 辅助 |
| `AMapService.swift` | 高德 REST 客户端（POI、地理编码、驾车 / 步行 / 骑行分段）+ 道路归类统计 |
| `AMapNativeView.swift` | 高德原生地图封装：折线、标注、点击加节点 / 选线、适配视野 |
| `AppleMapView.swift` | MapKit 兜底（同样支持多色 / 手绘 / 点线切换） |
| `AMapLauncher.swift` | 构造高德 URI 并调起（含出行方式 t 参数） |
| `SpeechController.swift` | 苹果原生语音识别 |
| `DoubaoClient.swift` | 豆包方舟 API（parse / recommend） |

> `ObjCCall`：工程在 Windows 上开发、无法本地编译，少数 SDK 方法（`convertPoint:toCoordinateFromView:`、`setVisibleMapRect:edgePadding:animated:`、`sharedServices` 等）经 Swift 导入后命名有歧义，统一通过选择子取 IMP 直接调用，效果与直接调用一致。

## 编译 IPA（无需 Mac / 开发者账号 / 证书）

1. 把本目录**全部内容**放到 GitHub 仓库根目录（zeng-sudo/route-optimizer）。
2. Actions → `Build TrollStore IPA`（push 到 main 自动触发）。
3. 云端：`xcodegen generate` → `pod install` → 编译 `.xcworkspace`。
4. 下载 artifact 解压得 `RouteOptimizer-trollstore.ipa` → TrollStore 安装。

## 真机验证清单

1. 启动后直接显示高德地图（全国视野）。若是空白网格：检查高德控制台 iOS Key 的安全码是否为 `com.routeoptimizer.app`。
2. 输入起终点 → 开始算路 / AI 智能规划：地图出现**多条不同颜色**的路线，卡片前面的小圆点颜色与之一致。
3. 右上角「手绘」→ 地图上点 2 个以上位置 → 每段出现白边深色路线；切换「驾车 / 步行 / 骑行」会重新匹配；「撤销 / 清空 / 完成」可用。
4. 选中手绘路线 → 「去高德导航」：高德 App 打开并带入所有节点。
5. 顶部「地图 · 高德 / 地图 · 苹果」可切换底图，两种地图都能点线切换、手绘。

> ⚠️ 仓库为公开仓库，两把高德 Key 与豆包 Key 均硬编码在源码中，建议定期重置。
