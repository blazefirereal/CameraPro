import SwiftUI

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        UserDefaults.standard.bool(forKey: Key.autoRotate) ? .allButUpsideDown : .portrait
    }
}

@main
struct CameraProApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        UserDefaults.standard.register(defaults: Defaults.all)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
