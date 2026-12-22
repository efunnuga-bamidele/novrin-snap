import CoreGraphics
@preconcurrency import ScreenCaptureKit

/// A picture of a screen or a window.
public struct Shot: Sendable {
    public let image: CGImage
    /// Pixels to a point.
    public let scale: Double
    public init(image: CGImage, scale: Double) {
        self.image = image
        self.scale = scale
    }
}

@MainActor public enum Capture {
    /// All the screens asked for, taken at the same moment, by display number. With `only`, other programs' windows are left out.
    public static func screens(_ ids: [CGDirectDisplayID], only: pid_t? = nil) async throws -> [CGDirectDisplayID: Shot] {
        try await RecordingRun.inTime { try await allScreens(ids, only: only) }
    }

    private static func allScreens(_ ids: [CGDirectDisplayID], only: pid_t?) async throws -> [CGDirectDisplayID: Shot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true), displays = content.displays.filter { ids.contains($0.displayID) }
        let others = only.map { only in content.applications.filter { $0.processID != only } } ?? []
        let jobs = displays.map { Job(id: $0.displayID, filter: SCContentFilter(display: $0, excludingApplications: others, exceptingWindows: [])) }
        return try await withThrowingTaskGroup(of: (CGDirectDisplayID, Shot).self) { group in
            for job in jobs { group.addTask { (job.id, try await take(job.filter, shadow: true)) } }
            var shots: [CGDirectDisplayID: Shot] = [:]
            for try await (id, shot) in group { shots[id] = shot }
            return shots
        }
    }

    /// The filter is made once and only read by its one task.
    private struct Job: @unchecked Sendable { let id: CGDirectDisplayID; let filter: SCContentFilter }

    /// The window alone, also the parts behind other windows. Its corners are see-through.
    public static func window(_ id: CGWindowID, shadow: Bool) async throws -> Shot {
        try await RecordingRun.inTime { try await oneWindow(id, shadow: shadow) }
    }

    private static func oneWindow(_ id: CGWindowID, shadow: Bool) async throws -> Shot {
        guard let w = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true).windows.first(where: { $0.windowID == id }) else { throw SnapError("That window has closed.") }
        return try await take(SCContentFilter(desktopIndependentWindow: w), shadow: shadow)
    }

    nonisolated private static func take(_ filter: SCContentFilter, shadow: Bool) async throws -> Shot {
        let scale = Double(filter.pointPixelScale), c = SCStreamConfiguration()
        c.width = Int((filter.contentRect.width * scale).rounded())
        c.height = Int((filter.contentRect.height * scale).rounded())
        c.showsCursor = false
        c.ignoreShadowsSingleWindow = !shadow
        c.captureResolution = .best
        c.colorSpaceName = CGColorSpace.sRGB
        return Shot(image: try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: c), scale: scale)
    }
}
