import CoreGraphics
import Foundation

public enum Ink: String, CaseIterable, Sendable {
    case red, orange, yellow, green, blue, black, white
    public var rgb: (Double, Double, Double) {
        switch self {
        case .red: (0.90, 0.13, 0.20)
        case .orange: (0.96, 0.50, 0.08)
        case .yellow: (1.00, 0.84, 0.10)
        case .green: (0.10, 0.62, 0.30)
        case .blue: (0.10, 0.42, 0.95)
        case .black: (0.07, 0.07, 0.09)
        case .white: (1, 1, 1)
        }
    }
    var color: CGColor { let c = rgb; return CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }
}

/// Something drawn on a picture. Places are in the picture's pixels, from the top left.
public struct Mark: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case arrow, box, text, highlight, blur, cover }
    public let id: UUID
    public var kind: Kind
    /// An arrow goes from `start` to its tip, `end`. Other marks have them as opposite corners; a text uses only `start`, its top left.
    public var start, end: CGPoint
    public var ink: Ink
    /// Line width in pixels. Text is six times as high.
    public var weight: Double
    public var text: String

    public init(id: UUID = UUID(), kind: Kind, start: CGPoint, end: CGPoint, ink: Ink = .red, weight: Double = 4, text: String = "") {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.ink = ink
        self.weight = weight
        self.text = text
    }

    var rect: CGRect { CGRect(from: start, to: end) }

    public var bounds: CGRect {
        switch kind {
        case .text: CGRect(origin: start, size: Renderer.size(of: self))
        case .arrow: rect.insetBy(dx: -weight * 3, dy: -weight * 3)
        case .box: rect.insetBy(dx: -weight / 2, dy: -weight / 2)
        case .highlight, .blur, .cover: rect
        }
    }

    /// `slack` is how far a click may miss, in pixels.
    func isHit(_ p: CGPoint, slack: Double) -> Bool {
        guard kind == .arrow else { return bounds.insetBy(dx: -slack, dy: -slack).contains(p) }
        let dx = end.x - start.x, dy = end.y - start.y, length = dx * dx + dy * dy
        let t = length == 0 ? 0 : min(max(((p.x - start.x) * dx + (p.y - start.y) * dy) / length, 0), 1)
        return hypot(p.x - start.x - t * dx, p.y - start.y - t * dy) <= weight * 1.5 + slack
    }

    mutating func move(by d: CGSize) {
        start = CGPoint(x: start.x + d.width, y: start.y + d.height)
        end = CGPoint(x: end.x + d.width, y: end.y + d.height)
    }
}

public extension CGRect {
    init(from a: CGPoint, to b: CGPoint) { self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)) }
}
