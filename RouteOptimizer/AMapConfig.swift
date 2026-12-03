import Foundation

/// 高德开放平台配置（Web端 JS API Key + 安全密钥）。
///
/// 背景：iOS 原生 SDK 的 Key 需要「iOS平台」类型且与 Bundle ID 绑定，JS Key 不能用于原生 SDK。
/// 本工程的接入方式：
///  1. 算路 / 地点搜索 / 地理编码：原生直接请求 restapi.amap.com，带 JS API 的标识参数
///     `platform=JS&s=rsv3&jscode=<安全密钥>`（与网页版 JS API 内部实际发出的请求一致，实测可用）。
///  2. 底图：WKWebView 加载高德 JS API 2.0（map.html），失败自动切换苹果地图（MapKit）兜底。
enum AMapConfig {
    /// 高德 Web端(JS API) Key
    static let jsKey = "432184fb920b7955e175213f5e919b3e"
    /// 高德安全密钥 securityJsCode
    static let securityJsCode = "5c0ad44ed31e86c347cd6b468c27bf8e"
}
