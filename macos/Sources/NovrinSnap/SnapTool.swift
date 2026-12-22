import AVFoundation
import AppKit
import NovrinKit
import Observation
import SnapCore

/// Snap as a whole: the shortcuts, the permission, and what happens to a picture or a recording.
@MainActor @Observable final class SnapTool {
    let store: SnapStore
    private(set) var allowed = CGPreflightScreenCaptureAccess()
    /// Shortcuts another app holds.
    private(set) var taken = Set<SnapCommand>()
    /// When the recording that is running began.
    private(set) var recordingSince: Date?
    /// Counts what was saved, so that the Recent page looks again.
    private(set) var saved = 0
    @ObservationIgnored var showWindow: () -> Void = {}
    @ObservationIgnored var openEditor: (EditorModel, String) -> Void = { _, _ in }
    @ObservationIgnored let toast = Toast()
    @ObservationIgnored let overlay = Overlay()
    @ObservationIgnored private var registered = Set<SnapCommand>()
    @ObservationIgnored private var busy = false
    @ObservationIgnored private(set) var recorder: AnyObject?
    @ObservationIgnored private var frame: RecordingFrame?
    @ObservationIgnored private var whenStopped: [() -> Void] = []

    static var canRecord: Bool { if #available(macOS 15.0, *) { true } else { false } }

    init(folder: AppFolder) { store = SnapStore(folder: folder) }

    // MARK: Permission

    func refresh() { let now = CGPreflightScreenCaptureAccess(); if now != allowed { allowed = now } }

    func askPermission() {
        // macOS asks only once; after that the switch in Settings is the only way
        if !CGRequestScreenCaptureAccess(), store.settings.askedForScreen, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
        store.update { $0.askedForScreen = true }
        refresh()
    }

    // MARK: Shortcuts

    func registerAll() {
        for c in registered { HotKeys.shared.remove(c.rawValue) }
        (registered, taken) = ([], [])
        for c in SnapCommand.allCases { if let combo = store.settings.shortcuts[c.rawValue], !register(combo, c) { taken.insert(c) } }
    }

    private func register(_ combo: KeyCombo, _ c: SnapCommand) -> Bool {
        guard HotKeys.shared.set(combo, for: c.rawValue, action: { [weak self] in self?.run(c) }) else { return false }
        registered.insert(c)
        return true
    }

    /// Returns a message when the shortcut cannot be used; the old one then stays.
    func setShortcut(_ combo: KeyCombo, for c: SnapCommand) -> String? {
        if let other = SnapCommand.allCases.first(where: { $0 != c && store.settings.shortcuts[$0.rawValue] == combo }) { return "Already used for “\(other.title)”" }
        if store.settings.shortcuts[c.rawValue] == combo, registered.contains(c) { return nil }
        if HotKeys.isMacShortcut(combo) { return "macOS uses \(combo.label)" }
        guard register(combo, c) else { return "\(combo.label) is taken by another app" }
        taken.remove(c)
        store.update { $0.shortcuts[c.rawValue] = combo }
        return nil
    }

    func clearShortcut(for c: SnapCommand) {
        HotKeys.shared.remove(c.rawValue)
        registered.remove(c)
        taken.remove(c)
        store.update { $0.shortcuts[c.rawValue] = nil }
    }

    // MARK: Taking pictures

    /// Pressing a shortcut again while choosing cancels; while recording, the recording shortcut stops it.
    func run(_ c: SnapCommand) {
        if c == .record, recordingSince != nil { return stopRecording() }
        if overlay.isOpen { return overlay.cancel() }
        guard !busy else { return }
        if c == .record, !Self.canRecord { return toast.show("Recording needs macOS 15 or later.", symbol: "exclamationmark.triangle") }
        refresh()
        guard allowed else { showWindow(); return askPermission() }
        busy = true
        Task {
            do { try await take(c) } catch { failed(error) }
            busy = false
        }
    }

    private func take(_ c: SnapCommand) async throws {
        let windows = ListedWindow.onScreen()
        let here = NSScreen.underPointer?.display ?? CGMainDisplayID()
        let shots = try await Capture.screens(c == .screen ? [here] : NSScreen.screens.map(\.display))
        guard !shots.isEmpty else { throw SnapError("macOS gave no picture of the screen.") }
        guard c != .screen else { if let shot = shots[here] { got(shot) }; return }
        let hint = switch c {
        case .record: "Drag over the part to record, or click a window.  ↩ whole screen   ⎋ cancel"
        case .text: "Drag over the text to copy, or click a window.  ⎋ cancel"
        default: "Drag over an area, or click a window.  ↩ whole screen   ⎋ cancel"
        }
        guard let pick = await withCheckedContinuation({ wait in overlay.show(shots, windows: windows, hint: hint) { wait.resume(returning: $0) } }) else { return }
        if c == .record { return try await record(pick) }
        guard let shot = try await picture(pick, shots) else { return }
        if c == .text { try await copyText(of: shot.image) } else { got(shot) }
    }

    private func picture(_ pick: Pick, _ shots: [CGDirectDisplayID: Shot]) async throws -> Shot? {
        switch pick {
        case .screen(let id): return shots[id]
        case .window(let w, let id, let area):
            // Alone, with the parts behind others; if it has closed since, as it stood on the screen
            if let shot = try? await Capture.window(w, shadow: store.settings.shadow) { return shot }
            return try await picture(.area(id, area), shots)
        case .area(let id, let area):
            guard let s = shots[id], let part = s.image.cropping(to: Selection.pixels(area, scale: s.scale, image: CGSize(width: s.image.width, height: s.image.height))) else { return nil }
            return Shot(image: part, scale: s.scale)
        }
    }

    private func got(_ shot: Shot) {
        let model = EditorModel(image: shot.image, scale: shot.scale)
        let copied = store.settings.copyAtOnce && Files.copy(shot.image, scale: shot.scale)
        if copied { model.markCopied() }
        openEditor(model, copied ? "Copied. Paste it anywhere, or mark it up first." : "")
    }

    func copyText(of image: CGImage) async throws {
        let text = try await TextReader.read(image)
        guard !text.isEmpty else { return toast.show("No text found there.", symbol: "text.viewfinder") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        let n = text.split(whereSeparator: \.isWhitespace).count
        toast.show(n == 1 ? "1 word copied." : "\(n) words copied.", symbol: "text.viewfinder")
    }

    private func failed(_ error: Error) {
        refresh()
        if !allowed { return showWindow() }
        toast.show(error.localizedDescription, symbol: "exclamationmark.triangle")
    }

    /// Returns whether it was saved.
    @discardableResult func save(_ model: EditorModel) -> Bool {
        guard let image = model.flattened() else { return false }
        do {
            let url = try Files.save(image, format: store.settings.format, scale: model.scale, in: store.settings.folderURL)
            model.markSaved()
            saved += 1
            toast.show("Saved as “\(url.lastPathComponent)”", symbol: "checkmark.circle", button: "Show") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            return true
        } catch {
            toast.show("The picture could not be saved. \(error.localizedDescription)", symbol: "exclamationmark.triangle")
            return false
        }
    }

    // MARK: Recording

    func record(_ pick: Pick) async throws {
        guard #available(macOS 15.0, *) else { return }
        let (id, area): (CGDirectDisplayID, CGRect) = switch pick {
        case .area(let id, let r), .window(_, let id, let r): (id, r)
        case .screen(let id): (id, CGRect(origin: .zero, size: CGDisplayBounds(id).size))
        }
        let s = store.settings
        try Files.prepare(s.folderURL)
        var voice = s.microphone
        if voice, !(await AVCaptureDevice.requestAccess(for: .audio)) {
            voice = false
            toast.show("Recording without your voice: Snap may not use the microphone.", symbol: "mic.slash")
        }
        let r = Recorder(file: Files.free("Recording", ending: "mp4", in: s.folderURL))
        r.ended = { [weak self, file = r.file] error in Task { await self?.recordingEnded(file, error) } }
        recorder = r
        frame = RecordingFrame(display: id, area: area)
        do { try await r.start(display: id, area: area, options: RecordingOptions(pointer: s.pointer, sound: s.sound, microphone: voice)) } catch {
            frame?.close()
            (frame, recorder) = (nil, nil)
            throw error
        }
        guard recorder === r else { return }                      // already over
        recordingSince = .now
    }

    func stopRecording(then: (() -> Void)? = nil) {
        guard #available(macOS 15.0, *), recordingSince != nil, let r = recorder as? Recorder else { then?(); return }
        if let then { whenStopped.append(then) }
        r.stop()
    }

    @available(macOS 15.0, *)
    private func recordingEnded(_ file: URL, _ error: Error?) async {
        frame?.close()
        (frame, recorder, recordingSince) = (nil, nil, nil)
        // A film cut short, by a lost screen for example, is still a film
        if await Recorder.plays(file) {
            saved += 1
            toast.show(error == nil ? "Recording saved." : "The recording was cut short. The part up to then is saved.", symbol: "film", button: "Show") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        } else { toast.show("The recording failed. \(error?.localizedDescription ?? "")", symbol: "exclamationmark.triangle") }
        let waiting = whenStopped
        whenStopped = []
        waiting.forEach { $0() }
    }
}
