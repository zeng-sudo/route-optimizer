import UIKit
import SwiftUI

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // 高德 iOS SDK 初始化（拿到 key 后填入）
        AMapConfig.configure()

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .white
        let root = UIHostingController(rootView: RootView())
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
