import SwiftUI
import AVFoundation

struct ContentView: View {
    @StateObject private var camera = CameraManager()
    @Environment(\.scenePhase) private var scenePhase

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

    @State private var showSettings = false
    @State private var showGallery = false
    @State private var stealth = false
    @State private var stealthImage: UIImage?
    @State private var savedBrightness: CGFloat = 0.5

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { doubleTapped() }

            cameraArea

            VStack {
                topBar
                Spacer()
                bottomControls
            }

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
                        .padding(.top, 60)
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
            camera.configure()
            updateVolumeObserver()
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
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                camera.start()
            } else {
                if stealth { exitStealth() }
                camera.stop()
            }
        }
        .sheet(isPresented: $showSettings) { SettingsView(camera: camera) }
        .sheet(isPresented: $showGallery) { GalleryView() }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var cameraArea: some View {
        switch previewMode {
        case .full:
            CameraPreview(session: camera.session)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { doubleTapped() }
        case .small:
            VStack {
                CameraPreview(session: camera.session)
                    .frame(width: 150, height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.4), lineWidth: 1))
                    .padding(.top, 70)
                Spacer()
            }
            .frame(maxWidth: .infinity)
        case .off:
            Color.clear
        }
    }

    private var topBar: some View {
        HStack(spacing: 22) {
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
            }
            Spacer()
            if !useFront {
                Button { flashOn.toggle() } label: {
                    Image(systemName: flashOn ? "bolt.fill" : "bolt.slash.fill")
                        .foregroundColor(flashOn ? .yellow : .white)
                }
            }
            if screenMode != .normal {
                Button { enterStealth() } label: {
                    Image(systemName: "eye.slash.fill")
                }
            }
        }
        .font(.title2)
        .foregroundColor(.white)
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    private var bottomControls: some View {
        VStack(spacing: 14) {
            if camera.maxZoom > 1.01 {
                HStack {
                    Text("1x").font(.caption)
                    Slider(value: $zoom, in: 1...Double(camera.maxZoom))
                    Text(String(format: "%.1fx", zoom)).font(.caption)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 30)
            }

            Picker("Mode", selection: $outputVideo) {
                Text("Photo").tag(false)
                Text("Video").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 200)
            .environment(\.colorScheme, .dark)
            .disabled(camera.isRecording)

            HStack {
                Button { showGallery = true } label: {
                    Image(systemName: "photo.on.rectangle")
                        .font(.title)
                        .frame(width: 60)
                }
                Spacer()
                Button { camera.shutter() } label: { shutterLabel }
                Spacer()
                Button { useFront.toggle() } label: {
                    Image(systemName: "arrow.triangle.2.circlepath.camera")
                        .font(.title)
                        .frame(width: 60)
                }
                .disabled(camera.isRecording)
            }
            .foregroundColor(.white)
            .padding(.horizontal, 24)
        }
        .padding(.bottom, 16)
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
        .onTapGesture(count: 2) {
            if trigger != .volume { camera.shutter() }
        }
        .onLongPressGesture(minimumDuration: 1.5) { exitStealth() }
    }

    // MARK: - Actions

    private func doubleTapped() {
        if trigger == .doubleTap { camera.shutter() }
    }

    private func enterStealth() {
        savedBrightness = UIScreen.main.brightness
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
}
