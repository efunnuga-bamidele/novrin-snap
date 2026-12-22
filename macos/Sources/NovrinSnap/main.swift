import AppKit
import NovrinKit
import NovrinUI
import SnapCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor @Observable final class Navigation {
    var section: String
    init() {
        section = "home"
        #if DEBUG
        section = ProcessInfo.processInfo.environment["NOVRIN_SECTION"] ?? section
        #endif
    }
}

struct RootView: View {
    let tool: SnapTool
    @Bindable var navigation: Navigation
    let run: (SnapCommand) -> Void
    let open: (URL) -> Void
    private let sections = [
        AppSection("home", "Snap", emblem: .snap, palette: .pink),
        AppSection("recent", "Recent", emblem: .recent, palette: .blue),
        AppSection("settings", "Settings", emblem: .settings, palette: .indigo, atBottom: true),
    ]

    var body: some View {
        Shell(sections, current: $navigation.section) { id in
            VStack(spacing: 10) {
                if let problem = tool.store.problem {
                    HStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
                        Text(problem).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Dismiss") { tool.store.problem = nil }.buttonStyle(.chip)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8).background(.white.opacity(0.1), in: .rect(cornerRadius: 12)).padding(.trailing, 8)
                }
                switch id {
                case "recent": RecentPage(tool: tool, open: open)
                case "settings": SettingsPage(tool: tool)
                default: home
                }
            }
        }
    }

