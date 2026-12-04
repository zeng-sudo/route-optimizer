> **v1.6.2 build 12：** 普通候选路线先校验收费、禁高速、限行及必经点，再以最短有效路线为基准，剔除距离大于等于1.5倍的方案。保留实时手绘和局部衔接；点击完成后追加一次多节点优化，以原匹配路线为对照，保留节点顺序及接近性，驾车遵守收费和禁高速约束；按里程、耗时、掉头、明确难行道路名称及匝道/道路转换动作评分，不把道路名称当作实测路宽，也不保证实时改道可行。无法改善时保留符合约束的原路线。高德 App 会重新算路。

> **v1.6.1 build 11：** 基于 v1.6.0 回退重做；收费及道路策略在规划按钮前、重新算路在 AI 按钮右侧；策略切换不自动算路。恢复边点边匹配的手绘体验，增量优化末端相邻两段，保留前缀道路；使用真实道路端点及掉头代价筛选，未匹配段仅虚线显示。高德 App 会重算，不能保证全局最短或完全复现。

> **v1.6.0 build 9：** 删除 GPT 客户端及配置；收费策略（默认允许收费、少收费、免费）与四类道路选择独立，避拥堵另设。高速未选时过滤已识别高速；其他类别为优先匹配，城市及未识别道路合并至县乡道显示，内部仍保留原始分类。独立路线 ID、差异控制点、手绘节点分批及逐段发送；高德 App 会重新算路，不能保证复现。完整版和轻量版仍支持 iOS 16 安全启动。

> **v1.5.0 build 8：** 四个互斥主策略；切换策略自动重新规划并清除旧候选；禁高速/免费硬过滤（含导航动作、收费距离及小额收费），保留未识别道路提示；避免拥堵使用高德返回的 TMC 距离（缺失时回退接口策略）。豆包主解析，GPT 可选复核和解析备用，密钥在手机设置中保存，默认模型 gpt-4.1-mini。真实道路与导航最终以地图数据为准；高德客户端仍会重新算路。双版本兼容启动保留。

> **v1.4.2 build 7 / 双版本：** 完整版恢复高德原生 SDK，首次及每次启动先显示苹果地图，进入齿轮设置填写密钥并明确选择高德底图。轻量版不链接高德 SDK。两版使用相同 Bundle ID，可互相覆盖安装。公开构建不注入真实密钥；在手机内设置并保存，存储于受 iOS 文件保护的 App 私有目录。高德 Web 服务 Key 优先，也可尝试原 JS Key 与安全密钥组合。若高德原生 SDK 导致进程崩溃，重启后仍默认苹果地图；若发生链接阶段闪退，请安装轻量版。真机尚需验证。

> **v1.4.1 build 6 / iOS 16 兼容版：** 默认 CI 使用不链接高德原生 SDK 的 Xcode 工程，底图改为 Apple MapKit，以隔离启动闪退风险；高德 REST 算路、混合规划和高德 App 跳转保持原逻辑。原生 SDK 源码保留，可通过原 Podfile 在单独的原生构建中使用；仍需配置高德 Web 服务及豆包密钥。兼容版尚需 iOS 16.6 真机验证。

# 路线选优 v1.4.0（build 5）

本版基于用户提供的 v1.3.0 源码重构路线规划核心，保留 SwiftUI、高德原生地图、苹果地图降级、手绘路线和 TrollStore 打包方式。

## 主要变化

