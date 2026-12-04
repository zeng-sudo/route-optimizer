import Foundation
import UIKit
#if canImport(MAMapKit) && canImport(AMapFoundationKit)
import MAMapKit
import AMapFoundationKit
#endif

/// 高德开放平台配置（两把 Key 各司其职）。
///
/// - iosKey：「iOS平台」类型 Key，绑定 Bundle ID `com.routeoptimizer.app`，只给原生地图 SDK（MAMapKit）用。
///   它不能用于 Web 服务接口（实测返回 USERKEY_PLAT_NOMATCH）。
/// - jsKey + securityJsCode：「Web端(JS API)」类型 Key + 安全密钥，用于算路 / 地点搜索 / 地理编码。
///   JS Key 直接调 Web 服务会返回 USERKEY_PLAT_NOMATCH，带上 JS API 内部实际使用的标识参数
///   `platform=JS&s=rsv3&jscode=<安全密钥>` 后即可正常调用，且不校验 Referer。
enum AMapConfig {
    /// 高德 iOS 平台 Key（安全码 / Bundle ID：com.routeoptimizer.app）
    static var iosKey: String { RuntimeCredentials.value("amapIOSKey") }
    /// 高德 Web端(JS API) Key
    static var jsKey: String { RuntimeCredentials.value("amapJSKey") }
    /// 高德安全密钥 securityJsCode
    static var securityJsCode: String { RuntimeCredentials.value("amapSecurityCode") }

    /// 初始化原生地图 SDK。**必须在任何 MAMapView 实例化之前调用**（AppDelegate 启动时）。
    ///
    /// 通过 ObjC 选择子直接调用：这几处方法名经 Swift 导入后存在多种写法
    /// （如 `sharedServices` 会被改写成 `shared()`），而工程在 Windows 上无法本地编译验证，
    /// 用 IMP 调用可以完全绕开命名歧义，运行效果与直接调用一致。
    static var nativeSDKIncluded: Bool {
        #if canImport(MAMapKit) && canImport(AMapFoundationKit)
        return true
        #else
        return false
        #endif
    }

    static var nativeMapAvailable: Bool { nativeSDKIncluded && !iosKey.isEmpty }

    // Invoke only after an explicit in-app request, never during process launch.
    static func setupNativeSDK() {
        #if canImport(MAMapKit) && canImport(AMapFoundationKit)
        guard nativeMapAvailable else { return }
        // 1. 隐私合规（MAMapView 的类方法，SDK 8.1.0 起必须，否则地图不加载）
        typealias PrivacyShow = @convention(c) (AnyObject, Selector, Int, Int) -> Void
        typealias PrivacyAgree = @convention(c) (AnyObject, Selector, Int) -> Void
        typealias SharedServices = @convention(c) (AnyObject, Selector) -> Unmanaged<AMapServices>?

        if let fn = ObjCCall.imp(MAMapView.self, "updatePrivacyShow:privacyInfo:", as: PrivacyShow.self) {
            fn(MAMapView.self, NSSelectorFromString("updatePrivacyShow:privacyInfo:"),
               AMapPrivacyShowStatus.didShow.rawValue, AMapPrivacyInfoStatus.didContain.rawValue)
        }
        if let fn = ObjCCall.imp(MAMapView.self, "updatePrivacyAgree:", as: PrivacyAgree.self) {
            fn(MAMapView.self, NSSelectorFromString("updatePrivacyAgree:"), AMapPrivacyAgreeStatus.didAgree.rawValue)
        }
        // 2. 设置 iOS Key
        if let fn = ObjCCall.imp(AMapServices.self, "sharedServices", as: SharedServices.self),
           let services = fn(AMapServices.self, NSSelectorFromString("sharedServices"))?.takeUnretainedValue() {
            services.apiKey = iosKey
        }
        #endif
    }
}

// MARK: - ObjC 直接调用辅助

/// 通过选择子取 IMP 后直接调用，用于绕开 Swift 导入命名歧义的 SDK 方法。
#if canImport(MAMapKit) && canImport(AMapFoundationKit)
enum ObjCCall {
    static func imp<T>(_ target: AnyObject, _ selector: String, as type: T.Type) -> T? {
        let sel = NSSelectorFromString(selector)
        guard target.responds(to: sel) else { return nil }
        return unsafeBitCast(target.method(for: sel), to: type)
    }
}
#endif
