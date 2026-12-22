import AppKit
import NovrinKit
import Testing
@testable import SnapCore

@MainActor @Suite struct FileTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("snap-" + UUID().uuidString)
    private func done() { try? FileManager.default.removeItem(at: folder) }

    @Test func namesAreNeverReused() throws {
        defer { done() }
        let date = Date(timeIntervalSince1970: 1_797_930_615)
        let a = try Files.save(plain, format: .png, scale: 2, in: folder, at: date), b = try Files.save(plain, format: .png, scale: 2, in: folder, at: date)
        #expect(a != b && b.lastPathComponent.hasSuffix(" (2).png") && a.lastPathComponent.hasPrefix("Snap 20"))
        #expect(Files.free("Snap", ending: "png", in: folder, at: date, zone: TimeZone(identifier: "UTC")!).lastPathComponent.contains(" at "))
        let back = try Files.open(a)
        #expect(back.image.width == 200 && back.scale == 2 && Pixels(back.image).isNear(10, 10, [0, 0, 255]))
        try Data().write(to: folder.appendingPathComponent("other.png"))
        #expect(Set(Files.recent(in: folder).map(\.lastPathComponent)) == [a.lastPathComponent, b.lastPathComponent])
        #expect(Files.recent(in: folder.appendingPathComponent("none")).isEmpty)
    }

    @Test func aFolderThatCannotBeWrittenTo() throws {
        defer { done() }
        try Files.prepare(folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: SnapError.self) { try Files.prepare(folder) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }

    @Test func jpegHasNoBlackCorners() throws {
        defer { done() }
        let c = CGContext(data: nil, width: 60, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let url = try Files.save(try #require(c.makeImage()), format: .jpeg, scale: 1, in: folder)
        let back = Pixels(try Files.open(url).image)
        #expect(url.pathExtension == "jpg" && back.isNear(3, 3, white))
    }

    @Test func notAPicture() throws {
        defer { done() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("notes.png")
        try Data("hello".utf8).write(to: url)
        #expect(throws: SnapError.self) { try Files.open(url) }
    }

    @Test func theClipboardGetsThePicture() throws {
        let board = NSPasteboard(name: .init("snap-test-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        #expect(Files.copy(plain, scale: 2, to: board))
        let image = try #require(NSImage(pasteboard: board))
        #expect(image.size == NSSize(width: 100, height: 50))
    }

    @Test func settingsAreKept() throws {
        defer { done() }
        let s = SnapStore(folder: AppFolder(url: folder))
        #expect(s.settings.shortcuts.count == 4 && s.settings.folderURL == SnapSettings.usualFolder)
        s.update { $0.format = .jpeg; $0.folder = "/tmp/x"; $0.shortcuts["text"] = nil }
        let again = SnapStore(folder: AppFolder(url: folder))
        #expect(again.settings == s.settings && again.settings.shortcuts["text"] == nil && again.problem == nil)
        try Data("{".utf8).write(to: folder.appendingPathComponent("settings.json"))
        #expect(SnapStore(folder: AppFolder(url: folder)).problem != nil)
    }
}

@Suite struct SelectionTests {
    let screen = CGSize(width: 1728, height: 1117)

    @Test func areasStayOnTheScreen() {
        #expect(Selection.area(from: CGPoint(x: 300, y: 200), to: CGPoint(x: 100, y: 50), screen: screen) == CGRect(x: 100, y: 50, width: 200, height: 150))
        #expect(Selection.area(from: CGPoint(x: 1700, y: 1100), to: CGPoint(x: 9000, y: 9000), screen: screen) == CGRect(x: 1700, y: 1100, width: 28, height: 17))
        #expect(Selection.area(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 12, y: 300), screen: screen) == nil)
        #expect(Selection.pixels(CGRect(x: 10.25, y: 0, width: 20, height: 1117), scale: 2, image: CGSize(width: 3456, height: 2234)) == CGRect(x: 20, y: 0, width: 41, height: 2234))
    }

    @Test func filmsHaveEvenSides() {
        for w in stride(from: 5.0, to: 60, by: 0.5) {
            let v = Selection.video(CGRect(x: 3.5, y: 7, width: w, height: w + 1), scale: 1)
            #expect(v.width % 2 == 0 && v.height % 2 == 0 && v.width >= 2 && Double(v.width) <= w + 0.5)
        }
        #expect(Selection.video(CGRect(x: 0, y: 0, width: 1728, height: 1117), scale: 2).height == 2234)
    }

    @Test func theFrontWindowIsPicked() {
        let list = [ListedWindow(id: 1, layer: 20, alpha: 1, frame: CGRect(origin: .zero, size: screen)), ListedWindow(id: 2, layer: 0, alpha: 0, frame: CGRect(origin: .zero, size: screen)),
                    ListedWindow(id: 3, layer: 0, alpha: 1, frame: CGRect(x: 0, y: 0, width: 500, height: 5)), ListedWindow(id: 4, layer: 0, alpha: 1, frame: CGRect(x: 0, y: 0, width: 500, height: 400)),
                    ListedWindow(id: 5, layer: 0, alpha: 1, frame: CGRect(x: 0, y: 0, width: 900, height: 900))]
        #expect(ListedWindow.at(CGPoint(x: 10, y: 2), in: list)?.id == 4 && ListedWindow.at(CGPoint(x: 600, y: 600), in: list)?.id == 5 && ListedWindow.at(CGPoint(x: 1000, y: 1000), in: list) == nil)
    }
}
