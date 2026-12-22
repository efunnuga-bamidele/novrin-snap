import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum PictureFormat: String, Codable, CaseIterable, Sendable {
    case png, jpeg
    public var title: String { self == .png ? "PNG" : "JPEG" }
    var type: UTType { self == .png ? .png : .jpeg }
    public var ending: String { self == .png ? "png" : "jpg" }
}

public struct SnapError: LocalizedError, Equatable, Sendable {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}

public enum Files {
    static let prefixes = ["Snap ", "Recording "]

    /// "Snap 2026-12-22 at 09.30.15.png", with a number added when that is taken.
    public static func free(_ prefix: String, ending: String, in folder: URL, at date: Date = .now, zone: TimeZone = .current) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "\(prefix) \(f.string(from: date))"
        return (1...).lazy.map { folder.appendingPathComponent($0 == 1 ? "\(name).\(ending)" : "\(name) (\($0)).\(ending)") }.first { !FileManager.default.fileExists(atPath: $0.path) }!
    }

    public static func data(_ image: CGImage, format: PictureFormat, scale: Double) -> Data? {
        var image = image
        if format == .jpeg, let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            // JPEG has no see-through parts; round window corners would turn black
            let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            c.setFillColor(Ink.white.color)
            c.fill(all)
            c.draw(image, in: all)
            image = c.makeImage() ?? image
        }
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, format.type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImagePropertyDPIWidth: 72 * scale, kCGImagePropertyDPIHeight: 72 * scale, kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }

    /// Fails when nothing can be written there, which is better known before a recording than after.
    public static func prepare(_ folder: URL) throws {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let probe = folder.appendingPathComponent(".novrin-snap-" + UUID().uuidString)
            try Data([1]).write(to: probe)
            try FileManager.default.removeItem(at: probe)
        } catch { throw SnapError("Nothing can be saved in “\(folder.lastPathComponent)”. Choose another folder in Settings.") }
    }

    public static func save(_ image: CGImage, format: PictureFormat, scale: Double, in folder: URL, at date: Date = .now) throws -> URL {
        guard let data = data(image, format: format, scale: scale) else { throw SnapError("The picture could not be turned into a file.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = free("Snap", ending: format.ending, in: folder, at: date)
        try data.write(to: url, options: .withoutOverwriting)
        return url
    }

    public static func open(_ url: URL) throws -> (image: CGImage, scale: Double) {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(s) > 0, let info = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { throw SnapError("“\(url.lastPathComponent)” is not a picture Snap can read.") }
        // Turned as the camera says; a photo's own pixels often lie on their side
        let side = max(info[kCGImagePropertyPixelWidth] as? Int ?? 0, info[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard side > 0, side <= 20_000 else { throw SnapError("“\(url.lastPathComponent)” is too large.") }
        guard let image = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { throw SnapError("“\(url.lastPathComponent)” could not be opened.") }
        return (image, min(max(((info[kCGImagePropertyDPIWidth] as? Double) ?? 72) / 72, 1), 3).rounded())
    }

    @MainActor public static func copy(_ image: CGImage, scale: Double, to board: NSPasteboard = .general) -> Bool {
        guard let png = data(image, format: .png, scale: scale) else { return false }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: Double(image.width) / scale, height: Double(image.height) / scale)
        if let tiff = rep.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        board.clearContents()
        return board.writeObjects([item])
    }

    /// Snap's own files in the folder, newest first.
    public static func recent(in folder: URL, limit: Int = 60) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return Array(all.filter { u in prefixes.contains { u.lastPathComponent.hasPrefix($0) } }.map { ($0, date($0)) }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
    }
}
