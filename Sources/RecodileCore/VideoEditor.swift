@preconcurrency import AVFoundation
import AppKit

public enum Backdrop: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "None", paper = "Paper", lavender = "Lavender", midnight = "Midnight"
    public var id: Self { self }
    private static let colors: [Backdrop: CGColor] = [
        .none: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
        .paper: CGColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1),
        .lavender: CGColor(srgbRed: 0.79, green: 0.78, blue: 0.94, alpha: 1),
        .midnight: CGColor(srgbRed: 0.10, green: 0.12, blue: 0.19, alpha: 1)
    ]
    public var cgColor: CGColor { Self.colors[self]! }
    public var color: NSColor { NSColor(cgColor: cgColor)! }
}

public struct EditSettings: Sendable {
    public var backdrop: Backdrop = .none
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
        let source = AVURLAsset(url: recording.screenURL)
        let duration = try await source.load(.duration)
        guard let video = try await source.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        let naturalSize = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let contentSize = CGSize(width: abs(bounds.width), height: abs(bounds.height))
        let padding = settings.backdrop == .none ? 0.0 : floor(min(contentSize.width, contentSize.height) * 0.045 / 2) * 2
        let renderSize = CGSize(width: ceil((contentSize.width + padding * 2) / 2) * 2,
                                height: ceil((contentSize.height + padding * 2) / 2) * 2)
        let composition = AVMutableComposition()
        guard let screenTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MediaError.noVideo }
        let fullRange = CMTimeRange(start: .zero, duration: duration)
        try screenTrack.insertTimeRange(fullRange, of: video, at: .zero)
        for audio in try await source.loadTracks(withMediaType: .audio) {
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { continue }
            let range = CMTimeRangeGetIntersection(try await audio.load(.timeRange), otherRange: fullRange)
            if range.duration > .zero { try track.insertTimeRange(range, of: audio, at: range.start) }
        }

        let screenLayer = AVMutableVideoCompositionLayerInstruction(assetTrack: screenTrack)
        screenLayer.setTransform(transform.concatenating(
            CGAffineTransform(translationX: padding - bounds.minX, y: padding - bounds.minY)), at: .zero)
        var layers = [screenLayer]

        if settings.showCamera, let cameraURL = recording.cameraURL, let offset = recording.cameraOffset {
            let cameraAsset = AVURLAsset(url: cameraURL)
            if let camera = try await cameraAsset.loadTracks(withMediaType: .video).first {
                let cameraDuration = try await cameraAsset.load(.duration).seconds
                let sourceStart = max(0, -offset)
                let destinationStart = max(0, offset)
                let usable = min(cameraDuration - sourceStart, duration.seconds - destinationStart)
                if usable > 0,
                   let cameraTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let start = CMTime(seconds: destinationStart, preferredTimescale: 600)
                    try cameraTrack.insertTimeRange(CMTimeRange(
                        start: CMTime(seconds: sourceStart, preferredTimescale: 600),
                        duration: CMTime(seconds: usable, preferredTimescale: 600)), of: camera, at: start)
                    let size = try await camera.load(.naturalSize)
                    let cameraTransform = try await camera.load(.preferredTransform)
                    let cameraBounds = CGRect(origin: .zero, size: size).applying(cameraTransform)
                    let scale = min(contentSize.width * 0.24 / abs(cameraBounds.width),
                                    contentSize.height * 0.30 / abs(cameraBounds.height))
                    let margin = max(16, contentSize.width * 0.025)
                    let x = padding + contentSize.width - abs(cameraBounds.width) * scale - margin
                    let y = padding + contentSize.height - abs(cameraBounds.height) * scale - margin
                    let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: cameraTrack)
                    layer.setTransform(cameraTransform
                        .concatenating(CGAffineTransform(translationX: -cameraBounds.minX, y: -cameraBounds.minY))
                        .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                        .concatenating(CGAffineTransform(translationX: x, y: y)), at: .zero)
                    if destinationStart > 0 { layer.setOpacity(0, at: .zero) }
                    layer.setOpacity(1, at: start)
                    layer.setOpacity(0, at: CMTime(seconds: destinationStart + usable, preferredTimescale: 600))
                    layers.insert(layer, at: 0)
                }
            }
        }

        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = fullRange
        instruction.backgroundColor = settings.backdrop.cgColor
        instruction.layerInstructions = layers
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: Int32(recording.frameRate))
        videoComposition.instructions = [instruction]
        return PreparedVideo(asset: composition, videoComposition: videoComposition, duration: duration.seconds)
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
