# 路线选优 iOS App（TrollStore 版）v4

把「导航路线选优工具」做成 iPhone **原生 App**（SwiftUI 原生控件 + 高德原生地图），通过 TrollStore 永久安装（无需签名、不过期、无需 Apple 开发者账号）。

## v4 相比 v3 的变化（2026-12-03）

| 项 | v3 | v4（现在） |
|---|---|---|
| 语音输入 | 有（识别不准） | **已移除**（按钮、`SpeechController`、麦克风/语音权限键全部去掉） |
| 地图 | 顶部按钮手动切换高德/苹果 | **默认高德原生（iOS Key）**；加载失败自动降级苹果地图，去掉手动切换按钮 |
| 主题 | 无 | **亮 / 暗主题切换**（顶部栏月亮/太阳按钮，`@AppStorage` 持久化） |
| 不走高速 | AI 择优可能仍选含高速路线 | **硬约束**：勾了「不走高速」且没勾「高速优先」时，AI 只在全程无高速的路线里选 |
| 绕路 | AI 只看策略标签 | **AI 按道路构成（roadMixPercent）+ 里程择优**，避免高德「不走高速」策略为省费绕远 |

## 两把 Key 的分工（`AMapConfig.swift`）

| Key | 类型 | 用途 |
|---|---|---|
| `iosKey` | iOS 平台，安全码 = `com.routeoptimizer.app` | 原生地图 SDK（底图、折线、标注、点击） |
| `jsKey` + `securityJsCode` | Web端(JS API) + 安全密钥 | REST：算路 / POI 搜索 / 地理编码 / 步行 / 骑行 |

> 说明：iOS Key **不能**用于 Web 服务算路（实测 `USERKEY_PLAT_NOMATCH`），所以算路仍必须走 JS Key 的 REST 接口，这层没法去掉；去掉的是 JS API **地图**（v3 已删）和手动切换按钮。
> TrollStore 只是绕过苹果签名，**Bundle ID 仍然存在**，必须和高德控制台 iOS Key 的安全码完全一致，否则地图空白（此时会自动降级苹果地图兜底）。

## 功能

- **原生 UI**：起终点 / 途经点输入、路线策略多选、道路占比结果、AI 智能规划、路线卡片全部原生控件
- **地图底层 + 浮层控件**：地图在最底层，设置面板浮在上方；算路完成自动收起面板露出路线，底部显示摘要条 + 「去高德导航」
- **多色路线**：多条候选路线各一色，选中的更粗；点地图线条或卡片切换；起 / 终 / 途经点打标；自动适配视野
- **手绘路线**：顶部「手绘」→ 点地图加节点（绿=起点、蓝=中间、红=终点）→ 每段自动沿道路匹配 → 「完成」后成为候选路线
- **AI 智能规划**：豆包解析描述 → 回填起终点/途经点/策略 → 自动多策略算路 → 豆包按道路构成择优（避高速时只选无高速路线）
- **道路占比**：选中路线的真实里程占比（高速 / 国道 / 省道 / 县乡）
- **发送到高德**：`iosamap://path` → `amapuri://route/plan/` → 网页版 三级兜底；手绘路线节点作为途经点传入（最多 16 个）

## 源码结构（`RouteOptimizer/`）

| 文件 | 作用 |
|---|---|
| `AppDelegate.swift` | 入口：初始化高德 SDK（隐私合规 + iOS Key） |
| `RootView.swift` | 全部界面：顶部栏（主题切换）、状态提示、手绘工具条、底部浮层、路线卡片 |
| `RouteModel.swift` | 数据模型 + `RoutePalette` 调色板 + `DrawTravel` 出行方式 + `MapMode` |
| `RouteViewModel.swift` | 状态与流程：smartPlan、planRoutes（含避高速推导）、recommend（避高速过滤）、手绘、sendToAMap、mapFailed |
| `AMapConfig.swift` | **两把 Key**（改 Key 只改这里）+ `ObjCCall` 辅助 |
| `AMapService.swift` | 高德 REST 客户端（POI、地理编码、驾车 / 步行 / 骑行分段）+ 道路归类统计 |
| `AMapNativeView.swift` | 高德原生地图封装：折线、标注、点击加节点 / 选线、适配视野、加载失败回调 |
| `AppleMapView.swift` | MapKit 兜底（高德加载失败自动降级；同样支持多色 / 手绘 / 点线切换） |
| `AMapLauncher.swift` | 构造高德 URI 并调起（含出行方式 t 参数） |
| `DoubaoClient.swift` | 豆包方舟 API（parse / recommend，含避高速与不绕路约束） |

> `ObjCCall`：工程在 Windows 上开发、无法本地编译，少数 SDK 方法经 Swift 导入后命名有歧义，统一通过选择子取 IMP 直接调用。

## 编译 IPA（无需 Mac / 开发者账号 / 证书）

1. 把本目录**全部内容**放到 GitHub 仓库根目录（zeng-sudo/route-optimizer）。
2. Actions → `Build TrollStore IPA`（push 到 main 自动触发）。
3. 云端：`xcodegen generate` → `pod install` → 编译 `.xcworkspace`。
4. 下载 artifact 解压得 `RouteOptimizer-trollstore.ipa` → TrollStore 安装。

## 真机验证清单

1. 启动后**直接显示**高德地图（全国视野），无需点任何按钮。若是空白网格：检查高德控制台 iOS Key 的安全码是否为 `com.routeoptimizer.app`（配错会自动切苹果地图并提示）。
2. 输入起终点 → 勾选「不走高速」→ 开始算路 / AI 智能规划：结果里不应有含高速的推荐路线，AI 推荐的是全程无高速路线。
3. 顶部月亮/太阳按钮切换亮暗主题。
4. 右上角「手绘」→ 地图点 2 个以上位置 → 每段出现白边深色路线；「撤销 / 清空 / 完成」可用。
5. 选中路线 → 「去高德导航」：高德 App 打开并带入起终点（手绘带途经点）。

> ⚠️ 仓库为公开仓库，两把高德 Key 与豆包 Key 均硬编码在源码中，建议定期重置。
