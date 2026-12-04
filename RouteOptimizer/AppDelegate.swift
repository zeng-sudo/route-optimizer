import UIKit
import SwiftUI

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // Always launch with MapKit. The user can enable AMap after the app is visible.

        let window = UIWindow(frame: UIScreen.main.bounds)
        window.backgroundColor = .white
        let root = UIHostingController(rootView: RootView())
        window.rootViewController = root
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
