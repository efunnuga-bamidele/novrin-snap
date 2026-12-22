import AppKit
import SnapCore

extension NSScreen {
    /// The one with the pointer, also at its very edge.
    static var underPointer: NSScreen? { screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? main }
    var display: CGDirectDisplayID { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0 }
}

/// What the user chose. Areas are in points from the top left of their screen.
enum Pick: Equatable {
    case area(CGDirectDisplayID, CGRect), window(CGWindowID, CGDirectDisplayID, CGRect), screen(CGDirectDisplayID)
}

/// The screens stand still under a veil while the user drags an area or clicks a window. ⎋ cancels, ↩ takes the whole screen.
@MainActor final class Overlay {
    private var panels: [OverlayPanel] = []
    private var done: ((Pick?) -> Void)?
    private var observer: NSObjectProtocol?
    var isOpen: Bool { done != nil }
    var views: [OverlayView] { panels.compactMap { $0.contentView as? OverlayView } }

    func show(_ shots: [CGDirectDisplayID: Shot], windows: [ListedWindow], hint: String, done: @escaping (Pick?) -> Void) {
        self.done = done
        for screen in NSScreen.screens {
            guard let shot = shots[screen.display] else { continue }
            let p = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .screenSaver
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.isReleasedWhenClosed = false
            p.hasShadow = false
            p.acceptsMouseMovedEvents = true
            p.animationBehavior = .none
            p.contentView = OverlayView(shot: shot, display: screen.display, size: screen.frame.size, windows: windows, hint: hint) { [weak self] in self?.finish($0) }
            p.setFrame(screen.frame, display: true)
            panels.append(p)
        }
        guard !panels.isEmpty else { return finish(nil) }
        panels.forEach { $0.orderFrontRegardless() }
        let here = panels.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? panels[0]
        here.makeKey()
        here.makeFirstResponder(here.contentView)
        views.forEach { $0.point() }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finish(nil) } }
    }

    func cancel() { finish(nil) }

    private func finish(_ pick: Pick?) {
        guard let done else { return }
        self.done = nil
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        panels.forEach { $0.close() }
        panels = []
        NSCursor.arrow.set()
        done(pick)
    }
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    /// One of Snap's own questions may be open
    override var worksWhenModal: Bool { get { true } set {} }
}

final class OverlayView: NSView {
    private let display: CGDirectDisplayID
    private let windows: [ListedWindow]
    private let done: (Pick?) -> Void
    private let veil = CAShapeLayer(), edge = CAShapeLayer(), label = CATextLayer(), hint = CATextLayer()
    private var start: CGPoint?
    private var now = CGPoint.zero

    init(shot: Shot, display: CGDirectDisplayID, size: CGSize, windows: [ListedWindow], hint text: String, done: @escaping (Pick?) -> Void) {
        self.display = display
        self.done = done
        // From the top left of this screen instead of the main one
        let origin = CGDisplayBounds(display).origin
        self.windows = windows.map { ListedWindow(id: $0.id, layer: $0.layer, alpha: $0.alpha, frame: $0.frame.offsetBy(dx: -origin.x, dy: -origin.y)) }
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.contents = shot.image
        layer?.contentsGravity = .resize
        veil.fillRule = .evenOdd
        veil.fillColor = CGColor(gray: 0, alpha: 0.38)
        edge.fillColor = nil
        edge.strokeColor = CGColor(gray: 1, alpha: 1)
        edge.lineWidth = 2
        for l in [label, hint] {
            l.contentsScale = shot.scale
            l.fontSize = 13
            l.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
            l.alignmentMode = .center
            l.cornerRadius = 7
            l.backgroundColor = CGColor(gray: 0, alpha: 0.75)
            l.foregroundColor = .white
        }
        hint.string = text
        [veil, edge, label, hint].forEach { layer?.addSublayer($0) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityLabel(text)
        redraw()
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    private var isHere: Bool { bounds.contains(now) }

    /// Starts from where the pointer is already.
    func point() {
        guard let window else { return }
        now = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        redraw()
    }

    private var area: CGRect? { start.flatMap { Selection.area(from: $0, to: now, screen: bounds.size) } }
    private var under: ListedWindow? { isHere ? ListedWindow.at(now, in: windows) : nil }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let hole = area ?? (start == nil || isHere ? under?.frame.intersection(bounds) : nil)
        let path = CGMutablePath()
        path.addRect(bounds)
        if let hole { path.addRect(hole) }
        veil.path = path
        edge.path = hole.map { CGPath(rect: $0, transform: nil) }
        label.isHidden = area == nil
        if let area {
            label.string = "\(Int(area.width.rounded())) × \(Int(area.height.rounded()))"
            let below = area.maxY + 32 < bounds.maxY
            label.frame = CGRect(x: min(max(area.midX - 55, 4), bounds.maxX - 114), y: below ? area.maxY + 8 : area.maxY - 28, width: 110, height: 20)
        }
        hint.isHidden = start != nil || !isHere
        let width = hint.preferredFrameSize().width + 28
        hint.frame = CGRect(x: bounds.midX - width / 2, y: 60, width: width, height: 21)
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        now = convert(event.locationInWindow, from: nil)
        if isHere, window?.isKeyWindow == false { window?.makeKey(); window?.makeFirstResponder(self) }
        redraw()
    }
    override func mouseExited(with event: NSEvent) { if start == nil { now = CGPoint(x: -1, y: -1); redraw() } }
    override func mouseDown(with event: NSEvent) { now = convert(event.locationInWindow, from: nil); start = now; redraw() }
    override func mouseDragged(with event: NSEvent) { now = convert(event.locationInWindow, from: nil); redraw() }
    override func mouseUp(with event: NSEvent) {
        guard let from = start else { return }
        now = convert(event.locationInWindow, from: nil)
        if let area { return done(.area(display, area)) }
        // A long, thin drag is a slip, not a click on what lies there
        guard hypot(now.x - from.x, now.y - from.y) < Selection.least * 2 else { start = nil; return redraw() }
        if let w = under { done(.window(w.id, display, w.frame.intersection(bounds))) } else { done(.screen(display)) }
    }
    override func rightMouseDown(with event: NSEvent) { done(nil) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: done(nil)
        case 36, 76: done(.screen(display))
        default: NSSound.beep()
        }
    }
}

/// A red line around what is being recorded. It lets every click through and is not in the film.
@MainActor final class RecordingFrame {
    private let panel: NSPanel
    init?(display: CGDirectDisplayID, area: CGRect) {
        guard let screen = NSScreen.screens.first(where: { $0.display == display }) else { return nil }
        let r = CGRect(x: screen.frame.minX + area.minX, y: screen.frame.maxY - area.maxY, width: area.width, height: area.height).insetBy(dx: -3, dy: -3)
        panel = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.isOpaque = false
        panel.hasShadow = false
        panel.backgroundColor = .clear
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let v = NSView(frame: CGRect(origin: .zero, size: r.size))
        v.wantsLayer = true
        v.layer?.borderWidth = 3
        v.layer?.borderColor = NSColor.systemRed.cgColor
        panel.contentView = v
        panel.setFrame(r, display: true)
        panel.orderFrontRegardless()
    }
    func close() { panel.close() }
}
