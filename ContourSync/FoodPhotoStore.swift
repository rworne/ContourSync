import Foundation
import UIKit
import ImageIO

struct FoodPhotoStore {
    private static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var url = root.appendingPathComponent("FoodPhotos", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try url.setResourceValues(values)
        return url
    }
    static func url(_ filename: String) -> URL? {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent else { return nil }
        return try? directory().appendingPathComponent(filename)
    }
    static func save(_ image: UIImage) throws -> String {
        guard let data = image.jpegData(compressionQuality: 0.85) else { throw CocoaError(.fileWriteUnknown) }
        let name = UUID().uuidString + ".jpg"
        try data.write(to: directory().appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        return name
    }
    static func remove(_ filename: String?) {
        guard let filename, let url = url(filename) else { return }
        try? FileManager.default.removeItem(at: url)
    }
    /// Downsamples and re-encodes pixels; photo library/camera EXIF location is not retained.
    static func preview(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1800] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}
