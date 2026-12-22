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
    let run = RecordingRun()
    private var stream: SCStream?

    public init(file: URL) {
        self.file = file
        super.init()
        run.ended = { [weak self] error in
            self?.release(stop: error != nil)
            self?.ended(error)
        }
    }

    /// After an error the screen may still be looked at; that must not go on.
    private func release(stop: Bool) {
        if stop, let stream { Task { try? await stream.stopCapture() } }
        stream = nil
    }

    /// `area` is in points from the screen's top left. Returns when the film is being written.
    public func start(display id: CGDirectDisplayID, area: CGRect, options: RecordingOptions) async throws {
        do { try await run.start { [self] in try await begin(id, area, options) } } catch {
            release(stop: true)
            throw error
        }
    }

    private func begin(_ id: CGDirectDisplayID, _ area: CGRect, _ options: RecordingOptions) async throws {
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
        guard !run.isOver else { return }
        let stream = SCStream(filter: filter, configuration: c, delegate: self)
        try stream.addRecordingOutput(SCRecordingOutput(configuration: film, delegate: self))
        self.stream = stream
        try await stream.startCapture()
        // Too late: the recording was given up
        if run.isOver { try? await stream.stopCapture() }
    }

    public func stop() {
        guard let stream else { return }
        run.stop { try await stream.stopCapture() }
    }

    /// Whether the file holds a film that plays.
    public static func plays(_ file: URL) async -> Bool {
        guard let (playable, length) = try? await AVURLAsset(url: file).load(.isPlayable, .duration) else { return false }
        return playable && length.seconds > 0
    }
}

@available(macOS 15.0, *)
extension Recorder: SCStreamDelegate, SCRecordingOutputDelegate {
    nonisolated public func recordingOutputDidStartRecording(_ output: SCRecordingOutput) { Task { @MainActor in run.began() } }
    nonisolated public func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { Task { @MainActor in run.finished(nil) } }
    nonisolated public func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) { Task { @MainActor in run.finished(error) } }
    nonisolated public func stream(_ stream: SCStream, didStopWithError error: Error) {
        // The film usually closes itself just after this, and is then good up to here
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            run.finished(error)
        }
    }
}
