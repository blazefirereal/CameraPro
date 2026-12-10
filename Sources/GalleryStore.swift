import Foundation
import UIKit
import Photos
import AVFoundation

struct GalleryItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: String { url.lastPathComponent }
    var isVideo: Bool { url.pathExtension.lowercased() == "mov" }
}

final class GalleryStore: ObservableObject {
    static let shared = GalleryStore()

    @Published private(set) var items: [GalleryItem] = []
    private let dir: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("PrivateGallery", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let folder = dir
        DispatchQueue.global(qos: .utility).async {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.creationDateKey],
                options: [.skipsHiddenFiles])) ?? []
            let list: [GalleryItem] = files.compactMap { u in
                let ext = u.pathExtension.lowercased()
                guard ext == "jpg" || ext == "mov" else { return nil }
                let d = (try? u.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date.distantPast
                return GalleryItem(url: u, date: d)
            }.sorted { $0.date > $1.date }
            DispatchQueue.main.async { self.items = list }
        }
    }

    private func newName(prefix: String, ext: String) -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return dir.appendingPathComponent("\(prefix)_\(f.string(from: Date())).\(ext)")
    }

    @discardableResult
    func savePhoto(_ data: Data) -> Bool {
        do {
            try data.write(to: newName(prefix: "IMG", ext: "jpg"))
            reload()
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func saveVideo(from tempURL: URL) -> Bool {
        do {
            try FileManager.default.moveItem(at: tempURL, to: newName(prefix: "VID", ext: "mov"))
            reload()
            return true
        } catch {
            return false
        }
    }

    func delete(_ item: GalleryItem) {
        try? FileManager.default.removeItem(at: item.url)
        reload()
    }

    func exportToPhotos(_ item: GalleryItem, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            if item.isVideo {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: item.url)
            } else {
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: item.url)
            }
        }) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }
}

enum Thumbnailer {
    static func make(for item: GalleryItem, completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            var result: UIImage?
            if item.isVideo {
                let gen = AVAssetImageGenerator(asset: AVAsset(url: item.url))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 400, height: 400)
                if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
                    result = UIImage(cgImage: cg)
                }
            } else if let img = UIImage(contentsOfFile: item.url.path), img.size.width > 0 {
                let target = CGSize(width: 400, height: 400 * img.size.height / img.size.width)
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                result = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                    img.draw(in: CGRect(origin: .zero, size: target))
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
