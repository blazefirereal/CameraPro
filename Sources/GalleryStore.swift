import Foundation
import UIKit
import Photos
import AVFoundation
import ImageIO

struct GalleryItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    var id: String { url.lastPathComponent }
    var isVideo: Bool { url.pathExtension.lowercased() == "mov" }
}

final class GalleryStore: ObservableObject {
    static let shared = GalleryStore()

    @Published private(set) var items: [GalleryItem] = []
    let dir: URL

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
            let url = newName(prefix: "IMG", ext: "jpg")
            try data.write(to: url)
            reload()
            VaultManager.shared.autoBackup(fileAt: url)
            return true
        } catch {
            return false
        }
    }

    @discardableResult
    func saveVideo(from tempURL: URL) -> Bool {
        do {
            let url = newName(prefix: "VID", ext: "mov")
            try FileManager.default.moveItem(at: tempURL, to: url)
            reload()
            VaultManager.shared.autoBackup(fileAt: url)
            return true
        } catch {
            return false
        }
    }

    func delete(_ item: GalleryItem) {
        delete([item])
    }

    func delete(_ list: [GalleryItem]) {
        for item in list { try? FileManager.default.removeItem(at: item.url) }
        reload()
    }

    func exportToPhotos(_ list: [GalleryItem], completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.shared().performChanges({
            for item in list {
                if item.isVideo {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: item.url)
                } else {
                    _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: item.url)
                }
            }
        }) { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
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

/// Loads a photo scaled down to screen size, so swiping through 12 MP pictures stays light on memory.
enum ImageLoader {
    static func load(_ url: URL, maxDimension: CGFloat, completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var result: UIImage?
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxDimension,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) {
                    result = UIImage(cgImage: cg)
                }
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
