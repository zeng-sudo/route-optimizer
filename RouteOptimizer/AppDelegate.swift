import UIKit
import SwiftUI

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // v2：不再依赖高德 iOS 原生 SDK（无需 iOS Key）。
        // 算路/搜索走高德 REST（JS Key + 安全密钥），底图用 WKWebView 承载高德 JS API，MapKit 兜底。

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .white
        let root = UIHostingController(rootView: RootView())
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
