import AVFoundation
@preconcurrency import ScreenCaptureKit

public struct RecordingOptions: Sendable {
    public var pointer, sound, microphone: Bool
    public init(pointer: Bool, sound: Bool, microphone: Bool) {
        self.pointer = pointer
        self.sound = sound
        self.microphone = microphone
    }
}

/// Records a part of one screen to a film. Snap's own windows are left out.
@available(macOS 15.0, *)
@MainActor public final class Recorder: NSObject {
    public let file: URL
    /// Called once, when the film is complete or has failed: with nil for a good film. A film that was cut short can still be good.
    public var ended: (Error?) -> Void = { _ in }
    private var stream: SCStream?
    private var over = false

    public init(file: URL) { self.file = file }

    /// `area` is in points from the screen's top left.
    public func start(display id: CGDirectDisplayID, area: CGRect, options: RecordingOptions) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == id }) else { throw SnapError("That screen is no longer connected.") }
        let filter = SCContentFilter(display: display, excludingApplications: content.applications.filter { $0.processID == getpid() }, exceptingWindows: [])
        let size = Selection.video(area, scale: Double(filter.pointPixelScale)), c = SCStreamConfiguration()
        c.sourceRect = size.source
        c.width = size.width
        c.height = size.height
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        c.showsCursor = options.pointer
        c.capturesAudio = options.sound
        c.excludesCurrentProcessAudio = true
        c.captureMicrophone = options.microphone
        c.colorSpaceName = CGColorSpace.sRGB
        let film = SCRecordingOutputConfiguration()
        film.outputURL = file
        film.outputFileType = .mp4
        // H.264 opens everywhere but ends at 4096 pixels
        film.videoCodecType = max(size.width, size.height) > 4096 ? .hevc : .h264
        if #available(macOS 27.0, *), options.sound, options.microphone { film.mixesAudioWithMicrophone = true }
        let stream = SCStream(filter: filter, configuration: c, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: film, delegate: self))
        do { try await stream.startCapture() } catch {
            over = true
            throw error
        }
        self.stream = stream
    }

    public func stop() async {
        guard let stream, !over else { return }
        do { try await stream.stopCapture() } catch { return finish(error) }
        // macOS reports when the film is closed; should it never do so, Snap must not wait for ever
        Task {
            try? await Task.sleep(for: .seconds(20))
            finish(SnapError("macOS did not finish the film."))
        }
    }

    /// Whether the file holds a film that plays.
    public static func plays(_ file: URL) async -> Bool {
        guard let (playable, length) = try? await AVURLAsset(url: file).load(.isPlayable, .duration) else { return false }
        return playable && length.seconds > 0
    }

    private func finish(_ error: Error?) {
        guard !over else { return }
        over = true
        stream = nil
        ended(error)
    }
}

@available(macOS 15.0, *)
extension Recorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated public func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { Task { @MainActor in finish(nil) } }
    nonisolated public func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) { Task { @MainActor in finish(error) } }
    nonisolated public func stream(_ stream: SCStream, didStopWithError error: Error) {
        // The film usually closes itself just after this, and is then good up to here
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            finish(error)
        }
    }
}
