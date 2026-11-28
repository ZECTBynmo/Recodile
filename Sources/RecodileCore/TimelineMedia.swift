@preconcurrency import AVFoundation
import Foundation

public enum TimelineMedia {
    public static func initialProject(for recording: Recording) async throws -> TimelineProject {
        let asset = AVURLAsset(url: recording.screenURL)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaError.noVideo }
        let range = try await video.load(.timeRange)
        let source = TimelineSource(kind: .screen, filename: "screen.mp4", availableStart: range.start.seconds,
                                    duration: range.duration.seconds)
        let clip = TimelineClip(sourceID: source.id, start: range.start.seconds,
                                sourceStart: range.start.seconds, duration: range.duration.seconds)
        var project = TimelineProject(recordingID: recording.id, sources: [source],
                                      tracks: [TimelineTrack(name: "Screen", kind: .video, clips: [clip])])
        if let audioSources = recording.audioSources {
            for audio in audioSources {
                try await appendAudio(filename: audio.filename, directory: recording.directory, kind: audio.kind,
                                      at: audio.offset, limit: clip.end, to: &project)
            }
        } else {
            try await appendAudio(filename: "screen.mp4", directory: recording.directory, kind: .embeddedAudio,
                                  at: 0, limit: clip.end, to: &project)
        }
        try project.validate()
        return project
    }

    public static func appendAudio(filename: String, directory: URL, kind: TimelineSource.Kind = .importedAudio,
                                   name: String? = nil, at offset: Double, limit: Double? = nil,
                                   to project: inout TimelineProject) async throws {
        guard filename == URL(fileURLWithPath: filename).lastPathComponent else { throw TimelineError.missingSource }
        let asset = AVURLAsset(url: directory.appendingPathComponent(filename))
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        if tracks.isEmpty && kind == .importedAudio { throw TimelineError.missingSource }
        for (index, track) in tracks.enumerated() {
            let range = try await track.load(.timeRange)
            let rawSourceStart = max(range.start.seconds, -offset)
            let sourceStart = rawSourceStart == 0 ? 0.0 : rawSourceStart
            let start = max(0, offset + range.start.seconds)
            let usable = min(range.end.seconds - sourceStart, (limit ?? .greatestFiniteMagnitude) - start)
            guard usable >= 1.0 / 600 else { continue }
            let source = TimelineSource(kind: kind, filename: filename, trackIndex: index,
                                        availableStart: range.start.seconds, duration: range.duration.seconds)
            let clip = TimelineClip(sourceID: source.id, start: start, sourceStart: sourceStart, duration: usable)
            let title = (name ?? kind.label) + (tracks.count > 1 ? " \(index + 1)" : "")
            project.sources.append(source)
            project.tracks.append(TimelineTrack(name: title, kind: .audio, clips: [clip]))
        }
    }
}

public struct AudioWaveform: Sendable {
    public let peaks: [Float]

    public static func load(url: URL, source: TimelineSource, bins: Int = 800) async throws -> AudioWaveform {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.indices.contains(source.trackIndex) else { throw TimelineError.missingSource }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[source.trackIndex], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TimelineError.missingSource }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? TimelineError.missingSource }
        var peaks = [Float](repeating: 0, count: max(1, bins))
        while let sample = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }
            guard let block = CMSampleBufferGetDataBuffer(sample), let format = sample.formatDescription,
                  let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
            let channels = max(1, Int(description.mChannelsPerFrame))
            let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            var values = [Float](repeating: 0, count: count)
            let status = values.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { continue }
            let start = sample.presentationTimeStamp.seconds - source.availableStart
            for frame in 0..<(count / channels) {
                let time = start + Double(frame) / description.mSampleRate
                let bin = min(peaks.count - 1, max(0, Int(time / source.duration * Double(peaks.count))))
                for channel in 0..<channels {
                    let value = abs(values[frame * channels + channel])
                    if value.isFinite { peaks[bin] = max(peaks[bin], min(1, value)) }
                }
            }
        }
        guard reader.status == .completed else { throw reader.error ?? TimelineError.missingSource }
        return AudioWaveform(peaks: peaks)
    }
}
