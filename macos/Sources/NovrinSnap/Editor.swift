import AppKit
import NovrinUI
import SnapCore
import SwiftUI
import UniformTypeIdentifiers

/// A window for one picture.
final class EditorWindow: NSWindow, NSWindowDelegate {
    let model: EditorModel
    private unowned let tool: SnapTool
    var closed: (EditorWindow) -> Void = { _ in }

    init(model: EditorModel, note: String, tool: SnapTool) {
        self.model = model
        self.tool = tool
        let room = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
        let w = min(max(model.size.width / model.scale + 80, 860), room.width * 0.86), h = min(max(model.size.height / model.scale + 180, 460), room.height * 0.86)
        super.init(contentRect: CGRect(x: room.midX - w / 2, y: room.midY - h / 2, width: w, height: h), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Snap"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = NSColor(Palette.pink.dark)
        contentMinSize = NSSize(width: 860, height: 420)
        let host = NSHostingView(rootView: EditorView(model: model, note: note, window: self))
        host.sizingOptions = []
        contentView = host
        delegate = self
    }

    @objc func copy(_ sender: Any?) { copyPicture() }
    @objc func undo(_ sender: Any?) { model.undo() }
    @objc func redo(_ sender: Any?) { model.redo() }
    @objc func saveDocument(_ sender: Any?) { tool.save(model) }

    @objc func saveDocumentAs(_ sender: Any?) {
        guard let image = model.flattened() else { return }
        let panel = NSSavePanel(), format = tool.store.settings.format, folder = tool.store.settings.folderURL
        panel.allowedContentTypes = [format == .png ? .png : .jpeg]
        if FileManager.default.fileExists(atPath: folder.path) { panel.directoryURL = folder }
        panel.nameFieldStringValue = Files.free("Snap", ending: format.ending, in: folder).lastPathComponent
        panel.beginSheetModal(for: self) { [self] answer in
            guard answer == .OK, let url = panel.url else { return }
            guard let data = Files.data(image, format: format, scale: model.scale) else { return NSSound.beep() }
            do { try data.write(to: url, options: .atomic); model.markKept() } catch { NSAlert(error: error).beginSheetModal(for: self) }
        }
    }

    func copyPicture() {
        guard let image = model.flattened(), Files.copy(image, scale: model.scale) else { return NSSound.beep() }
        model.markKept()
        tool.toast.show("Picture copied.", symbol: "checkmark.circle")
    }

    func copyText() {
        guard let image = model.flattened() else { return }
        Task { do { try await tool.copyText(of: image) } catch { tool.toast.show(error.localizedDescription, symbol: "exclamationmark.triangle") } }
    }

    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): model.canUndo
        case #selector(redo(_:)): model.canRedo
        case #selector(copy(_:)), #selector(saveDocument(_:)), #selector(saveDocumentAs(_:)): true
        default: super.validateMenuItem(item)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !model.isKept else { return true }
        let a = NSAlert()
        a.messageText = "Save this picture?"
        a.informativeText = "It has not been copied or saved since the last change."
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Don't Save").hasDestructiveAction = true
        a.beginSheetModal(for: self) { [self] answer in
            if answer == .alertFirstButtonReturn, !tool.save(model) { return }
            if answer != .alertSecondButtonReturn { close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) { closed(self) }
}

struct EditorView: View {
    @Bindable var model: EditorModel
    let note: String
    unowned let window: EditorWindow
    @FocusState private var typing: Bool

