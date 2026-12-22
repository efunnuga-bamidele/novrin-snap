import CoreGraphics
import VisionKit

/// Reads the words in a picture, on this Mac, with the Live Text of macOS. The Vision framework reads as well, but
/// macOS prepares it for each new app, and the first reading then takes about a minute.
@MainActor public enum TextReader {
    private static let analyzer = ImageAnalyzer()

    public static func read(_ image: CGImage) async throws -> String {
        guard ImageAnalyzer.isSupported else { throw SnapError("This Mac cannot read text in pictures.") }
        return try await analyzer.analyze(image, orientation: .up, configuration: .init([.text])).transcript
    }
}
