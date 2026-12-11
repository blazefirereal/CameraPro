import SwiftUI
import AVFoundation
import MediaPlayer

/// Detects presses of the physical volume buttons (used as a shutter trigger).
final class VolumeButtonObserver {
    static let shared = VolumeButtonObserver()

    let volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 4, height: 4))
    var onPress: (() -> Void)?
    /// Turned off while Settings or the gallery are open, so a volume press never takes a photo there.
    var enabled = true

    private var observation: NSKeyValueObservation?
    private var lastFire = Date.distantPast

    func start() {
        guard observation == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true)
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.fire() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.resetVolume() }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
    }

    private func fire() {
        guard enabled else { return }
        let now = Date()
        guard now.timeIntervalSince(lastFire) > 0.7 else { return }
        lastFire = now
        onPress?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.resetVolume() }
    }

    /// Keeps the volume in the middle so the buttons always have room to move.
    private func resetVolume() {
        lastFire = Date()
        if let slider = volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider {
            slider.value = 0.5
        }
    }
}

struct VolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { VolumeButtonObserver.shared.volumeView }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
