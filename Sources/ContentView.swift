import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vSize

    @AppStorage(Key.useFront) private var useFront = false
    @AppStorage(Key.outputVideo) private var outputVideo = false
    @AppStorage(Key.flashOn) private var flashOn = false
    @AppStorage(Key.zoom) private var zoom = 1.0
    @AppStorage(Key.previewMode) private var previewMode: PreviewMode = .small
    @AppStorage(Key.screenMode) private var screenMode: ScreenMode = .normal
    @AppStorage(Key.hideStatusBar) private var hideStatusBar = false
    @AppStorage(Key.trigger) private var trigger: TriggerMode = .button
    @AppStorage(Key.videoQuality) private var videoQuality: VideoQuality = .hd1080
    @AppStorage(Key.photoStyle) private var photoStyle: PhotoStyle = .standard
    @AppStorage(Key.showRecTimer) private var showRecTimer = false
    @AppStorage(Key.autoRotate) private var autoRotate = false

    @State private var showSettings = false
    @State private var showGallery = false
    @State private var stealth = false
    @State private var stealthImage: UIImage?
    @State private var savedBrightness: CGFloat = 0.5
    @State private var lastStealthExit = Date.distantPast

    private var landscape: Bool { vSize == .compact }
    private var tapCount: Int { trigger == .singleTap ? 1 : 2 }

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(count: tapCount) { screenTapped() }

            cameraArea

            controlsLayer

            if camera.cameraDenied {
                Text("Camera access is off.\nTurn it on in iPhone Settings > Camera Pro.")
                    .multilineTextAlignment(.center)
                    .foregroundColor(.white)
                    .padding()
            }

            if let t = camera.toast, !stealth {
                VStack {
                    Text(t)
                        .font(.footnote.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.75)))
                        .padding(.top, landscape ? 12 : 60)
                    Spacer()
                }
            }

            if showRecTimer && camera.isRecording && !stealth, let start = camera.recordingStartedAt {
                VStack {
                    RecordingTimerView(start: start).padding(.top, 14)
                    Spacer()
                }
            }

            VolumeHost()
                .frame(width: 4, height: 4)
                .opacity(0.01)
                .allowsHitTesting(false)

            if stealth { stealthView }
        }
        .statusBar(hidden: hideStatusBar || stealth)
        .themed()
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if let b = UserDefaults.standard.object(forKey: "pendingBrightness") as? Double {
                UIScreen.main.brightness = CGFloat(b)
                UserDefaults.standard.removeObject(forKey: "pendingBrightness")
            }
            camera.configure()
            updateVolumeObserver()
            updateVolumeGate()
        }
        .onChange(of: useFront) { _ in
            zoom = 1.0
            camera.configure()
        }
        .onChange(of: outputVideo) { _ in camera.configure() }
        .onChange(of: videoQuality) { _ in camera.configure() }
        .onChange(of: photoStyle) { _ in camera.configure() }
        .onChange(of: zoom) { z in camera.setZoom(z) }
        .onChange(of: trigger) { _ in updateVolumeObserver() }
        .onChange(of: showSettings) { _ in updateVolumeGate() }
        .onChange(of: showGallery) { _ in updateVolumeGate() }
        .onChange(of: autoRotate) { on in
            if !on {
                UIDevice.current.setValue(UIInterfaceOrientation.portrait.rawValue, forKey: "orientation")
            }
            UIViewController.attemptRotationToDeviceOrientation()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                camera.start()
            } else if phase == .background {
                if stealth { exitStealth() }
                camera.stop()
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView(camera: camera) }
        .sheet(isPresented: $showGallery) { GalleryView() }
    }

    // MARK: - Camera area

    @ViewBuilder
    private var cameraArea: some View {
        switch previewMode {
        case .full:
            CameraPreview(session: camera.session)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(count: tapCount) { screenTapped() }
        case .small:
            VStack {
                CameraPreview(session: camera.session)
                    .frame(width: landscape ? 200 : 150, height: landscape ? 150 : 200)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.4), lineWidth: 1))
                    .padding(.top, landscape ? 50 : 70)
                    .allowsHitTesting(false)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        case .off:
            Color.clear
        }
    }

    // MARK: - Controls

    @ViewBuilder
    private var controlsLayer: some View {
        if landscape {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 22) {
                    gearButton
                    flashButton
                    stealthButton
                    Spacer()
                }
                .font(.title2)
                .foregroundColor(.white)
                .padding(.leading, 14)
                .padding(.top, 10)

                Spacer()

                VStack(spacing: 10) {
                    modePicker(width: 150)
                    galleryButton
                    shutterButton
                    flipButton
                    zoomRow(width: 150)
                }
                .foregroundColor(.white)
                .frame(maxHeight: .infinity)
                .padding(.trailing, 14)
            }
        } else {
            VStack {
                HStack(spacing: 22) {
                    gearButton
                    Spacer()
                    flashButton
                    stealthButton
                }
                .font(.title2)
                .foregroundColor(.white)
                .padding(.horizontal, 20)
                .padding(.top, 10)

                Spacer()

                VStack(spacing: 14) {
                    zoomRow(width: nil).padding(.horizontal, 30)
                    modePicker(width: 200)
                    HStack {
                        galleryButton
                        Spacer()
                        shutterButton
                        Spacer()
                        flipButton
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 24)
                }
                .padding(.bottom, 16)
            }
        }
    }

    private var gearButton: some View {
        Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
    }

    @ViewBuilder
    private var flashButton: some View {
        if !useFront {
            Button { flashOn.toggle() } label: {
                Image(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill")
                    .foregroundColor(flashOn ? .yellow : .white)
            }
        }
    }

    @ViewBuilder
    private var stealthButton: some View {
        if screenMode != .normal {
            Button { enterStealth() } label: { Image(systemName: "eye.slash.fill") }
        }
    }

    private var galleryButton: some View {
        Button { showGallery = true } label: {
            Image(systemName: "photo.on.rectangle")
                .font(.title)
                .frame(width: 60)
        }
    }

    private var flipButton: some View {
        Button { useFront.toggle() } label: {
            Image(systemName: "arrow.triangle.2.circlepath.camera")
                .font(.title)
                .frame(width: 60)
        }
        .disabled(camera.isRecording)
    }

    private var shutterButton: some View {
        Button { camera.shutter() } label: { shutterLabel }
    }

    private func modePicker(width: CGFloat) -> some View {
        Picker("Mode", selection: $outputVideo) {
            Text("Photo").tag(false)
            Text("Video").tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: width)
        .environment(\.colorScheme, .dark)
        .disabled(camera.isRecording)
    }

    @ViewBuilder
    private func zoomRow(width: CGFloat?) -> some View {
        if camera.maxZoom > 1.01 {
            HStack {
                Text("1x").font(.caption)
                Slider(value: $zoom, in: 1...Double(camera.maxZoom))
                Text(String(format: "%.1fx", zoom)).font(.caption)
            }
            .foregroundColor(.white)
            .frame(width: width)
        }
    }

    private var shutterLabel: some View {
        ZStack {
            Circle().stroke(Color.white, lineWidth: 4).frame(width: 78, height: 78)
            if outputVideo {
                RoundedRectangle(cornerRadius: camera.isRecording ? 8 : 32)
                    .fill(Color.red)
                    .frame(width: camera.isRecording ? 34 : 64, height: camera.isRecording ? 34 : 64)
            } else {
                Circle().fill(Color.white).frame(width: 64, height: 64)
            }
        }
    }

    private var stealthView: some View {
        ZStack {
            Color.black
            if let img = stealthImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onTapGesture(count: tapCount) {
            if trigger != .volume { camera.shutter() }
        }
        .onLongPressGesture(minimumDuration: 1.5) { exitStealth() }
    }

    // MARK: - Actions

    private func screenTapped() {
        // Ignore the tap that can happen right after holding the screen to leave hidden mode.
        guard Date().timeIntervalSince(lastStealthExit) > 0.6 else { return }
        if trigger == .singleTap || trigger == .doubleTap { camera.shutter() }
    }

    private func enterStealth() {
        savedBrightness = UIScreen.main.brightness
        UserDefaults.standard.set(Double(savedBrightness), forKey: "pendingBrightness")
        if screenMode == .black {
            UIScreen.main.brightness = 0
            stealthImage = nil
        } else {
            stealthImage = ScreenImage.load()
        }
        stealth = true
    }

    private func exitStealth() {
        UIScreen.main.brightness = savedBrightness
        UserDefaults.standard.removeObject(forKey: "pendingBrightness")
        lastStealthExit = Date()
        stealth = false
    }

    private func updateVolumeObserver() {
        let cam = camera
        if trigger == .volume {
            VolumeButtonObserver.shared.onPress = { cam.shutter() }
            VolumeButtonObserver.shared.start()
        } else {
            VolumeButtonObserver.shared.stop()
        }
    }

    /// The volume button never takes a photo while Settings or the gallery are open.
    private func updateVolumeGate() {
        VolumeButtonObserver.shared.enabled = !(showSettings || showGallery)
    }
}

struct RecordingTimerView: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: Date(), by: 1)) { context in
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 9, height: 9)
                Text(label(at: context.date))
                    .font(.footnote.monospacedDigit().bold())
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(Color.black.opacity(0.6)))
        }
    }

    private func label(at date: Date) -> String {
        let s = max(0, Int(date.timeIntervalSince(start)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}
