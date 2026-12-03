import UIKit
import SwiftUI
import MAMapKit
import AMapFoundationKit

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // v3：底图改用高德原生 SDK（iOS Key，绑定 Bundle ID），必须先于任何 MAMapView 实例化完成初始化。
        AMapConfig.setupNativeSDK()

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .white
        let root = UIHostingController(rootView: RootView())
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
