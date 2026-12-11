import SwiftUI
import PhotosUI

struct SettingsView: View {
    @ObservedObject var camera: CameraManager
    @ObservedObject private var vault = VaultManager.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage(Key.useFront) private var useFront = false
    @AppStorage(Key.outputVideo) private var outputVideo = false
    @AppStorage(Key.flashOn) private var flashOn = false
    @AppStorage(Key.zoom) private var zoom = 1.0
    @AppStorage(Key.previewMode) private var previewMode: PreviewMode = .small
    @AppStorage(Key.vibrate) private var vibrate = true
    @AppStorage(Key.privateGallery) private var privateGallery = true
    @AppStorage(Key.silent) private var silent = false
    @AppStorage(Key.screenMode) private var screenMode: ScreenMode = .normal
    @AppStorage(Key.hideStatusBar) private var hideStatusBar = false
    @AppStorage(Key.theme) private var theme: ThemeMode = .system
    @AppStorage(Key.photoStyle) private var photoStyle: PhotoStyle = .standard
    @AppStorage(Key.videoQuality) private var videoQuality: VideoQuality = .hd1080
    @AppStorage(Key.trigger) private var trigger: TriggerMode = .button
    @AppStorage(Key.galleryLock) private var galleryLock = true
    @AppStorage(Key.useTouchID) private var useTouchID = true
    @AppStorage(Key.autoBackup) private var autoBackup = false
    @AppStorage(Key.showRecTimer) private var showRecTimer = false
    @AppStorage(Key.fps60) private var fps60 = false
    @AppStorage(Key.maxMinutes) private var maxMinutes = 0
    @AppStorage(Key.autoRotate) private var autoRotate = false
    @AppStorage(Key.distinctBuzz) private var distinctBuzz = true
    @AppStorage(Key.groupByDate) private var groupByDate = true
    @AppStorage(Key.storageGuard) private var storageGuard = true
    @AppStorage(Key.verifyBackup) private var verifyBackup = true

    enum SettingsSheet: String, Identifiable {
        case picker, setPIN, removePIN
        var id: String { rawValue }
    }

    @State private var sheet: SettingsSheet?
    @State private var hasImage = ScreenImage.exists

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Camera")) {
                    Picker("Camera", selection: $useFront) {
                        Text("Back").tag(false)
                        Text("Front").tag(true)
                    }
                    .pickerStyle(.segmented)

                    Picker("Output", selection: $outputVideo) {
                        Text("Photo").tag(false)
                        Text("Video").tag(true)
                    }
                    .pickerStyle(.segmented)

                    if !useFront {
                        Toggle("Flash / torch", isOn: $flashOn)
                    }

