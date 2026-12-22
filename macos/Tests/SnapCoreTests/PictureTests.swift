import AppKit
import Testing
@testable import SnapCore

/// A picture painted by `paint`, whose context has its origin at the top left.
func picture(_ w: Int, _ h: Int, _ paint: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    c.translateBy(x: 0, y: CGFloat(h))
    c.scaleBy(x: 1, y: -1)
    paint(c)
    return c.makeImage()!
}

struct Pixels {
    let data: [UInt8], width, height: Int
    init(_ i: CGImage) {
        (width, height) = (i.width, i.height)
        var d = [UInt8](repeating: 0, count: i.width * i.height * 4)
        d.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        }
        data = d
    }
    subscript(x: Int, y: Int) -> [Int] { let i = (y * width + x) * 4; return data[i..<i + 3].map(Int.init) }
    func isNear(_ x: Int, _ y: Int, _ rgb: [Int], _ slack: Int = 6) -> Bool { zip(self[x, y], rgb).allSatisfy { abs($0 - $1) <= slack } }
}

let white = [255, 255, 255], red = [230, 33, 51]
/// Blue in the top left quarter, so that anything upside down shows.
let plain = picture(200, 100) { $0.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 100, height: 50)) }

@Suite struct RendererTests {
    @Test func theRightWayUpAndCropped() throws {
        let whole = Pixels(try #require(Renderer.flatten(plain, marks: [], crop: nil)))
        #expect(whole.width == 200 && whole.isNear(10, 10, [0, 0, 255]) && whole.isNear(10, 90, white) && whole.isNear(150, 10, white))
        let part = Pixels(try #require(Renderer.flatten(plain, marks: [], crop: CGRect(x: 90, y: 40, width: 30, height: 20))))
        #expect(part.width == 30 && part.height == 20 && part.isNear(2, 2, [0, 0, 255]) && part.isNear(20, 2, white) && part.isNear(2, 15, white))
        #expect(Renderer.flatten(plain, marks: [], crop: CGRect(x: 500, y: 0, width: 10, height: 10)) == nil)
    }

    @Test func marksLandWhereTheyWereDrawn() throws {
        let marks = [Mark(kind: .cover, start: CGPoint(x: 20, y: 60), end: CGPoint(x: 40, y: 80), ink: .red), Mark(kind: .box, start: CGPoint(x: 120, y: 10), end: CGPoint(x: 180, y: 40), ink: .red, weight: 6),
                     Mark(kind: .arrow, start: CGPoint(x: 110, y: 75), end: CGPoint(x: 190, y: 75), ink: .red, weight: 6), Mark(kind: .highlight, start: CGPoint(x: 60, y: 60), end: CGPoint(x: 90, y: 90), ink: .yellow)]
        let p = Pixels(try #require(Renderer.flatten(plain, marks: marks, crop: nil)))
        #expect(p.isNear(30, 70, red) && p.isNear(45, 70, white) && p.isNear(120, 25, red) && p.isNear(150, 25, white))
        #expect(p.isNear(150, 75, red) && p.isNear(180, 75, red) && p.isNear(195, 75, white) && p.isNear(168, 67, red) && p.isNear(112, 67, white))
        #expect(p[75, 75][2] < 200 && p[75, 75][0] > 240)
        #expect(p.isNear(10, 10, [0, 0, 255]))
    }

    /// Two different texts of equal darkness must be all but the same once blurred, and nothing outside may change.
    @Test func blurLosesSmallPrint() throws {
        func note(_ s: String) -> CGImage {
            picture(400, 100) { c in
                c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                c.textPosition = CGPoint(x: 20, y: 60)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 24, weight: .regular)])), c)
            }
        }
        let blur = Mark(kind: .blur, start: CGPoint(x: 10, y: 30), end: CGPoint(x: 390, y: 80))
        let a = Pixels(try #require(Renderer.flatten(note("secret 48213"), marks: [blur], crop: nil))), b = Pixels(try #require(Renderer.flatten(note("secret 48213"), marks: [], crop: nil)))
        var steepest = 0
        for y in 32..<78 { for x in 12..<387 { steepest = max(steepest, abs(a[x, y][0] - a[x + 1, y][0])) } }
        #expect(steepest < 20)                                              // no edge of a letter is left
        #expect(a[15, 15] == b[15, 15] && a.isNear(395, 60, white))
        #expect((12..<388).contains { a[$0, 52][0] < 250 })                 // and it is not simply white
    }

    /// In either order, blur must not bring back anything of what is covered.
    @Test func blurDoesNotOpenACover() throws {
        let cover = Mark(kind: .cover, start: CGPoint(x: 20, y: 10), end: CGPoint(x: 80, y: 40), ink: .red), blur = Mark(kind: .blur, start: CGPoint(x: 5, y: 5), end: CGPoint(x: 150, y: 60))
        for marks in [[cover, blur], [blur, cover]] {
            let p = Pixels(try #require(Renderer.flatten(plain, marks: marks, crop: nil)))
            #expect(p.isNear(22, 12, red) && p.isNear(50, 25, red) && p.isNear(78, 38, red))
        }
    }

    /// Whatever lies under a cover, the finished picture is the same, also where a blur reaches past the cover.
    @Test func nothingUnderACoverLeavesATrace() throws {
        let marks = [Mark(kind: .cover, start: CGPoint(x: 60, y: 30), end: CGPoint(x: 140, y: 70)), Mark(kind: .blur, start: CGPoint(x: 20, y: 5), end: CGPoint(x: 190, y: 95))]
        let all = try [0.0, 1.0].map { gray in
            Pixels(try #require(Renderer.flatten(picture(200, 100) { $0.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1)); $0.fill(CGRect(x: 60, y: 30, width: 80, height: 40)) }, marks: marks, crop: nil)))
        }
        #expect(all[0].data == all[1].data)
    }

    @Test func textIsReadableAndHasASize() async throws {
        let m = Mark(kind: .text, start: CGPoint(x: 20, y: 20), end: .zero, ink: .black, weight: 7, text: "Look here\nsecond line")
        #expect(m.bounds.width > 100 && m.bounds.height > 80 && m.bounds.height < 130)
        let image = try #require(Renderer.flatten(picture(500, 160) { _ in }, marks: [m], crop: nil))
        let read = try await TextReader.read(image)
        #expect(read.split(whereSeparator: \.isWhitespace) == ["Look", "here", "second", "line"])     // Live Text may join lines to a paragraph
    }

    @Test func nothingToRead() async throws { #expect(try await TextReader.read(picture(100, 100) { _ in }).isEmpty) }
}

@MainActor @Suite struct EditorTests {
    let m = EditorModel(image: plain, scale: 2)
    func stroke(_ a: CGPoint, _ b: CGPoint) { m.press(a, slack: 4); m.drag(CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)); m.release(b) }

    @Test func drawMoveDeleteAndUndo() {
        stroke(CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 60))
        #expect(m.marks.count == 1 && m.marks[0].weight == 8 && m.draft == nil && m.canUndo && !m.canRedo)
        m.press(CGPoint(x: 5, y: 5), slack: 4); m.release(CGPoint(x: 6, y: 6))
        #expect(m.marks.count == 1)                                 // a click draws nothing and is no step
        m.tool = .select
        stroke(CGPoint(x: 35, y: 35), CGPoint(x: 45, y: 40))
        #expect(m.selected == m.marks[0].id && m.marks[0].start == CGPoint(x: 20, y: 15) && m.marks[0].end == CGPoint(x: 70, y: 65))
        m.ink = .blue
        #expect(m.marks[0].ink == .blue)
        m.deleteSelected()
        #expect(m.marks.isEmpty && m.selected == nil)
        m.undo(); m.undo()
        #expect(m.marks[0].ink == .red && m.marks[0].start == CGPoint(x: 20, y: 15))
        m.undo()
        #expect(m.marks[0].start == CGPoint(x: 10, y: 10))
        m.undo(); m.undo()
        #expect(m.marks.isEmpty && !m.canUndo)
        for _ in 0..<5 { m.redo() }
        #expect(m.marks.isEmpty && !m.canRedo)
        m.undo(); m.tool = .mark(.box); stroke(.zero, CGPoint(x: 30, y: 30))
        #expect(!m.canRedo && m.marks.count == 2)
    }

    @Test func typingIsOneStep() {
        m.tool = .mark(.text)
        m.press(CGPoint(x: 30, y: 30), slack: 4); m.release(CGPoint(x: 30, y: 30))
        #expect(m.tool == .select && m.selectedMark?.text == "Text")
        for t in ["H", "Hi", "Hi!"] { m.type(t) }
        #expect(m.selectedMark?.text == "Hi!")
        m.undo()
        #expect(m.selectedMark?.text == "Text")
        m.redo()
        #expect(m.marks.first?.text == "Hi!")
    }

    @Test func cropping() {
        m.tool = .crop
        stroke(CGPoint(x: -20, y: 10), CGPoint(x: 80, y: 500))
        #expect(m.crop == CGRect(x: 0, y: 10, width: 80, height: 90) && m.tool == .select && m.visible == m.crop)
        #expect(m.flattened()?.width == 80)
        m.tool = .crop
        #expect(m.visible == CGRect(x: 0, y: 0, width: 200, height: 100))
        m.press(CGPoint(x: 300, y: 300), slack: 4); m.release(CGPoint(x: 400, y: 400))
        #expect(m.crop?.width == 80)                                // outside the picture: unchanged
        m.removeCrop()
        #expect(m.crop == nil)
        m.undo()
        #expect(m.crop?.width == 80)
    }

    @Test func knowsWhenThereIsSomethingToLose() {
        #expect(!m.isKept)
        m.markSaved()
        #expect(m.isKept)
        stroke(.zero, CGPoint(x: 50, y: 50))
        #expect(!m.isKept)
        m.undo()
        #expect(m.isKept)
    }

    @Test func aCopyCountsWhileItIsOnTheClipboard() {
        var count = 7
        m.clipboard = { count }
        m.markCopied()
        #expect(m.isKept)
        count = 8
        #expect(!m.isKept)
    }

    @Test func arrowsAreHitOnTheirLine() {
        let a = Mark(kind: .arrow, start: .zero, end: CGPoint(x: 100, y: 100), weight: 4)
        #expect(a.isHit(CGPoint(x: 50, y: 52), slack: 2) && !a.isHit(CGPoint(x: 90, y: 10), slack: 2) && !a.isHit(CGPoint(x: 120, y: 120), slack: 2))
    }

    /// Changing the tool in the middle of a drag must not leave half a mark behind.
    @Test func changingToolsMidway() {
        m.press(.zero, slack: 4); m.drag(CGPoint(x: 50, y: 50))
        m.tool = .select
        m.release(CGPoint(x: 90, y: 90))
        #expect(m.marks.isEmpty && !m.canUndo)
    }
}
