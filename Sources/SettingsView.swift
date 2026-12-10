import SwiftUI
import PhotosUI

struct SettingsView: View {
    @ObservedObject var camera: CameraManager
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

    @State private var showPicker = false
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

                Section(header: Text("Video")) {
                    Picker("Quality", selection: $videoQuality) {
                        ForEach(VideoQuality.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section(header: Text("Preview")) {
                    Picker("Preview", selection: $previewMode) {
                        ForEach(PreviewMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("Shutter"),
                        footer: Text("Silent photo mode takes the picture without the shutter sound (it grabs a frame from the camera, so the file is a little lower resolution). Video start/stop sounds follow your iPhone's silent switch, so flip it to silent.")) {
                    Toggle("Vibrate when I click", isOn: $vibrate)
                    Toggle("Silent photos (no shutter sound)", isOn: $silent)
                    Picker("Trigger", selection: $trigger) {
                        ForEach(TriggerMode.allCases) { Text($0.title).tag($0) }
                    }
                }

                Section(header: Text("Storage"),
                        footer: Text("ON: saved only inside this app (private gallery). OFF: saved to your normal Photos app.")) {
                    Toggle("Use private gallery", isOn: $privateGallery)
                }

                Section(header: Text("Screen"),
                        footer: Text("Pick Black or Picture, then tap the eye icon on the camera screen. Black sets brightness to the minimum (an LCD screen like the 7 Plus can never be fully off). Press and hold the screen for 1.5 seconds to come back. \"Hide status bar\" removes the clock and battery inside this app. No app can change the iPhone lock screen itself.")) {
                    Picker("Screen", selection: $screenMode) {
                        ForEach(ScreenMode.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if screenMode == .custom {
                        Button(hasImage ? "Change picture" : "Choose picture") { showPicker = true }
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
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showPicker) {
                ImagePicker { image in
                    showPicker = false
                    if let image = image {
                        ScreenImage.save(image)
                        hasImage = true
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
