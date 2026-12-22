import Foundation
import NovrinKit
import Observation

public enum SnapCommand: String, CaseIterable, Codable, Sendable {
    case picture, screen, record, text
    public var title: String {
        switch self {
        case .picture: "Area or window"
        case .screen: "Whole screen"
        case .record: "Record the screen"
        case .text: "Copy text from the screen"
        }
    }
    /// ⌥ with the keys macOS uses for its own pictures: 3, 4, 5, and 6 for text.
    var usualShortcut: KeyCombo {
        let key: UInt16 = switch self {
        case .screen: 20
        case .picture: 21
        case .record: 23
        case .text: 22
        }
        return KeyCombo(keyCode: key, command: true, option: true, shift: true)
    }
}

public struct SnapSettings: Codable, Equatable, Sendable {
    /// By command; a command without an entry has no shortcut.
    public var shortcuts: [String: KeyCombo]
    /// Nil is the usual folder.
    public var folder: String?
    public var format = PictureFormat.png
    public var copyAtOnce = true
    public var shadow = false
    public var pointer = true
    public var sound = false
    public var microphone = false
    /// macOS shows its question about the screen only once.
    public var askedForScreen = false

    public static let usualFolder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/Novrin Snap", isDirectory: true)
    public var folderURL: URL { folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.usualFolder }

    public init() { shortcuts = Dictionary(uniqueKeysWithValues: SnapCommand.allCases.map { ($0.rawValue, $0.usualShortcut) }) }

    public init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shortcuts = try c.decodeIfPresent([String: KeyCombo].self, forKey: .shortcuts) ?? shortcuts
        folder = try c.decodeIfPresent(String.self, forKey: .folder)
        format = try c.decodeIfPresent(PictureFormat.self, forKey: .format) ?? format
        copyAtOnce = try c.decodeIfPresent(Bool.self, forKey: .copyAtOnce) ?? copyAtOnce
        shadow = try c.decodeIfPresent(Bool.self, forKey: .shadow) ?? shadow
        pointer = try c.decodeIfPresent(Bool.self, forKey: .pointer) ?? pointer
        sound = try c.decodeIfPresent(Bool.self, forKey: .sound) ?? sound
        askedForScreen = try c.decodeIfPresent(Bool.self, forKey: .askedForScreen) ?? askedForScreen
        microphone = try c.decodeIfPresent(Bool.self, forKey: .microphone) ?? microphone
    }
}

@MainActor @Observable public final class SnapStore {
    public private(set) var settings = SnapSettings()
    public var problem: String?
    @ObservationIgnored private let file: JSONStore<SnapSettings>
    /// The file is there but cannot be read; saving would lose it.
    @ObservationIgnored private var locked = false

    public init(folder: AppFolder) {
        file = JSONStore(folder: folder, name: "settings.json")
        do {
            switch try file.load() {
            case .value(let v): settings = v
            case .missing: break
            case .damaged(let kept): problem = "The settings could not be read, so Snap started again without them. The old file is kept as “\(kept.lastPathComponent)”."
            }
        } catch {
            locked = true
            problem = "The settings could not be opened. Changes to them will not be saved. \(error.localizedDescription)"
        }
    }

    public func update(_ change: (inout SnapSettings) -> Void) {
        var new = settings
        change(&new)
        guard new != settings else { return }
        settings = new
        guard !locked else { return }
        do { try file.save(new) } catch { problem = "Snap could not save your changes. \(error.localizedDescription)" }
    }
}