                    if camera.maxZoom > 1.01 {
                        VStack(alignment: .leading) {
                            Text("Zoom: " + String(format: "%.1f", zoom) + "x")
                            Slider(value: $zoom, in: 1...Double(camera.maxZoom))
                        }
                    }
                }

                Section(header: Text("Photo"),
                        footer: Text("Portrait lens uses the 2x telephoto camera on the back, great for people. Panorama and blurred-background portrait mode are not included in this version.")) {
                    Picker("Photo style", selection: $photoStyle) {
                        ForEach(PhotoStyle.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section(header: Text("Video"),
                        footer: Text("iPhone 7 Plus normal video. Back camera: 4K at 30 fps, 1080p at 30 fps, 1080p at 60 fps, 720p at 30 fps. Front camera: 1080p at 30 fps only. When the max length is reached, recording stops by itself and the video is still saved.")) {
                    if useFront {
                        Text("Front camera: 1080p at 30 fps only")
                    } else {
                        Picker("Quality", selection: $videoQuality) {
                            ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                        }
                        if videoQuality == .hd1080 {
                            Toggle("Record at 60 fps", isOn: $fps60)
                        }
                    }
                    Picker("Max recording length", selection: $maxMinutes) {
                        Text("No limit").tag(0)
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("10 minutes").tag(10)
                        Text("30 minutes").tag(30)
                        Text("60 minutes").tag(60)
                    }
                    Toggle("Show recording timer", isOn: $showRecTimer)
                }

                Section(header: Text("Preview")) {
                    Picker("Preview", selection: $previewMode) {
                        ForEach(PreviewMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("Shutter"),
                        footer: Text("Silent photo mode takes the picture without the shutter sound (it grabs a frame from the camera, so the file is a little lower resolution). Video start/stop sounds follow your iPhone's silent switch, so flip it to silent. Single tap takes the shot when you tap any empty part of the screen.")) {
                    Toggle("Vibrate when I click", isOn: $vibrate)
                    Toggle("Different buzz: 1 = start, 2 = stop recording", isOn: $distinctBuzz)
                        .disabled(!vibrate)
                    Toggle("Silent photos (no shutter sound)", isOn: $silent)
                    Picker("Trigger", selection: $trigger) {
                        ForEach(TriggerMode.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section(header: Text("Storage"),
                        footer: Text("ON: saved only inside this app (private gallery). OFF: saved to your normal Photos app.")) {
                    Toggle("Use private gallery", isOn: $privateGallery)
                    Toggle("Group gallery by date", isOn: $groupByDate)
                    Toggle("Storage & battery guard (warns, auto-stops video)", isOn: $storageGuard)
                }

                Section(header: Text("Security & backup"),
                        footer: Text("Your PIN (6 to 12 digits) locks the private gallery and encrypts the backup file. It cannot be recovered if you forget it. Auto backup adds every new private photo or video to the encrypted backup, and \"Check backup after saving\" reads each one back to make sure it is intact. Open the gallery and tap the lock icon to back up everything, restore, export or delete the backup. You can't remove the PIN while a backup exists.")) {
                    if vault.hasPIN {
                        Toggle("Lock private gallery", isOn: $galleryLock)
                        Toggle("Unlock with Touch ID", isOn: $useTouchID)
                        Toggle("Auto backup (encrypted)", isOn: $autoBackup)
                        Toggle("Check backup after saving", isOn: $verifyBackup)
                        Button("Remove PIN", role: .destructive) { sheet = .removePIN }
                    } else {
                        Button("Set PIN") { sheet = .setPIN }
                    }
                }

                Section(header: Text("Screen"),
                        footer: Text("Pick Black or Picture, then tap the eye icon on the camera screen. Black sets brightness to the minimum (an LCD screen like the 7 Plus can never be fully off). Press and hold the screen for 1.5 seconds to come back. \"Hide status bar\" removes the clock and battery inside this app. No app can change the iPhone lock screen itself.")) {
                    Picker("Screen", selection: $screenMode) {
                        ForEach(ScreenMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if screenMode == .custom {
                        Button(hasImage ? "Change picture" : "Choose picture") { sheet = .picker }
                        if hasImage {
                            Button("Remove picture", role: .destructive) {
                                ScreenImage.remove()
                                hasImage = false
                            }
                        }
                    }
                    Toggle("Hide status bar (clock and battery)", isOn: $hideStatusBar)
                }

                Section(header: Text("Look")) {
                    Picker("Theme", selection: $theme) {
                        ForEach(ThemeMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Allow landscape (auto-rotate)", isOn: $autoRotate)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $sheet) { s in
                switch s {
                case .picker:
                    ImagePicker { image in
                        sheet = nil
                        if let image = image {
                            ScreenImage.save(image)
                            hasImage = true
                        }
                    }
                case .setPIN:
                    PinPromptView(title: "Set PIN",
                                  message: "Choose 6 to 12 digits. This PIN locks your private gallery and encrypts the backup. If you forget it, the backup cannot be recovered.",
                                  confirmNew: true) { pin, done in
                        vault.setPIN(pin) { err in done(err) }
                    }
                case .removePIN:
                    PinPromptView(title: "Remove PIN",
                                  message: "Enter your current PIN. You can't remove it while an encrypted backup exists.") { pin, done in
                        vault.removePIN(pin) { err in done(err) }
                    }
                }
            }
        }
        .themed()
    }
}

struct ImagePicker: UIViewControllerRepresentable {
    var onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (UIImage?) -> Void
        init(onPick: @escaping (UIImage?) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider,
                  provider.canLoadObject(ofClass: UIImage.self) else {
                onPick(nil)
                return
            }
            provider.loadObject(ofClass: UIImage.self) { obj, _ in
                DispatchQueue.main.async { self.onPick(obj as? UIImage) }
            }
        }
    }
}