    private static let tools: [(EditorModel.Tool, String, String)] = [
        (.select, "Move", "cursorarrow"), (.mark(.arrow), "Arrow", "arrow.up.right"), (.mark(.box), "Box", "rectangle"), (.mark(.text), "Text", "textformat"),
        (.mark(.highlight), "Highlight", "highlighter"), (.mark(.blur), "Blur", "drop.halffull"), (.mark(.cover), "Cover", "rectangle.fill"), (.crop, "Crop", "crop"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Self.tools, id: \.1) { tool, name, symbol in
                    Button { model.tool = tool } label: {
                        VStack(spacing: 3) { Image(systemName: symbol).font(.system(size: 15)).frame(height: 18); Text(name).font(.system(size: 10, weight: .medium)) }
                            .frame(width: 54, height: 42).background(model.tool == tool ? Palette.pink.main : .clear, in: .rect(cornerRadius: 10)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(model.tool == tool ? .isSelected : [])
                }
                Spacer(minLength: 8)
                ForEach(Ink.allCases, id: \.self) { ink in
                    Button { model.ink = ink } label: {
                        Circle().fill(Color(red: ink.rgb.0, green: ink.rgb.1, blue: ink.rgb.2)).frame(width: 17, height: 17).overlay(Circle().strokeBorder(.white.opacity(0.35)))
                            .padding(3).overlay(Circle().strokeBorder(.white, lineWidth: model.ink == ink ? 2 : 0)).contentShape(Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(ink.rawValue.capitalized).accessibilityAddTraits(model.ink == ink ? .isSelected : [])
                }
                Picker("Size", selection: $model.weight) { Text("Small").tag(2.0); Text("Medium").tag(4.0); Text("Large").tag(8.0) }.labelsHidden().frame(width: 96)
            }
            .padding(.leading, 84).padding(.trailing, 14).padding(.vertical, 8)
            Canvas(model: model, marks: model.marks, visible: model.visible, draftCrop: model.draftCrop ?? (model.tool == .crop ? model.crop : nil), selected: model.selected, tool: model.tool).padding(.horizontal, 14)
            HStack(spacing: 10) {
                if let m = model.selectedMark, m.kind == .text {
                    TextField("Text", text: Binding { model.selectedMark?.text ?? "" } set: { model.type($0) }, axis: .vertical).textFieldStyle(.roundedBorder).lineLimit(1...4).frame(maxWidth: 260)
                        .focused($typing).onSubmit { model.finishTyping(); typing = false }.id(m.id).onAppear { typing = true }.accessibilityLabel("Text on the picture")
                } else { Text(hint).font(.system(size: 12)).foregroundStyle(Tone.secondary).lineLimit(2) }
                Spacer(minLength: 8)
                if model.selected != nil { Button("Delete") { model.deleteSelected() }.buttonStyle(.chip) }
                if model.crop != nil, model.tool == .crop { Button("Undo crop") { model.removeCrop() }.buttonStyle(.chip) }
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }.buttonStyle(.chip).disabled(!model.canUndo).accessibilityLabel("Undo")
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }.buttonStyle(.chip).disabled(!model.canRedo).accessibilityLabel("Redo")
                Button("Copy text") { window.copyText() }.buttonStyle(.chip)
                Button("Copy") { window.copyPicture() }.buttonStyle(.chip)
                Button("Save") { window.saveDocument(nil) }.buttonStyle(.chip)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
        }
        .foregroundStyle(.white).background(Backdrop(.pink)).environment(\.palette, .pink).ignoresSafeArea()
    }

    private var hint: String {
        switch model.tool {
        case .select: model.marks.isEmpty ? note : "Click a mark to select it, drag to move it, ⌫ to delete it."
        case .crop: "Drag over the part to keep."
        case .mark(.text): "Click where the text should go."
        case .mark(.blur): "Drag to blur. For passwords and numbers, use Cover: it leaves nothing to guess."
        case .mark(.cover): "Drag to cover. Nothing of what is under it is in the copy or the file."
        case .mark: note.isEmpty || !model.marks.isEmpty ? "Drag on the picture." : note
        }
    }
}

/// The picture with its marks, as large as fits. The values are given one by one so that SwiftUI notices each change.
struct Canvas: NSViewRepresentable {
    let model: EditorModel
    let marks: [Mark]
    let visible: CGRect
    let draftCrop: CGRect?
    let selected: UUID?
    let tool: EditorModel.Tool

    func makeNSView(context: Context) -> CanvasView { CanvasView(model: model) }
    func updateNSView(_ v: CanvasView, context: Context) { v.draftCrop = draftCrop; v.needsDisplay = true; v.window?.invalidateCursorRects(for: v) }
}

final class CanvasView: NSView {
    private let model: EditorModel
    var draftCrop: CGRect?
    init(model: EditorModel) { self.model = model; super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("The picture") }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: model.tool == .select ? .arrow : model.tool == .mark(.text) ? .iBeam : .crosshair) }

    /// Points on the screen for a pixel of the picture, never larger than life.
    private var zoom: Double { max(min(bounds.width / model.visible.width, bounds.height / model.visible.height, 1 / model.scale), 0.001) }
    private var origin: CGPoint { CGPoint(x: (bounds.width - model.visible.width * zoom) / 2, y: (bounds.height - model.visible.height * zoom) / 2) }
    private func pixel(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return CGPoint(x: (p.x - origin.x) / zoom + model.visible.minX, y: (p.y - origin.y) / zoom + model.visible.minY)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let v = model.visible
        c.translateBy(x: origin.x, y: origin.y)
        c.scaleBy(x: zoom, y: zoom)
        c.translateBy(x: -v.minX, y: -v.minY)
        c.interpolationQuality = .high
        c.saveGState()
        c.clip(to: v)
        // A group of its own, so that highlighting darkens the picture and not the window behind see-through parts
        c.beginTransparencyLayer(auxiliaryInfo: nil)
        Renderer.draw(model.image, marks: model.marks, in: c)
        c.endTransparencyLayer()
        c.restoreGState()
        if let keep = draftCrop {
            c.setFillColor(CGColor(gray: 0, alpha: 0.55))
            c.addRect(v)
            c.addRect(keep)
            c.fillPath(using: .evenOdd)
            outline(keep, c, dashed: false)
        }
        if let m = model.selectedMark { outline(m.bounds.insetBy(dx: -4 / zoom, dy: -4 / zoom), c, dashed: true) }
    }

    private func outline(_ r: CGRect, _ c: CGContext, dashed: Bool) {
        for (gray, width) in [(0.0, 3.0), (1.0, 1.5)] {
            c.setStrokeColor(CGColor(gray: gray, alpha: dashed && gray == 0 ? 0.5 : 0.95))
            c.setLineWidth(width / zoom)
            c.setLineDash(phase: 0, lengths: dashed && gray == 1 ? [5 / zoom, 4 / zoom] : [])
            c.stroke(r)
        }
    }

    override func mouseDown(with event: NSEvent) { window?.makeFirstResponder(self); model.press(pixel(event), slack: 6 / zoom) }
    override func mouseDragged(with event: NSEvent) { model.drag(pixel(event)) }
    override func mouseUp(with event: NSEvent) { model.release(pixel(event)) }
    override func keyDown(with event: NSEvent) {
        if [51, 117].contains(event.keyCode), model.selected != nil { model.deleteSelected() } else { super.keyDown(with: event) }
    }
}
