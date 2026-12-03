import Foundation
import AMapFoundationKit
import MAMapKit

/// 高德 iOS SDK 全局配置。
/// 注意：iOS 平台的 Key 与网页版 JS Key 不同，需在高德开放平台单独申请「iOS平台」Key，
/// 申请时填写的 Bundle ID 必须与本工程一致：com.routeoptimizer.app
/// 申请地址：https://lbs.amap.com/ → 控制台 → 应用管理 → 创建应用 → 添加 Key（选 iOS 平台）
struct AMapConfig {
    /// 高德 iOS 平台 Key（待申请后填入）
    static let apiKey = "YOUR_AMAP_IOS_KEY"

    static func configure() {
        // 1. 设置 apiKey（iOS 平台通过 Bundle ID 绑定，无需 securityJsCode）
        AMapServices.shared().apiKey = apiKey
        AMapServices.shared().enableHTTPS = true

        // 2. 隐私合规接口（地图 SDK 8.1.0 起必须，且必须在 MAMapView 实例化之前调用）
        //    注意：这是 MAMapView 的「类方法」（class method），不是 AMapServices 的方法。
        MAMapView.updatePrivacyShow(AMapPrivacyShowStatus.didShow, privacyInfo: AMapPrivacyInfoStatus.didContain)
        MAMapView.updatePrivacyAgree(AMapPrivacyAgreeStatus.didAgree)
    }
}
