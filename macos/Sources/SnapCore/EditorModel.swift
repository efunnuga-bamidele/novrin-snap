import AppKit
import Foundation
import Observation

/// A picture being marked up. The original is never changed.
@MainActor @Observable public final class EditorModel {
    public enum Tool: Hashable, Sendable { case select, crop, mark(Mark.Kind) }
    struct State: Equatable { var marks: [Mark] = []; var crop: CGRect? }

    public let image: CGImage
    /// Pixels to a point: 2 on a Retina screen.
    public let scale: Double
    public private(set) var selected: UUID?
    public var tool: Tool = .mark(.arrow) {
        didSet {
            guard tool != oldValue else { return }
            (selected, dragged, draft, draftCrop) = (nil, nil, nil, nil)
            commit()
        }
    }
    public var ink: Ink = .red { didSet { restyle { $0.ink = ink } } }
    /// Line width in points.
    public var weight: Double = 4 { didSet { restyle { $0.weight = weight * scale } } }

    private(set) var state = State()
    private var past: [State] = []
    private var future: [State] = []
    /// The state last saved, and the one last copied with the count of the clipboard after it.
    private var saved: State?
    private var copied: (state: State, count: Int)?
    @ObservationIgnored var clipboard: () -> Int = { NSPasteboard.general.changeCount }
    private var dragged: CGPoint?
    /// Before the drag or the typing that is going on.
    private var before: State?
    /// The mark or crop being drawn.
    public private(set) var draft: Mark?
    public private(set) var draftCrop: CGRect?

    public init(image: CGImage, scale: Double) {
        self.image = image
        self.scale = max(scale, 1)
    }

    public var size: CGSize { CGSize(width: image.width, height: image.height) }
    public var marks: [Mark] { state.marks + (draft.map { [$0] } ?? []) }
    public var crop: CGRect? { state.crop }
    /// What the editor shows. While cropping, all of it.
    public var visible: CGRect { tool == .crop ? CGRect(origin: .zero, size: size) : state.crop ?? CGRect(origin: .zero, size: size) }
    public var selectedMark: Mark? { state.marks.first { $0.id == selected } }
    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    /// Whether closing loses nothing. A copy counts only while it is still on the clipboard.
    public var isKept: Bool { saved == state || copied.map { $0.state == state && $0.count == clipboard() } ?? false }

    public func markSaved() { finishTyping(); saved = state }
    public func markCopied() { finishTyping(); copied = (state, clipboard()) }
    public func flattened() -> CGImage? { Renderer.flatten(image, marks: state.marks, crop: state.crop) }

    // MARK: Drawing

    public func press(_ p: CGPoint, slack: Double) {
        finishTyping()
        before = state
        dragged = p
        switch tool {
        case .select: selected = state.marks.last { $0.isHit(p, slack: slack) }?.id
        case .crop: draftCrop = nil
        case .mark(.text): break
        case .mark(let kind): draft = Mark(kind: kind, start: p, end: p, ink: ink, weight: weight * scale)
        }
    }

    public func drag(_ p: CGPoint) {
        guard let from = dragged else { return }
        switch tool {
        case .select:
            guard let i = state.marks.firstIndex(where: { $0.id == selected }) else { return }
            state.marks[i].move(by: CGSize(width: p.x - from.x, height: p.y - from.y))
            dragged = p
        case .crop: draftCrop = CGRect(from: from, to: p).intersection(CGRect(origin: .zero, size: size))
        case .mark: draft?.end = p
        }
    }

    public func release(_ p: CGPoint) {
        guard let from = dragged else { return }
        drag(p)
        let least = 4 * scale
        switch tool {
        case .select: break
        case .crop:
            if let c = draftCrop?.integral, !c.isNull, c.width >= least, c.height >= least { state.crop = c; tool = .select }
        case .mark(.text):
            let m = Mark(kind: .text, start: p, end: p, ink: ink, weight: weight * scale, text: "Text")
            state.marks.append(m)
            commit()
            tool = .select
            selected = m.id
        case .mark(let kind):
            // A click, or a slip of the hand, is not a mark
            if let m = draft, kind == .arrow ? hypot(p.x - from.x, p.y - from.y) >= least : (m.rect.width >= least && m.rect.height >= least) { state.marks.append(m) }
        }
        (draft, draftCrop, dragged) = (nil, nil, nil)
        commit()
    }

    /// Makes one step to undo out of everything since `before`.
    private func commit() {
        if let before, before != state { past.append(before); future = [] }
        before = nil
    }

    // MARK: Changing

    private func change(_ edit: (inout State) -> Void) {
        finishTyping()
        before = state
        edit(&state)
        commit()
    }

    private func restyle(_ edit: (inout Mark) -> Void) {
        guard let i = state.marks.firstIndex(where: { $0.id == selected }) else { return }
        change { edit(&$0.marks[i]) }
    }

    /// Typing is one step to undo, however many letters.
    public func type(_ text: String) {
        guard let i = state.marks.firstIndex(where: { $0.id == selected && $0.kind == .text }), state.marks[i].text != text else { return }
        if before == nil { before = state }
        state.marks[i].text = text
    }

    public func finishTyping() { if dragged == nil { commit() } }

    public func deleteSelected() {
        guard selectedMark != nil else { return }
        change { s in s.marks.removeAll { $0.id == selected } }
        selected = nil
    }

    public func removeCrop() { change { $0.crop = nil } }

    public func undo() {
        finishTyping()
        guard dragged == nil, let last = past.popLast() else { return }
        future.append(state)
        state = last
        if selectedMark == nil { selected = nil }
    }

    public func redo() {
        finishTyping()
        guard dragged == nil, let next = future.popLast() else { return }
        past.append(state)
        state = next
        if selectedMark == nil { selected = nil }
    }
}
