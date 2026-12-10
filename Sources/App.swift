import SwiftUI

@main
struct CameraProApp: App {
    init() {
        UserDefaults.standard.register(defaults: Defaults.all)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
