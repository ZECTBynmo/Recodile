@preconcurrency import AVFoundation
import AppKit

public struct EditSettings: Sendable {
    public var backdrop: Backdrop = .none
    public var frameStyle: VideoFrameStyle = .legacy
    public var wallpaperFilename: String?
    public var showCamera = true
    public var trimStart: Double = 0
    public var trimEnd: Double

    public init(duration: Double) { trimEnd = duration }
    public func timeRange(duration: Double) throws -> CMTimeRange {
        guard duration.isFinite, duration > 0,
              trimStart.isFinite, trimEnd.isFinite,
              trimStart >= 0, trimEnd <= duration + 0.05, trimEnd - trimStart >= 0.1
        else { throw MediaError.invalidTrim }
        return CMTimeRange(start: CMTime(seconds: trimStart, preferredTimescale: 600),
                           end: CMTime(seconds: min(duration, trimEnd), preferredTimescale: 600))
    }
}

public enum ExportSize: String, CaseIterable, Identifiable {
    case original = "Original", hd = "1080p"
    public var id: Self { self }
    public var preset: String {
        self == .original ? AVAssetExportPresetHighestQuality : AVAssetExportPreset1920x1080
    }
}

public enum MediaError: LocalizedError {
    case noVideo, invalidTrim, exportUnavailable, missingFrames, captureFailed(String)
    public var errorDescription: String? {
        switch self {
        case .noVideo: "This recording doesn’t contain a playable video track."
        case .invalidTrim: "Choose a trim range of at least 0.1 seconds within the recording."
        case .exportUnavailable: "This recording can’t be exported with the selected settings."
        case .missingFrames: "No video frames were recorded. Try recording for a little longer."
        case .captureFailed(let reason): reason
        }
    }
}

public struct PreparedVideo {
    public let asset: AVComposition
    public let videoComposition: AVVideoComposition
    public let duration: Double
    public var audioMix: AVAudioMix? = nil

    public func playerItem() -> AVPlayerItem {
        let item = AVPlayerItem(asset: asset)
        item.videoComposition = videoComposition
        item.audioMix = audioMix
        return item
    }
}

/// Preview and export use the same composition, including camera placement and framing.
@MainActor
public enum VideoEditor {
    public static func prepare(recording: Recording, settings: EditSettings) async throws -> PreparedVideo {
        var project = try await TimelineMedia.initialProject(for: recording)
        project.backdrop = settings.backdrop
        project.frameStyle = settings.frameStyle
        project.wallpaperFilename = settings.wallpaperFilename
        project.showCamera = settings.showCamera
        return try await TimelineComposer.prepare(recording: recording, project: project)
    }
}

@MainActor
public final class VideoExporter {
    private var session: AVAssetExportSession?
    public init() {}
    public var progress: Float { session?.progress ?? 0 }
    public func cancel() { session?.cancelExport() }

    public func export(_ video: PreparedVideo, settings: EditSettings, size: ExportSize, to destination: URL) async throws {
        guard session == nil,
              let export = AVAssetExportSession(asset: video.asset, presetName: size.preset)
        else { throw MediaError.exportUnavailable }
        let range = try settings.timeRange(duration: video.duration)
        // Render beside the destination, then atomically install it. An unsuccessful export
        // must never delete a file the user already had at that path.
        let temporary = destination.deletingLastPathComponent()
            .appendingPathComponent(".recodile-\(UUID().uuidString).mp4")
        session = export
        defer {
            session = nil
            try? FileManager.default.removeItem(at: temporary)
        }
        export.videoComposition = video.videoComposition
        export.audioMix = video.audioMix
        export.timeRange = range
        export.shouldOptimizeForNetworkUse = true
        try await export.export(to: temporary, as: .mp4)
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: destination)
        }
    }
}
