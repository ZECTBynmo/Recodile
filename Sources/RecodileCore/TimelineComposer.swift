@preconcurrency import AVFoundation
import AppKit

@MainActor
public enum TimelineComposer {
    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60000) }
    private static func range(_ start: Double, _ duration: Double) -> CMTimeRange {
        CMTimeRange(start: time(start), duration: time(duration))
    }

    public static func prepare(recording: Recording, project: TimelineProject) async throws -> PreparedVideo {
        try project.validate()
        guard project.recordingID == recording.id else { throw TimelineError.wrongRecording }
        var assets: [String: AVURLAsset] = [:]
        var media: [UUID: AVAssetTrack] = [:]
        let used = Set(project.tracks.flatMap(\.clips).map(\.sourceID))
        for source in project.sources where used.contains(source.id) {
            let asset = assets[source.filename] ?? AVURLAsset(url: recording.directory.appendingPathComponent(source.filename))
            assets[source.filename] = asset
            let tracks = try await asset.loadTracks(withMediaType: source.kind == .screen ? .video : .audio)
            guard tracks.indices.contains(source.trackIndex) else { throw TimelineError.missingSource }
            let track = tracks[source.trackIndex]
            let available = try await track.load(.timeRange)
            for clip in project.tracks.flatMap(\.clips) where clip.sourceID == source.id {
                guard clip.sourceStart >= available.start.seconds - 0.002,
                      clip.sourceStart + clip.duration <= available.end.seconds + 0.002 else { throw TimelineError.invalidClip }
            }
            media[source.id] = track
        }
        guard let videoLane = project.tracks.first(where: { $0.kind == .video }),
              let firstClip = videoLane.clips.first, let sourceVideo = media[firstClip.sourceID] else { throw MediaError.noVideo }
        let transform = try await sourceVideo.load(.preferredTransform)
        let naturalSize = try await sourceVideo.load(.naturalSize)
        let bounds = CGRect(origin: .zero, size: naturalSize).applying(transform)
        let contentSize = CGSize(width: abs(bounds.width), height: abs(bounds.height))
        let padding = project.frameStyle.inset(for: contentSize, backdrop: project.backdrop)
        let renderSize = CGSize(width: ceil((contentSize.width + padding * 2) / 2) * 2,
                                height: ceil((contentSize.height + padding * 2) / 2) * 2)
        let scene = try FrameScene(size: renderSize, contentSize: contentSize, project: project, directory: recording.directory)
        let composition = AVMutableComposition()
        guard let screen = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw MediaError.noVideo }
        for clip in videoLane.clips.sorted(by: { $0.start < $1.start }) {
            guard let track = media[clip.sourceID] else { throw TimelineError.missingSource }
            try screen.insertTimeRange(range(clip.sourceStart, clip.duration), of: track, at: time(clip.start))
        }
        var audioParameters: [AVMutableAudioMixInputParameters] = []
        for lane in project.tracks where lane.kind == .audio {
            for clip in lane.clips {
                guard let source = media[clip.sourceID],
                      let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                else { throw TimelineError.missingSource }
                try track.insertTimeRange(range(clip.sourceStart, clip.duration), of: source, at: time(clip.start))
                let parameters = AVMutableAudioMixInputParameters(track: track)
                let volume = project.audible(lane) ? Float(lane.volume * clip.volume) : 0
                parameters.setVolume(0, at: .zero)
                let points = clip.envelope
                for index in 1..<points.count {
                    let a = points[index - 1], b = points[index]
                    parameters.setVolumeRamp(fromStartVolume: volume * Float(a.level), toEndVolume: volume * Float(b.level),
                                             timeRange: range(clip.start + a.time, b.time - a.time))
                }
                parameters.setVolume(0, at: time(clip.end))
                audioParameters.append(parameters)
            }
        }

        var cameraTrack: AVMutableCompositionTrack?
        var cameraLayer: FrameLayer?
        var cameraRanges: [(Double, Double)] = []
        if project.showCamera, let url = recording.cameraURL, let offset = recording.cameraOffset {
            let asset = AVURLAsset(url: url)
            guard let camera = try await asset.loadTracks(withMediaType: .video).first else { throw TimelineError.missingSource }
            let available = try await camera.load(.timeRange)
            let size = try await camera.load(.naturalSize)
            let preferred = try await camera.load(.preferredTransform)
            let cameraBounds = CGRect(origin: .zero, size: size).applying(preferred)
            let scale = min(contentSize.width * 0.24 / abs(cameraBounds.width), contentSize.height * 0.30 / abs(cameraBounds.height))
            let margin = max(16, contentSize.width * 0.025)
            let cameraTransform = preferred.concatenating(CGAffineTransform(translationX: -cameraBounds.minX, y: -cameraBounds.minY))
                .concatenating(CGAffineTransform(scaleX: scale, y: scale))
                .concatenating(CGAffineTransform(translationX: padding + contentSize.width - abs(cameraBounds.width) * scale - margin,
                                               y: padding + contentSize.height - abs(cameraBounds.height) * scale - margin))
            cameraTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
            guard let cameraTrack else { throw MediaError.noVideo }
            cameraLayer = try FrameLayer(trackID: cameraTrack.trackID, sourceSize: size, transform: cameraTransform, scene: scene)
            for clip in videoLane.clips.sorted(by: { $0.start < $1.start }) {
                let originalStart = max(clip.sourceStart, offset + available.start.seconds)
                let originalEnd = min(clip.sourceStart + clip.duration, offset + available.end.seconds)
                guard originalEnd > originalStart else { continue }
                let destination = clip.start + originalStart - clip.sourceStart
                try cameraTrack.insertTimeRange(range(originalStart - offset, originalEnd - originalStart), of: camera, at: time(destination))
                cameraRanges.append((destination, destination + originalEnd - originalStart))
            }
        }

        let duration = project.duration
        if composition.duration.seconds < duration {
            composition.insertEmptyTimeRange(range(composition.duration.seconds, duration - composition.duration.seconds))
        }
        let boundaries = Set([0, duration] + videoLane.clips.flatMap { [$0.start, $0.end] } + cameraRanges.flatMap { [$0.0, $0.1] }).sorted()
        let screenLayer = try FrameLayer(trackID: screen.trackID, sourceSize: naturalSize,
            transform: transform.concatenating(CGAffineTransform(translationX: padding - bounds.minX, y: padding - bounds.minY)), scene: scene)
        var instructions: [AVVideoCompositionInstructionProtocol] = []
        for index in 0..<(boundaries.count - 1) {
            let start = boundaries[index], end = boundaries[index + 1], midpoint = (start + end) / 2
            guard end - start >= 1.0 / 60000 else { continue }
            var layers: [FrameLayer] = []
            if videoLane.clips.contains(where: { $0.start <= midpoint && $0.end > midpoint }) { layers.append(screenLayer) }
            if let cameraLayer, cameraRanges.contains(where: { $0.0 <= midpoint && $0.1 > midpoint }) { layers.append(cameraLayer) }
            if scene.styled {
                instructions.append(FrameInstruction(range: range(start, end - start), scene: scene, layers: layers))
            } else {
                // Keep the native color pipeline and cheap passthrough when no
                // framing is requested, including legacy untagged source files.
                let instruction = AVMutableVideoCompositionInstruction()
                instruction.timeRange = range(start, end - start)
                instruction.backgroundColor = Backdrop.none.cgColor
                instruction.layerInstructions = layers.reversed().compactMap { layer in
                    guard let track = composition.track(withTrackID: layer.trackID) else { return nil }
                    let native = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
                    native.setTransform(layer.sourceTransform, at: .zero)
                    return native
                }
                instructions.append(instruction)
            }
        }
        let videoComposition = AVMutableVideoComposition()
        videoComposition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        if scene.styled {
            // Artwork and CI output use sRGB. Tag both input conversion and output
            // explicitly so player/image generation and H.264 export agree on colors.
            videoComposition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
            videoComposition.colorTransferFunction = AVVideoTransferFunction_IEC_sRGB
            videoComposition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
            videoComposition.customVideoCompositorClass = AppearanceCompositor.self
        }
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: Int32(max(1, min(120, recording.frameRate))))
        videoComposition.instructions = instructions
        let mix = AVMutableAudioMix()
        mix.inputParameters = audioParameters
        return PreparedVideo(asset: composition, videoComposition: videoComposition, duration: duration, audioMix: mix)
    }
}
