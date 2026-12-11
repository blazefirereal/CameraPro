import SwiftUI
import AVFoundation

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyOrientation()
    }

    func applyOrientation() {
        guard let c = previewLayer.connection, c.isVideoOrientationSupported else { return }
        let io = window?.windowScene?.interfaceOrientation ?? .portrait
        switch io {
        case .landscapeLeft: c.videoOrientation = .landscapeLeft
        case .landscapeRight: c.videoOrientation = .landscapeRight
        case .portraitUpsideDown: c.videoOrientation = .portraitUpsideDown
        default: c.videoOrientation = .portrait
        }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.previewLayer.session = session
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.applyOrientation()
    }
}
