import AppKit
import NovrinKit
import NovrinUI
import QuickLookThumbnailing
import SnapCore
import SwiftUI

struct RecentPage: View {
    let tool: SnapTool
    let open: (URL) -> Void
    @State private var files: [URL] = []
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                PageHead("Recent", note: files.isEmpty ? "Pictures and recordings you save show up here." : "Click a picture to mark it up, or a recording to play it.")
                if let problem { Text(problem).foregroundStyle(Tone.warning) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 16)], spacing: 16) {
                    ForEach(files, id: \.self) { url in
                        Button { open(url) } label: { Tile(url: url) }.buttonStyle(.plain)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                Button("Move to Trash") { trash(url) }
                            }
                            .accessibilityLabel(url.deletingPathExtension().lastPathComponent)
                    }
                }
                Button("Open the folder") { NSWorkspace.shared.open(tool.store.settings.folderURL) }.buttonStyle(.chip).disabled(!FileManager.default.fileExists(atPath: tool.store.settings.folderURL.path))
            }
            .padding(.horizontal, 40).padding(.bottom, 40).frame(maxWidth: .infinity)
        }
        .onAppear(perform: look).onChange(of: tool.saved, look)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
    }

    private func look() { files = Files.recent(in: tool.store.settings.folderURL) }
    private func trash(_ url: URL) {
        problem = nil
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch { problem = "“\(url.lastPathComponent)” could not be moved to the Trash. \(error.localizedDescription)" }
        look()
    }

    private struct Tile: View {
        let url: URL
        @State private var image: NSImage?
        var body: some View {
            VStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25))
                    if let image { Image(nsImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 6)).padding(8) }
                    if url.pathExtension == "mp4" { Image(systemName: "play.circle.fill").font(.system(size: 34)).shadow(radius: 6) }
                }
                .frame(height: 130)
                Text(url.deletingPathExtension().lastPathComponent).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
            }
            .padding(10).background(.white.opacity(0.08), in: .rect(cornerRadius: 16)).contentShape(Rectangle())
            .task {
                let r = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 260, height: 130), scale: 2, representationTypes: .thumbnail)
                image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: r).nsImage
            }
        }
    }
}

struct SettingsPage: View {
    let tool: SnapTool
    @State private var atLogin = LoginItem.isOn
    @State private var loginProblem: String?

    private static var voiceNote: String {
        let ask = "Uses the microphone. macOS asks the first time."
        if #available(macOS 27.0, *) { return ask }
        return ask + " Together with the Mac's sound it makes two sound tracks, and some players play only one."
    }
    private var store: SnapStore { tool.store }
    private func toggle(_ title: String, note: String? = nil, _ path: WritableKeyPath<SnapSettings, Bool>) -> some View {
        SettingRow(title, note: note) {
            Toggle(title, isOn: Binding { store.settings[keyPath: path] } set: { new in store.update { $0[keyPath: path] = new } }).toggleStyle(.switch).labelsHidden()
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PageHead("Settings").padding(.bottom, 8)
                Card("Shortcuts") {
                    ForEach(SnapCommand.allCases, id: \.self) { c in
                        let combo = store.settings.shortcuts[c.rawValue]
                        SettingRow(c.title, note: tool.taken.contains(c) ? "Taken by another app" : c == .record ? "Press it again to stop." : nil) {
                            HStack(spacing: 6) {
                                ShortcutField(combo) { tool.setShortcut($0, for: c) }
                                Button { tool.clearShortcut(for: c) } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).foregroundStyle(Tone.secondary).opacity(combo == nil ? 0 : 1).disabled(combo == nil).accessibilityLabel("Remove the shortcut for \(c.title)")
                            }
                        }
                    }
                }
                Card("Pictures") {
                    toggle("Copy at once", note: "A new picture is on the clipboard straight away.", \.copyAtOnce)
                    toggle("Keep a window's shadow", \.shadow)
                    SettingRow("Kind of file") {
                        Picker("Kind of file", selection: Binding { store.settings.format } set: { new in store.update { $0.format = new } }) { ForEach(PictureFormat.allCases, id: \.self) { Text($0.title) } }.labelsHidden().frame(width: 100)
                    }
                    SettingRow("Save in", note: store.settings.folderURL.path(percentEncoded: false).replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")) {
                        Button("Choose…", action: chooseFolder).buttonStyle(.chip)
                    }
                }
                Card("Recording") {
                    if SnapTool.canRecord {
                        toggle("Show the pointer", \.pointer)
                        toggle("Record the Mac's sound", \.sound)
                        toggle("Record my voice", note: Self.voiceNote, \.microphone)
                    } else { Text("Recording needs macOS 15 or later.").foregroundStyle(Tone.secondary) }
                }
                Card("General") {
                    SettingRow("Open at login", note: loginProblem ?? "The shortcuts only work while Snap is running.") {
                        Toggle("Open at login", isOn: Binding(get: { atLogin }, set: setLogin)).toggleStyle(.switch).labelsHidden()
                    }
                    SettingRow("Screen recording", note: tool.allowed ? "Allowed. Snap looks at the screen only when you ask it to. Nothing leaves this Mac." : "macOS needs you to allow Snap before it can take pictures.") {
                        if tool.allowed { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.pink.bright).accessibilityLabel("Allowed") } else { Button("Allow…") { tool.askPermission() }.buttonStyle(.chip) }
                    }
                }
            }
            .frame(maxWidth: 680).padding(.horizontal, 40).padding(.bottom, 40).frame(maxWidth: .infinity)
        }
        .onAppear { atLogin = LoginItem.isOn }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in atLogin = LoginItem.isOn }
    }

    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = "Choose"
        if p.runModal() == .OK, let url = p.url { store.update { $0.folder = url == SnapSettings.usualFolder ? nil : url.path(percentEncoded: false) } }
    }

    private func setLogin(_ on: Bool) {
        loginProblem = nil
        do { try LoginItem.set(on) } catch { loginProblem = "macOS did not accept this: \(error.localizedDescription)" }
        if on, LoginItem.needsApproval { loginProblem = "Allow Novrin Snap in Login Items to finish."; LoginItem.openSettings() }
        atLogin = LoginItem.isOn
    }
}
