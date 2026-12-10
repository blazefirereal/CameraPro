import AVFoundation
import UIKit
import Photos
import CoreImage

final class CameraManager: NSObject, ObservableObject {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "camerapro.session")
    private let frameQueue = DispatchQueue(label: "camerapro.frames")
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let frameOutput = AVCaptureVideoDataOutput()
    private let ciContext = CIContext()
    private var currentDevice: AVCaptureDevice?
    private var frameRequested = false // only touched on frameQueue

    @Published var isRecording = false
    @Published var maxZoom: CGFloat = 1
    @Published var cameraDenied = false
    @Published var toast: String?

    // MARK: - Public API

    /// Builds (or rebuilds) the camera using the saved settings.
    func configure() {
        let d = UserDefaults.standard
        let front = d.bool(forKey: Key.useFront)
        let video = d.bool(forKey: Key.outputVideo)
        let quality = VideoQuality(rawValue: d.string(forKey: Key.videoQuality) ?? "") ?? .hd1080
        let style = PhotoStyle(rawValue: d.string(forKey: Key.photoStyle) ?? "") ?? .standard

        checkPermissions(needAudio: video) { [weak self] granted in
            guard let self = self, granted else { return }
            self.sessionQueue.async {
                self.buildSession(front: front, video: video, quality: quality, style: style)
            }
        }
    }

    func start() {
        sessionQueue.async {
            if !self.session.isRunning && !self.session.inputs.isEmpty {
                self.session.startRunning()
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.movieOutput.isRecording { self.movieOutput.stopRecording() }
            if let dev = self.currentDevice { self.setTorch(dev, on: false) }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    func setZoom(_ z: Double) {
        sessionQueue.async { self.applyZoom(CGFloat(z)) }
    }

    /// The one function every trigger (button, double tap, volume) calls.
    func shutter() {
        let d = UserDefaults.standard
        if d.bool(forKey: Key.vibrate) {
            let g = UIImpactFeedbackGenerator(style: .heavy)
            g.prepare()
            g.impactOccurred()
        }
        if d.bool(forKey: Key.outputVideo) {
            toggleRecording()
        } else {
            takePhoto()
        }
    }

    // MARK: - Permissions

    private func checkPermissions(needAudio: Bool, completion: @escaping (Bool) -> Void) {
        func finish(_ granted: Bool) {
            DispatchQueue.main.async {
                self.cameraDenied = !granted
                completion(granted)
            }
        }
        func audioStep(_ granted: Bool) {
            guard granted else { finish(false); return }
            if needAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { _ in finish(true) }
            } else {
                finish(true)
            }
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            audioStep(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in audioStep(ok) }
        default:
            audioStep(false)
        }
    }

    // MARK: - Session setup (sessionQueue)

    private func pickDevice(front: Bool, style: PhotoStyle) -> AVCaptureDevice? {
        if front {
            return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        }
        if style == .portrait,
           let tele = AVCaptureDevice.default(.builtInTelephotoCamera, for: .video, position: .back) {
            return tele
        }
        return AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    }

    private func prepareAudioSession(video: Bool) {
        let a = AVAudioSession.sharedInstance()
        do {
            if video {
                try a.setCategory(.playAndRecord, mode: .videoRecording,
                                  options: [.mixWithOthers, .defaultToSpeaker])
                try? a.setAllowHapticsAndSystemSoundsDuringRecording(true)
            } else {
                try a.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            }
            try a.setActive(true)
        } catch {
            // Not fatal: the camera still works.
        }
    }

    private func buildSession(front: Bool, video: Bool, quality: VideoQuality, style: PhotoStyle) {
        if movieOutput.isRecording { return }

        session.automaticallyConfiguresApplicationAudioSession = false
        prepareAudioSession(video: video)

        session.beginConfiguration()
        for i in session.inputs { session.removeInput(i) }
        for o in session.outputs { session.removeOutput(o) }

        guard let dev = pickDevice(front: front, style: style),
              let input = try? AVCaptureDeviceInput(device: dev),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        currentDevice = dev

        if video,
           AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
           let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
        }

        // Quality preset
        let wanted: AVCaptureSession.Preset = video ? quality.preset : .photo
        if session.canSetSessionPreset(wanted) {
            session.sessionPreset = wanted
        } else if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        if video {
            if session.canAddOutput(movieOutput) {
                session.addOutput(movieOutput)
                if let c = movieOutput.connection(with: .video) {
                    if c.isVideoOrientationSupported { c.videoOrientation = .portrait }
                    if c.isVideoStabilizationSupported { c.preferredVideoStabilizationMode = .auto }
                }
            }
        } else {
            if session.canAddOutput(photoOutput) {
                session.addOutput(photoOutput)
                photoOutput.isHighResolutionCaptureEnabled = true
                photoOutput.maxPhotoQualityPrioritization = .quality
                if let c = photoOutput.connection(with: .video), c.isVideoOrientationSupported {
                    c.videoOrientation = .portrait
                }
            }
            // Used for completely silent photos (grabs a video frame instead).
            frameOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            frameOutput.alwaysDiscardsLateVideoFrames = true
            frameOutput.setSampleBufferDelegate(self, queue: frameQueue)
            if session.canAddOutput(frameOutput) {
                session.addOutput(frameOutput)
                if let c = frameOutput.connection(with: .video), c.isVideoOrientationSupported {
                    c.videoOrientation = .portrait
                }
            }
        }

        session.commitConfiguration()

        if !session.isRunning { session.startRunning() }

        let maxZ = min(dev.activeFormat.videoMaxZoomFactor, 10)
        DispatchQueue.main.async { self.maxZoom = maxZ }
        applyZoom(CGFloat(UserDefaults.standard.double(forKey: Key.zoom)))
    }

    private func applyZoom(_ z: CGFloat) {
        guard let dev = currentDevice else { return }
        let upper = min(dev.activeFormat.videoMaxZoomFactor, 10)
        let clamped = max(dev.minAvailableVideoZoomFactor, min(z, upper))
        do {
            try dev.lockForConfiguration()
            dev.videoZoomFactor = clamped
            dev.unlockForConfiguration()
        } catch {}
    }

    private func setTorch(_ dev: AVCaptureDevice, on: Bool) {
        guard dev.hasTorch else { return }
        do {
            try dev.lockForConfiguration()
            dev.torchMode = on ? .on : .off
            dev.unlockForConfiguration()
        } catch {}
    }

    // MARK: - Photos

    private func takePhoto() {
        let d = UserDefaults.standard
        let silent = d.bool(forKey: Key.silent)
        let flash = d.bool(forKey: Key.flashOn)
        let best = PhotoStyle(rawValue: d.string(forKey: Key.photoStyle) ?? "") == .best

        sessionQueue.async {
            guard self.session.isRunning, let dev = self.currentDevice,
                  self.session.outputs.contains(self.photoOutput) else { return }
            if silent {
                self.silentCapture(device: dev, flash: flash)
            } else {
                self.normalCapture(device: dev, flash: flash, best: best)
            }
        }
    }

    private func normalCapture(device dev: AVCaptureDevice, flash: Bool, best: Bool) {
        let settings: AVCapturePhotoSettings
        if photoOutput.availablePhotoCodecTypes.contains(.jpeg) {
            settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
        } else {
            settings = AVCapturePhotoSettings()
        }
        if flash && dev.hasFlash && photoOutput.supportedFlashModes.contains(.on) {
            settings.flashMode = .on
        } else if photoOutput.supportedFlashModes.contains(.off) {
            settings.flashMode = .off
        }
        settings.isHighResolutionPhotoEnabled = best && photoOutput.isHighResolutionCaptureEnabled
        settings.photoQualityPrioritization = best ? .quality : .balanced
        photoOutput.capturePhoto(with: settings, delegate: self)
    }

    private func silentCapture(device dev: AVCaptureDevice, flash: Bool) {
        let useTorch = flash && dev.hasTorch
        if useTorch { setTorch(dev, on: true) }
        let delay = useTorch ? 0.5 : 0.0
        sessionQueue.asyncAfter(deadline: .now() + delay) {
            self.frameQueue.async { self.frameRequested = true }
        }
        if useTorch {
            sessionQueue.asyncAfter(deadline: .now() + delay + 0.8) {
                self.setTorch(dev, on: false)
            }
        }
    }

    // MARK: - Video

    private func toggleRecording() {
        let flash = UserDefaults.standard.bool(forKey: Key.flashOn)
        sessionQueue.async {
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
                return
            }
            guard self.session.isRunning,
                  self.session.outputs.contains(self.movieOutput) else { return }
            if flash, let dev = self.currentDevice { self.setTorch(dev, on: true) }
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".mov")
            self.movieOutput.startRecording(to: url, recordingDelegate: self)
            DispatchQueue.main.async { self.isRecording = true }
        }
    }

    // MARK: - Saving

    private func showToast(_ text: String) {
        DispatchQueue.main.async {
            self.toast = text
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if self.toast == text { self.toast = nil }
            }
        }
    }

    private func saveImageData(_ data: Data) {
        if UserDefaults.standard.bool(forKey: Key.privateGallery) {
            let ok = GalleryStore.shared.savePhoto(data)
            showToast(ok ? "Saved to private gallery" : "Could not save photo")
        } else {
            PHPhotoLibrary.shared().performChanges({
                let r = PHAssetCreationRequest.forAsset()
                r.addResource(with: .photo, data: data, options: nil)
            }) { ok, _ in
                self.showToast(ok ? "Saved to Photos" : "Could not save to Photos")
            }
        }
    }
}

// MARK: - Delegates

extension CameraManager: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishProcessingPhoto photo: AVCapturePhoto,
                     error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation() else { return }
        saveImageData(data)
    }
}

extension CameraManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard frameRequested else { return }
        frameRequested = false
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cg = ciContext.createCGImage(ci, from: ci.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.95) else { return }
        saveImageData(data)
    }
}

extension CameraManager: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput,
                    didFinishRecordingTo outputFileURL: URL,
                    from connections: [AVCaptureConnection],
                    error: Error?) {
        sessionQueue.async {
            if let dev = self.currentDevice { self.setTorch(dev, on: false) }
        }
        DispatchQueue.main.async { self.isRecording = false }

        guard FileManager.default.fileExists(atPath: outputFileURL.path) else { return }

        if UserDefaults.standard.bool(forKey: Key.privateGallery) {
            let ok = GalleryStore.shared.saveVideo(from: outputFileURL)
            showToast(ok ? "Video saved to private gallery" : "Could not save video")
        } else {
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: outputFileURL)
            }) { ok, _ in
                try? FileManager.default.removeItem(at: outputFileURL)
                self.showToast(ok ? "Video saved to Photos" : "Could not save to Photos")
            }
        }
    }
}