    private var home: some View {
        VStack(spacing: 0) {
            IntroPage(.snap, title: "Snap", tagline: "Pictures and films of your screen, ready to share.", features: [
                "An area, a window or the whole screen", "Arrows, text, blur and crop", "Copy the words out of any picture", "Record the screen",
            ]) {
                if tool.allowed {
                    HStack(spacing: 8) {
                        Button("Whole screen") { run(.screen) }.buttonStyle(.chip)
                        Button("Copy text") { run(.text) }.buttonStyle(.chip)
                        if SnapTool.canRecord { Button(tool.recordingSince == nil ? "Record" : "Stop recording") { run(.record) }.buttonStyle(.chip) }
                    }
                } else { Text("macOS needs you to allow Snap to see the screen. Choose Allow, switch on Novrin Snap, then open Snap again.").font(.system(size: 14)).foregroundStyle(Tone.warning) }
            }
            if tool.allowed { GoButton("Capture") { run(.picture) }.padding(.bottom, 18) } else { GoButton("Allow") { tool.askPermission() }.padding(.bottom, 18) }
        }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let navigation = Navigation()
    let tool = SnapTool(folder: AppFolder(app: "Novrin Snap"))
    private(set) var editors: [EditorWindow] = []
    private var status: NSStatusItem?
    private let menu = NSMenu()
    private var clock: Timer?
    private(set) lazy var window: NSWindow = {
        let w = AppWindow.make(title: "Novrin Snap", content: RootView(tool: tool, navigation: navigation, run: { [weak self] in self?.runFromWindow($0) }, open: { [weak self] in self?.open($0) }))
        w.delegate = self
        return w
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(app: "Novrin Snap", extra: [fileMenu()])
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status = item
        menu.delegate = self
        watchRecording()
        tool.showWindow = { [weak self] in self?.showWindow() }
        tool.openEditor = { [weak self] in self?.edit($0, note: $1) }
        #if DEBUG
        if SelfTest.runIfAsked(self) { return }
        #endif
        tool.registerAll()
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.eventID == kAEOpenApplication && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin || tool.store.problem != nil || !tool.allowed { showWindow() }
        #if DEBUG
        Snapshot.runIfAsked(window)
        #endif
    }

    func applicationDidBecomeActive(_ notification: Notification) { tool.refresh() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if !hasVisibleWindows { showWindow() }; return true }

    /// A recording is finished first, and pictures that would be lost are asked about.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let open = editors.filter { !$0.model.isKept }
        if !open.isEmpty {
            let a = NSAlert()
            a.messageText = open.count == 1 ? "A picture has not been saved." : "\(open.count) pictures have not been saved."
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Quit Without Saving").hasDestructiveAction = true
            if a.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        guard tool.recordingSince != nil else { return .terminateNow }
        tool.stopRecording { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // MARK: Windows

    func windowWillClose(_ notification: Notification) { hideFromDock(besides: window) }

    /// The Dock icon is there while a window is, as in Memory Guard.
    private func hideFromDock(besides closing: NSWindow) {
        if !([window] + editors).contains(where: { $0 !== closing && ($0.isVisible || $0.isMiniaturized) }) { NSApp.setActivationPolicy(.accessory) }
    }

    @objc private func showWindow() {
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func edit(_ model: EditorModel, note: String) {
        let e = EditorWindow(model: model, note: note, tool: tool)
        e.closed = { [weak self] w in
            self?.hideFromDock(besides: w)
            self?.editors.removeAll { $0 === w }
        }
        if let last = editors.last { e.setFrameTopLeftPoint(last.cascadeTopLeft(from: CGPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))) }
        editors.append(e)
        NSApp.setActivationPolicy(.regular)
        e.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func open(_ url: URL) {
        if url.pathExtension == "mp4" { NSWorkspace.shared.open(url); return }
        do {
            let (image, scale) = try Files.open(url)
            let model = EditorModel(image: image, scale: scale)
            model.markSaved()
            edit(model, note: "Saving makes a new file; this one stays as it is.")
        } catch { tool.toast.show(error.localizedDescription, symbol: "exclamationmark.triangle") }
    }

    /// Snap's own window is in the way when a picture is asked for from it.
    private func runFromWindow(_ c: SnapCommand) {
        guard tool.allowed, tool.recordingSince == nil || c != .record else { return tool.run(c) }
        window.orderOut(nil)
        hideFromDock(besides: window)
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            tool.run(c)
        }
    }

    // MARK: Menus

    private func fileMenu() -> NSMenuItem {
        let m = NSMenu(title: "File"), holder = NSMenuItem()
        m.addItem(withTitle: "Open Picture…", action: #selector(openPicture), keyEquivalent: "o")
        m.addItem(withTitle: "Save", action: #selector(EditorWindow.saveDocument(_:)), keyEquivalent: "s")
        m.addItem(withTitle: "Save As…", action: #selector(EditorWindow.saveDocumentAs(_:)), keyEquivalent: "S")
        holder.submenu = m
        return holder
    }

    @objc private func openPicture() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        NSApp.activate()
        if p.runModal() == .OK, let url = p.url { open(url) }
    }

    /// While recording, the menu bar shows the time, and a click there stops it.
    private func watchRecording() {
        let since = withObservationTracking { tool.recordingSince } onChange: { [weak self] in Task { @MainActor in self?.watchRecording() } }
        clock?.invalidate()
        clock = nil
        guard let button = status?.button else { return }
        if let since {
            status?.menu = nil
            button.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")?.withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(stop)
            let tick: @MainActor @Sendable () -> Void = { button.title = " " + Duration.seconds(Int(Date.now.timeIntervalSince(since))).formatted(.time(pattern: .minuteSecond)) }
            tick()
            let t = Timer(timeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated { tick() } }
            RunLoop.main.add(t, forMode: .common)
            clock = t
        } else {
            button.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Novrin Snap")
            button.title = ""
            button.action = nil
            status?.menu = menu
        }
    }

    @objc private func stop() { tool.stopRecording() }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for c in SnapCommand.allCases where c != .record || SnapTool.canRecord {
            let item = menu.addItem(withTitle: c.title, action: #selector(runItem(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.rawValue
            if let combo = tool.store.settings.shortcuts[c.rawValue] { item.badge = NSMenuItemBadge(string: combo.label) }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Picture…", action: #selector(openPicture), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open Novrin Snap", action: #selector(showWindow), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @objc private func runItem(_ item: NSMenuItem) {
        guard let c = (item.representedObject as? String).flatMap(SnapCommand.init) else { return }
        // The menu is still fading out
        Task { try? await Task.sleep(for: .milliseconds(250)); tool.run(c) }
    }
}

#if DEBUG
/// `NOVRIN_SNAPSHOT=out.png` draws the window to a file and quits.
@MainActor enum Snapshot {
    static func runIfAsked(_ window: NSWindow) {
        guard let path = ProcessInfo.processInfo.environment["NOVRIN_SNAPSHOT"] else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            write(window, to: path)
            exit(0)
        }
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif

IconExport.runIfAsked(emblem: .snap, palette: .pink)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)
NSApp.run()
