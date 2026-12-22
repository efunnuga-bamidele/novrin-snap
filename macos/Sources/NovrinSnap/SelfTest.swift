#if DEBUG
import AVFoundation
import AppKit
import SnapCore

/// `NOVRIN_SELFTEST=folder` drives the overlay and the editor with made-up pictures and events, writes what they show, and quits.
/// No real screen is read and the clipboard is left alone. With `NOVRIN_TARGET=window number` it photographs and records
/// that window of a test program, and nothing else.
@MainActor enum SelfTest {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard let out = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"] else { return false }
        Task {
            if let id = ProcessInfo.processInfo.environment["NOVRIN_TARGET"].flatMap(CGWindowID.init) { await real(app.tool, id) } else {
                await overlay(app.tool.overlay)
                await editor(app, out)
            }
            exit(0)
        }
        return true
    }

    private static func say(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "BAD ", what); fflush(stdout) }

    private static func event(_ type: NSEvent.EventType, _ p: CGPoint, in v: NSView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: v.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: v.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    private static func drag(_ v: NSView, _ a: CGPoint, _ b: CGPoint) {
        v.mouseDown(with: event(.leftMouseDown, a, in: v))
        v.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), in: v))
        v.mouseDragged(with: event(.leftMouseDragged, b, in: v))
        v.mouseUp(with: event(.leftMouseUp, b, in: v))
    }

    static func fake(_ w: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        for i in 0..<8 { NSAttributedString(string: "Invoice \(1000 + i * 137)   Amount due \(i * 48 + 12),50", attributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black]).draw(at: CGPoint(x: 60, y: h - 90 - i * 70)) }
        return c.makeImage()!
    }

    private static func overlay(_ o: Overlay) async {
        guard let screen = NSScreen.screens.first else { return }
        let id = screen.display, size = screen.frame.size
        let shot = Shot(image: fake(Int(size.width), Int(size.height)), scale: 1), bounds = CGDisplayBounds(id).origin
        let list = [ListedWindow(id: 77, layer: 0, alpha: 1, frame: CGRect(x: bounds.x + 100, y: bounds.y + 120, width: 500, height: 300))]
        func pick(_ act: (OverlayView) -> Void) async -> Pick? {
            await withCheckedContinuation { wait in
                o.show([id: shot], windows: list, hint: "Test", done: { wait.resume(returning: $0) })
                act(o.views[0])
            }
        }
        say("area", await pick { drag($0, CGPoint(x: 300, y: 250), CGPoint(x: 200, y: 50)) } == .area(id, CGRect(x: 200, y: 50, width: 100, height: 200)))
        say("window", await pick { drag($0, CGPoint(x: 150, y: 150), CGPoint(x: 151, y: 150)) } == .window(77, id, CGRect(x: 100, y: 120, width: 500, height: 300)))
        say("empty place is the whole screen", await pick { drag($0, CGPoint(x: 800, y: 700), CGPoint(x: 800, y: 700)) } == .screen(id))
        func key(_ code: UInt16) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)! }
        say("escape", await pick { $0.keyDown(with: key(53)) } == nil)
        say("return", await pick { $0.keyDown(with: key(36)) } == .screen(id))
        say("a slip is neither", await pick { drag($0, CGPoint(x: 150, y: 150), CGPoint(x: 400, y: 151)); say("  still open", o.isOpen); o.cancel() } == nil)
        say("closed", !o.isOpen && !NSApp.windows.contains { $0 is OverlayPanel && $0.isVisible })
    }

    private static func editor(_ app: AppDelegate, _ out: String) async {
        let model = EditorModel(image: fake(1400, 700), scale: 2)
        app.tool.openEditor(model, "Copied. Paste it anywhere, or mark it up first.")
        try? await Task.sleep(for: .seconds(1))
        guard let w = app.editors.first, let v = find(w.contentView!) else { return say("editor opens", false) }
        say("editor opens", w.isVisible)
        let mid = CGPoint(x: v.bounds.midX, y: v.bounds.midY)
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: mid.x + x, y: mid.y + y) }
        drag(v, at(180, 60), at(60, -60))
        say("arrow", model.marks.count == 1)
        for (tool, a, b) in [(EditorModel.Tool.mark(.box), at(-330, -160), at(-60, -120)), (.mark(.highlight), at(-330, -100), at(0, -78)), (.mark(.blur), at(-200, -66), at(40, -40)), (.mark(.cover), at(-330, -30), at(-100, -8))] {
            model.tool = tool
            drag(v, a, b)
        }
        say("five marks", model.marks.count == 5)
        model.tool = .mark(.text)
        model.ink = .blue
        drag(v, at(120, 70), at(120, 70))
        try? await Task.sleep(for: .seconds(0.4))
        say("text field has the keys", w.firstResponder is NSTextView)
        model.type("Pay this one")
        try? await Task.sleep(for: .seconds(0.4))
        Snapshot.write(w, to: out + "/editor.png")
        if let i = model.flattened(), let d = Files.data(i, format: .png, scale: 2) { try? d.write(to: URL(fileURLWithPath: out + "/flat.png")) }
        model.tool = .crop
        drag(v, at(-200, -100), at(100, 60))
        try? await Task.sleep(for: .seconds(0.3))
        say("crop \(model.crop ?? .zero)", model.crop.map { abs($0.width - 600) <= 2 && abs($0.height - 320) <= 2 } ?? false)
        Snapshot.write(w, to: out + "/crop.png")
        say("asks before closing", !w.windowShouldClose(w) && w.attachedSheet != nil)
    }

    /// The test window: 400 × 300, with red, green, blue and yellow corners of 60 and a square that blinks.
    private static func corners(_ i: CGImage, x: Double = 0, y: Double = 0, scale: Double) -> Bool {
        var d = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let c = CGContext(data: &d, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return [(2.0, 2.0, [255, 0, 0]), (57, 57, [255, 0, 0]), (397, 2, [0, 255, 0]), (2, 297, [0, 0, 255]), (397, 297, [255, 255, 0]), (63, 63, [255, 255, 255]), (337, 237, [255, 255, 255])].allSatisfy { px, py, want in
            let at = (Int((y + py) * scale) * i.width + Int((x + px) * scale)) * 4
            guard at >= 0, at + 3 < d.count else { return false }
            let got = d[at..<at + 3].map(Int.init), ok = zip(got, want).allSatisfy { abs($0 - $1) <= 45 }
            if !ok { print("     at", px, py, "got", got, "not", want) }
            return ok
        }
    }

    private static func real(_ tool: SnapTool, _ id: CGWindowID) async {
        do {
            guard #available(macOS 15.0, *), let w = ListedWindow.onScreen().first(where: { $0.id == id }), let screen = NSScreen.screens.first else { return say("test window", false) }
            let info = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]], pid = info?.first?[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let origin = CGDisplayBounds(screen.display).origin, r = w.frame.offsetBy(dx: -origin.x, dy: -origin.y), scale = screen.backingScaleFactor
            let one = try await Capture.window(id, shadow: false)
            say("window \(one.image.width) × \(one.image.height)", one.image.width == Int(400 * scale) && one.image.height == Int(300 * scale) && corners(one.image, scale: scale))
            let words = try await TextReader.read(one.image)
            say("text “\(words)”", words == "Snap test 4821")
            let all = try await Capture.screens([screen.display], only: pid)[screen.display]
            say("screen \(all?.image.width ?? 0) × \(all?.image.height ?? 0)", all.map { corners($0.image, x: r.minX, y: r.minY, scale: $0.scale) && $0.image.width == Int(screen.frame.width * scale) } ?? false)
            tool.store.update { $0.folder = NSTemporaryDirectory() + "snap-real"; $0.sound = true }
            try await tool.record(.window(id, screen.display, r))
            say("recording runs", tool.recordingSince != nil)
            weak let recorder = tool.recorder
            // Something of Snap's own on top of it must not be in the film
            let cover = NSPanel(contentRect: CGRect(x: screen.frame.minX + r.minX, y: screen.frame.maxY - r.maxY, width: 400, height: 300), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            cover.level = .statusBar
            cover.backgroundColor = .magenta
            cover.orderFrontRegardless()
            try await Task.sleep(for: .seconds(3))
            tool.stopRecording()
            await withCheckedContinuation { wait in tool.stopRecording { wait.resume() } }
            cover.close()
            try await Task.sleep(for: .milliseconds(300))
            say("recorder is gone", recorder == nil)
            say("recording ended", tool.recordingSince == nil && tool.saved == 1)
            guard let film = Files.recent(in: tool.store.settings.folderURL).first else { return say("film", false) }
            let asset = AVURLAsset(url: film), length = try await asset.load(.duration).seconds
            let video = try await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize, .nominalFrameRate), sound = try await asset.loadTracks(withMediaType: .audio).count
            say("film \(length) s, \(video?.0 ?? .zero), sound tracks \(sound)", length > 2.3 && length < 4 && video?.0 == CGSize(width: 400 * scale, height: 300 * scale) && sound == 1)
            let g = AVAssetImageGenerator(asset: asset)
            (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (.zero, .zero)
            var good = 0
            for t in [0.3, 1.0, 1.7, 2.2] { if corners(try await g.image(at: CMTime(seconds: t, preferredTimescale: 600)).image, scale: scale) { good += 1 } }
            say("pictures in the film \(good) of 4", good == 4)
            try FileManager.default.removeItem(at: film)
            // A folder that cannot be written to is noticed before the recording, and Snap goes on working
            let shut = tool.store.settings.folderURL.appendingPathComponent("shut")
            try FileManager.default.createDirectory(at: shut, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
            tool.store.update { $0.folder = shut.path }
            do { try await tool.record(.window(id, screen.display, r)); say("a closed folder is refused", false) } catch { say("a closed folder is refused: \(error.localizedDescription)", tool.recordingSince == nil) }
            try FileManager.default.removeItem(at: shut)
        } catch { say("\(error)", false) }
    }

    private static func find(_ v: NSView) -> CanvasView? { v as? CanvasView ?? v.subviews.lazy.compactMap(find).first }
}
#endif