- 两种算路入口合一：有自然语言描述时，开始算路也必须解析描述；没有描述则直接进行多策略搜索。用户填写的地点、必经点及策略不会被 AI 静默删除。
- 分段意图（initialPolicy / initialRoadKind / mixedPlan / roadKind）进入实际算路。普通路段可从多个不走高速策略选取，高速段必须含识别到的高速；明确道路类别的分段必须包含该类别，并按里程占比惩罚偏离。并不意味着每一米都在指定类别道路上。
- 无明确分段地点时，从两条不同的实际候选走廊提取节点，调用高德逐段算路、搜索组合；有必经点时按必经点分段组合。每段保留至多六个候选，最终最多十二条；有限搜索而非完整路网全局最优。
- 评分综合耗时、里程、收费、道路偏好、绕行惩罚及限行提示；AI 不再直接决定最终路线。评分权重是本版工程默认值，不是经过实测标定的最优值。
- 按道路名/编号分类，城市/其他和未识别单列，收费桥不等于高速。严格拒绝已识别高速路段，不根据整数百分比判定；高德返回信息不完整时仍不能证明完全无高速。
- 路线按几何形状去重，分段连接和必经点顺序检查；每条候选保存独立导航节点。原始地址不被 POI 名称覆盖，同名异地 POI 提示补充地址。
- iOS URI 使用 URLComponents、POI ID、坐标和有序控制点；系统打开回调失败时才尝试网页。网页最多一个驾车途经点；超限不截断，允许逐段发送。
- 高德客户端会重新规划，不能由 URI 锁定整条自选轨迹，也不能控制现代 iOS 高德的本地驾车偏好。导航前需要用户核对。
- GitHub Actions、工程和 plist 版本统一为 1.4.0/5；增加离线 Swift 核心测试。

## 配置与构建

**原始源码含公开的高德/豆包密钥。本版移除真实密钥，请先在对应平台撤销/重置旧密钥。** 在 GitHub 仓库 Settings → Secrets and variables → Actions → New repository secret 添加：

| Secret | 用途 |
|---|---|
| `AMAP_IOS_KEY` | 高德 iOS 地图 SDK，Bundle ID `com.routeoptimizer.app` |
| `AMAP_WEB_SERVICE_KEY` | 高德官方 Web 服务类型 Key，优先使用 |
| `DOUBAO_API_KEY` | 豆包方舟 API（有自然语言描述时需要） |
| `AMAP_JS_KEY` | 仅旧版兼容，可不配 |
| `AMAP_SECURITY_CODE` | 仅旧版兼容，与 JS Key 配套，可不配 |

CI 通过 `scripts/configure_secrets.py` 生成 `RouteOptimizer/LocalSecrets.swift`（已被 gitignore 忽略）。配置为空时可以编译并离线测试，但地图、算路和 AI 服务可能无法使用。不要将生成文件上传到仓库。密钥写入客户端 IPA 后仍可被提取；若对外发布，REST 与豆包调用应通过自己的鉴权后端代理，而不是将服务端密钥嵌入客户端。

本地 Mac 构建：在终端先设置上述环境变量（勿在 shell 历史中留下真实值），再运行：

```sh
python3 scripts/configure_secrets.py
python3 scripts/test_core.py
xcodegen generate
pod install --repo-update
open RouteOptimizer.xcworkspace
```

Windows 用户可将本源码包覆盖 GitHub 原项目对应文件（注意隐藏目录 `.github` 也要提交），配置 Secrets，然后 push 到 main，或在 Actions 中手动触发 Build TrollStore IPA。成功后下载构建 artifact 中的 IPA，再通过 TrollStore 安装。此次未在 Xcode 中构建，也未对真机签名/安装和在线接口进行测试。

## 目录

- `RouteOptimizer/HybridPlanner.swift`：有限走廊/分段搜索、综合评分、几何校验、导航控制点。
- `RouteOptimizer/RouteViewModel.swift`：输入解析、算路编排、选择及发送逻辑。
- `RouteOptimizer/AMapService.swift`：高德接口、地点解析、道路分类。
- `RouteOptimizer/AMapLauncher.swift`：官方 iOS URI 和网页降级。
- `RouteOptimizer/DoubaoClient.swift`：结构化意图解析。
- `Tests/CoreTests.swift` / `scripts/test_core.py`：核心离线断言及模拟分段算路。
- `REBUILD.md`：真机验收与后续开发计划。
