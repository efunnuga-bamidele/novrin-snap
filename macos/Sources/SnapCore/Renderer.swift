import AppKit

/// Draws a picture with its marks. The same code serves the screen and the saved file, so both look alike.
/// The context's origin is the picture's top left, y going down, one unit a pixel of the picture.
public enum Renderer {
    public static func draw(_ image: CGImage, marks: [Mark], in c: CGContext) {
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        upright(image, in: whole, c)
        // Blur shows a trace of what is under it, so it goes under all else and is made from the picture with the covers on it
        let blurs = marks.filter { $0.kind == .blur }, covers = marks.filter { $0.kind == .cover }
        let safe = blurs.isEmpty || covers.isEmpty ? image : flatten(image, marks: covers, crop: nil) ?? image
        for m in blurs { draw(m, over: safe, whole, c) }
        for m in marks where m.kind != .blur { draw(m, over: image, whole, c) }
    }

    /// The finished picture: the marks are part of it, and what was cropped away or covered is gone.
    public static func flatten(_ image: CGImage, marks: [Mark], crop: CGRect?) -> CGImage? {
        let whole = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let part = (crop ?? whole).integral.intersection(whole)
        guard part.width >= 1, part.height >= 1,
              let c = context(Int(part.width), Int(part.height), image.colorSpace) else { return nil }
        c.translateBy(x: 0, y: part.height)
        c.scaleBy(x: 1, y: -1)
        c.translateBy(x: -part.minX, y: -part.minY)
        draw(image, marks: marks, in: c)
        return c.makeImage()
    }

    private static func context(_ w: Int, _ h: Int, _ space: CGColorSpace?) -> CGContext? {
        let space = space.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)
        guard let space else { return nil }
        return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// Images are drawn with y going up; this turns them for a context with y going down.
    private static func upright(_ image: CGImage, in r: CGRect, _ c: CGContext) {
        c.saveGState()
        c.translateBy(x: r.minX, y: r.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(image, in: CGRect(origin: .zero, size: r.size))
        c.restoreGState()
    }

    private static func draw(_ m: Mark, over image: CGImage, _ whole: CGRect, _ c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        switch m.kind {
        case .arrow: arrow(m, c)
        case .box:
            c.setStrokeColor(m.ink.color)
            c.setLineWidth(m.weight)
            c.setLineJoin(.round)
            c.stroke(m.rect)
        case .highlight:
            c.setBlendMode(.multiply)
            c.setFillColor(m.ink.color.copy(alpha: 0.45) ?? m.ink.color)
            c.fill(m.rect)
        case .cover:
            c.setFillColor(m.ink.color)
            c.fill(m.rect.integral)
        case .blur:
            let r = m.rect.integral.intersection(whole)
            guard r.width >= 1, r.height >= 1, let soft = blurred(image, r) else { return }
            c.setBlendMode(.copy)
            c.interpolationQuality = .high
            c.clip(to: r)
            upright(soft, in: r, c)
        case .text:
            // Shadows do not follow the context's scale by themselves
            c.setShadow(offset: .zero, blur: m.weight * hypot(c.ctm.a, c.ctm.b), color: (m.ink == .black ? Ink.white : .black).color.copy(alpha: 0.7))
            c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            for (line, y) in lines(of: m) {
                c.textPosition = CGPoint(x: m.start.x, y: m.start.y + y)
                CTLineDraw(line, c)
            }
        }
    }

    private static func arrow(_ m: Mark, _ c: CGContext) {
        let length = hypot(m.end.x - m.start.x, m.end.y - m.start.y)
        guard length > 0 else { return }
        let head = min(m.weight * 4.5, length), w = m.weight
        c.translateBy(x: m.start.x, y: m.start.y)
        c.rotate(by: atan2(m.end.y - m.start.y, m.end.x - m.start.x))
        // Thin at its beginning and one shape with its head, so nothing overlaps
        c.addLines(between: [CGPoint(x: 0, y: -w * 0.25), CGPoint(x: length - head * 0.8, y: -w / 2), CGPoint(x: length - head, y: -head * 0.55), CGPoint(x: length, y: 0),
                             CGPoint(x: length - head, y: head * 0.55), CGPoint(x: length - head * 0.8, y: w / 2), CGPoint(x: 0, y: w * 0.25)])
        c.closePath()
        c.setFillColor(m.ink.color)
        c.fillPath()
    }

    /// Only a handful of averaged spots of the part are kept and drawn large again. The size of a spot depends on
    /// the part, so that small print is always lost. Large letters may still be guessed; `cover` hides anything.
    private static func blurred(_ image: CGImage, _ r: CGRect) -> CGImage? {
        guard let part = image.cropping(to: r) else { return nil }
        let spot = min(max(min(r.width, r.height) / 3, 24), 64)
        guard let c = context(max(1, Int((r.width / spot).rounded())), max(1, Int((r.height / spot).rounded())), image.colorSpace) else { return nil }
        c.interpolationQuality = .high
        c.setBlendMode(.copy)
        c.draw(part, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return c.makeImage()
    }

    private static func lines(of m: Mark) -> [(CTLine, Double)] {
        let font = NSFont.systemFont(ofSize: m.weight * 6, weight: .bold)
        let height = (font.ascender - font.descender + font.leading) * 1.05
        let text = m.text.isEmpty ? " " : m.text
        return text.components(separatedBy: "\n").enumerated().map { i, s in
            (CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor(cgColor: m.ink.color) ?? .red])), Double(font.ascender) + Double(i) * Double(height))
        }
    }

    static func size(of m: Mark) -> CGSize {
        let font = NSFont.systemFont(ofSize: m.weight * 6, weight: .bold)
        let all = lines(of: m)
        let width = all.map { CTLineGetTypographicBounds($0.0, nil, nil, nil) }.max() ?? 0
        return CGSize(width: max(width, m.weight * 3), height: Double(all.count) * Double(font.ascender - font.descender + font.leading) * 1.05)
    }
}
