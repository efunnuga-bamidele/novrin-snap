import CoreGraphics
import Foundation

/// A window as macOS lists them, front to back, measured from the top left of the main screen.
public struct ListedWindow: Equatable, Sendable {
    public let id: UInt32
    public let layer: Int
    public let alpha: Double
    public let frame: CGRect
    public init(id: UInt32, layer: Int, alpha: Double, frame: CGRect) {
        self.id = id
        self.layer = layer
        self.alpha = alpha
        self.frame = frame
    }

    /// The ordinary window on top at a point. Slivers and invisible helpers do not count.
    public static func at(_ p: CGPoint, in list: [ListedWindow]) -> ListedWindow? {
        list.first { $0.layer == 0 && $0.alpha > 0.05 && $0.frame.width >= 40 && $0.frame.height >= 40 && $0.frame.contains(p) }
    }

    public static func onScreen() -> [ListedWindow] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { info in
            guard let box = info[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: box), let id = info[kCGWindowNumber as String] as? UInt32 else { return nil }
            return ListedWindow(id: id, layer: info[kCGWindowLayer as String] as? Int ?? 0, alpha: info[kCGWindowAlpha as String] as? Double ?? 1, frame: frame)
        }
    }
}

public enum Selection {
    /// Less than this many points each way is a click, not an area.
    public static let least = 5.0

    /// The area between two points on a screen of this size, both in points from its top left; nil for a click.
    public static func area(from a: CGPoint, to b: CGPoint, screen: CGSize) -> CGRect? {
        let r = CGRect(from: a, to: b).intersection(CGRect(origin: .zero, size: screen))
        return r.isNull || r.width < least || r.height < least ? nil : r
    }

    /// The same area in pixels of a picture of that screen: whole ones, and inside it.
    public static func pixels(_ area: CGRect, scale: Double, image: CGSize) -> CGRect {
        CGRect(x: area.minX * scale, y: area.minY * scale, width: area.width * scale, height: area.height * scale).integral.intersection(CGRect(origin: .zero, size: image))
    }

    /// For video, whose width and height must be even: the area made smaller by a pixel where needed.
    public static func video(_ area: CGRect, scale: Double) -> (source: CGRect, width: Int, height: Int) {
        let x = (area.minX * scale).rounded(), y = (area.minY * scale).rounded()
        let w = max(2, Int((area.width * scale).rounded()) / 2 * 2), h = max(2, Int((area.height * scale).rounded()) / 2 * 2)
        return (CGRect(x: x / scale, y: y / scale, width: Double(w) / scale, height: Double(h) / scale), w, h)
    }
}
