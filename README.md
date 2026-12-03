# 路线选优 iOS App（TrollStore 版）

把「导航路线选优工具」做成 iPhone **原生 App**（SwiftUI + 高德 iOS 原生 SDK），通过 TrollStore 永久安装（无需签名、不过期）。

## 功能

- **原生 UI**：起终点输入框、路线策略、道路占比、AI 智能规划按钮、语音按钮全部是原生控件，不是网页壳
- **地图底层 + 浮层控件**：高德原生地图在最底层，设置面板浮在上方，上拉显示 / 下拉隐藏
- **豆包 AI 智能规划内嵌**：App 内原生调豆包方舟 API，手机端无需电脑即可用 AI，且**会参考勾选的路线策略**
- **道路占比**：AI 规划后作为**结果**展示（四类道路的占比）
- **原生语音识别**：用苹果 Speech 框架把中文语音转文字填入描述框

## 目录结构

```
ios/
├── Podfile                           CocoaPods 依赖（高德 3D 地图 + 搜索 SDK）
├── project.yml                       XcodeGen 工程描述
├── RouteOptimizer/
│   ├── AppDelegate.swift             SwiftUI 入口
│   ├── RootView.swift                主界面（地图底层 + 浮层控件 + 上拉/下拉）
│   ├── RouteViewModel.swift          状态管理与 AI 智能规划
│   ├── RouteModel.swift              数据模型（策略/道路占比/路线）
│   ├── DoubaoClient.swift            豆包方舟 API 客户端
│   ├── SpeechController.swift        苹果原生语音识别
│   ├── AMapView.swift                高德地图 SwiftUI 封装
│   ├── AMapConfig.swift              高德 SDK 配置（Key + 隐私合规）
│   └── Info.plist
├── .github/workflows/build-ipa.yml   云端编译 IPA
└── .gitignore
```

## 编译成 IPA（无需 Mac / 开发者账号 / 证书）

用 GitHub Actions 的免费 macOS runner 编译：

1. 把整个 `ios/` 目录内容上传到 GitHub 仓库（仓库根目录就是这些内容）。
2. Actions 标签 → `Build TrollStore IPA` → Run workflow。
3. 云端自动执行：装 XcodeGen + CocoaPods → `xcodegen generate` → `pod install` → 编译并伪签名出 IPA。
4. 下载 artifact，解压得到 `RouteOptimizer-trollstore.ipa`。

## 安装到 iPhone（TrollStore）

IPA 传到手机 → TrollStore 打开安装 → 桌面出现「路线选优」图标，永久有效。

## ⚠️ 编译前必须：申请高德 iOS Key

地图要能显示，必须申请高德 **iOS 平台** Key（和网页 JS Key 不同）：

1. 打开 https://lbs.amap.com/ → 注册/登录 → 控制台 → 应用管理 → 创建新应用。
2. 添加 Key，服务平台选 **「iOS平台」**，Bundle ID 填 **`com.routeoptimizer.app`**。
3. 拿到 Key 后，填入 `RouteOptimizer/AMapConfig.swift` 的 `apiKey` 常量，再重新编译。

## 豆包 API Key 说明

`DoubaoClient.swift` 中 `apiKey` 已内嵌（个人自用）。更换 Key 直接改该文件即可。
