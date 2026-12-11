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
}

enum Thumbnailer {
    private static let cache = NSCache<NSString, UIImage>()

    static func make(for item: GalleryItem, completion: @escaping (UIImage?) -> Void) {
        let key = item.id as NSString
        if let hit = cache.object(forKey: key) {
            completion(hit)
            return
        }
        DispatchQueue.global(qos: .utility).async {
            var result: UIImage?
            if item.isVideo {
                let gen = AVAssetImageGenerator(asset: AVAsset(url: item.url))
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 400, height: 400)
                if let cg = try? gen.copyCGImage(at: .zero, actualTime: nil) {
                    result = UIImage(cgImage: cg)
                }
            } else {
                result = ImageLoader.loadNow(item.url, maxDimension: 400)
            }
            if let r = result { cache.setObject(r, forKey: key) }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

/// Loads a photo scaled down to screen size, so swiping through 12 MP pictures stays light on memory.
enum ImageLoader {
    /// Synchronous version (call it from a background queue).
    static func loadNow(_ url: URL, maxDimension: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func load(_ url: URL, maxDimension: CGFloat, completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = loadNow(url, maxDimension: maxDimension)
            DispatchQueue.main.async { completion(result) }
        }
    }
}
