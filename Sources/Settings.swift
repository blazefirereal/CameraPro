import SwiftUI
import AVFoundation

enum Key {
    static let useFront = "useFront"
    static let outputVideo = "outputVideo"
    static let flashOn = "flashOn"
    static let zoom = "zoom"
    static let previewMode = "previewMode"
    static let vibrate = "vibrate"
    static let privateGallery = "privateGallery"
    static let silent = "silent"
    static let screenMode = "screenMode"
    static let hideStatusBar = "hideStatusBar"
    static let theme = "theme"
    static let photoStyle = "photoStyle"
    static let videoQuality = "videoQuality"
    static let trigger = "trigger"
    static let galleryLock = "galleryLock"
    static let useTouchID = "useTouchID"
    static let autoBackup = "autoBackup"
    static let showRecTimer = "showRecTimer"
    static let fps60 = "fps60"
    static let maxMinutes = "maxMinutes"
    static let autoRotate = "autoRotate"
    static let distinctBuzz = "distinctBuzz"
    static let groupByDate = "groupByDate"
    static let storageGuard = "storageGuard"
    static let verifyBackup = "verifyBackup"
}

enum PreviewMode: String, CaseIterable, Identifiable {
    case off, small, full
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .small: return "Small"
        case .full: return "Full"
        }
    }
}

enum ScreenMode: String, CaseIterable, Identifiable {
    case normal, black, custom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .normal: return "Normal"
        case .black: return "Black"
        case .custom: return "Picture"
        }
    }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum PhotoStyle: String, CaseIterable, Identifiable {
    case standard, best, portrait
    var id: String { rawValue }
    var title: String {
        switch self {
        case .standard: return "Standard"
        case .best: return "Best quality (slower, sharper)"
        case .portrait: return "Portrait lens (2x telephoto)"
        }
    }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case hd720, hd1080, uhd4k
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hd720: return "720p at 30 fps"
        case .hd1080: return "1080p at 30 fps (60 fps option)"
        case .uhd4k: return "4K at 30 fps"
        }
    }
    var preset: AVCaptureSession.Preset {
        switch self {
        case .hd720: return .hd1280x720
        case .hd1080: return .hd1920x1080
        case .uhd4k: return .hd4K3840x2160
        }
    }
}

enum TriggerMode: String, CaseIterable, Identifiable {
    case button, singleTap, doubleTap, volume
    var id: String { rawValue }
    var title: String {
        switch self {
        case .button: return "Button (double-tap when screen hidden)"
        case .singleTap: return "Single tap the screen"
        case .doubleTap: return "Double-tap the screen"
        case .volume: return "Volume button"
        }
    }
}

enum Defaults {
    static let all: [String: Any] = [
        Key.useFront: false,
        Key.outputVideo: false,
        Key.flashOn: false,
        Key.zoom: 1.0,
        Key.previewMode: PreviewMode.small.rawValue,
        Key.vibrate: true,
        Key.privateGallery: true,
        Key.silent: false,
        Key.screenMode: ScreenMode.normal.rawValue,
        Key.hideStatusBar: false,
        Key.theme: ThemeMode.system.rawValue,
        Key.photoStyle: PhotoStyle.standard.rawValue,
        Key.videoQuality: VideoQuality.hd1080.rawValue,
        Key.trigger: TriggerMode.button.rawValue,
        Key.galleryLock: true,
        Key.useTouchID: true,
        Key.autoBackup: false,
        Key.showRecTimer: false,
        Key.fps60: false,
        Key.maxMinutes: 0,
        Key.autoRotate: false,
        Key.distinctBuzz: true,
        Key.groupByDate: true,
        Key.storageGuard: true,
        Key.verifyBackup: true
    ]
}

struct Themed: ViewModifier {
    @AppStorage(Key.theme) private var theme: ThemeMode = .system
    func body(content: Content) -> some View {
        content.preferredColorScheme(theme.scheme)
    }
}

extension View {
    func themed() -> some View { modifier(Themed()) }
}

enum ScreenImage {
    static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("screen_image.jpg")
    }
    static func save(_ image: UIImage) {
        if let d = image.jpegData(compressionQuality: 0.9) { try? d.write(to: url) }
    }
    static func load() -> UIImage? { UIImage(contentsOfFile: url.path) }
    static func remove() { try? FileManager.default.removeItem(at: url) }
    static var exists: Bool { FileManager.default.fileExists(atPath: url.path) }
}
