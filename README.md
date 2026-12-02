# 路线选优 iOS App（TrollStore 版）

把「导航路线选优工具」打包成 iPhone 原生 App，通过 TrollStore 永久安装（无需签名、不过期）。

## 功能

- 内置 `route-optimizer-standalone.html`（地图/算路/地点搜索走高德 JS API CDN）
- **豆包 AI 智能规划内嵌**（App 内原生调豆包方舟 API，手机端无需电脑/本地服务即可用 AI）
- **跳转高德 App**：网页里点「发送」/「套用到高德导航」，会调起手机上的高德地图 App 并带入起终点/途经点

## 目录结构

```
ios/
├── project.yml                        XcodeGen 工程描述（用 xcodegen 生成 .xcodeproj）
├── RouteOptimizer/
│   ├── AppDelegate.swift              入口
│   ├── RouteViewController.swift      WKWebView 壳 + 高德跳转 + AI 桥接
│   ├── DoubaoClient.swift             豆包方舟 API 客户端
│   ├── Info.plist
│   └── Resources/
│       └── route-optimizer-standalone.html   内置网页
├── .github/workflows/build-ipa.yml    云端编译 IPA
└── .gitignore                         忽略生成的 .xcodeproj
```

## 编译成 IPA（无需 Mac / 开发者账号 / 证书）

用 GitHub Actions 的免费 macOS runner 编译：

1. 把整个 `ios/` 目录内容上传到一个 **GitHub 仓库**（私有即可），仓库**根目录就是这些内容**（根目录下直接是 `project.yml`、`RouteOptimizer/`、`.github/`）。
2. 打开仓库的 **Actions** 标签页，找到 `Build TrollStore IPA`，点 **Run workflow**。
3. 云端会自动执行：
   - 安装 XcodeGen → `xcodegen generate` 生成 `.xcodeproj`
   - 用 `Zeu1s/trollstore-ipa` 编译并伪签名出 IPA
4. 等待编译完成（约几分钟），在运行结果页下载 artifact `routeoptimizer-ipa`，解压得到 `RouteOptimizer-trollstore.ipa`。

## 安装到 iPhone（TrollStore）

1. 把 `RouteOptimizer-trollstore.ipa` 传到手机（隔空投送 / 网盘 / 微信文件）。
2. 在手机上打开 TrollStore，在「Apps」页点右上角 `+`，选择该 IPA，或通过分享面板选择「用 TrollStore 打开」。
3. 安装完成，桌面出现「路线选优」图标，永久有效。

## 修改内置网页后如何更新

1. 重新生成单文件版：在 `route-optimizer/` 目录运行 `node build-standalone.js`。
2. 把生成的 `route-optimizer-standalone.html` 覆盖到 `ios/RouteOptimizer/Resources/`。
3. 重新推 GitHub、重跑 Actions、重新安装 IPA。

## 豆包 API Key 说明

`DoubaoClient.swift` 中 `apiKey` 已内嵌（个人自用）。若更换 Key，直接改该文件中的 `apiKey` 常量即可。

## 高德 URL Scheme 说明

App 拦截并转发以下 scheme 到系统，用于调起高德地图 App：

- `amapuri://`（通用，安卓/iOS/鸿蒙）
- `iosamap://`（iOS 专用）
- `androidamap://`（安卓）
- `amap://`（备用）

网页端点击「发送到高德」相关链接时，WKWebView 会把这些 scheme 交给系统，由系统唤起已安装的高德地图 App。
