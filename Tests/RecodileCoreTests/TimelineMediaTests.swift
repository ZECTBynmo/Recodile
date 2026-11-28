import XCTest
@preconcurrency import AVFoundation
import AppKit
@testable import RecodileCore

@MainActor
final class TimelineMediaTests: XCTestCase {
    private func fixture() throws -> Recording {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RecodileTimeline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["screen.mp4", "camera.mov"] {
            try FileManager.default.copyItem(at: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")),
                                            to: root.appendingPathComponent(name))
        }
        return Recording(title: "Timeline test", duration: 2, width: 640, height: 360, directory: root)
    }

    private func tone(_ url: URL, frequency: Double, duration: Double = 2) throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(duration * 48000)))
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<Int(buffer.frameLength) { buffer.floatChannelData![0][i] = Float(sin(Double(i) / 48000 * frequency * .pi * 2) * 0.4) }
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        try file.write(from: buffer)
    }

    private func rms(_ url: URL, start: Double, end: Double) async throws -> Double {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false])
        reader.add(output); XCTAssertTrue(reader.startReading())
        var square = 0.0, count = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let block = sample.dataBuffer, let format = sample.formatDescription,
                  let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { continue }
            var values = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = values.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            let channels = Int(asbd.mChannelsPerFrame)
            for i in 0..<(values.count / channels) {
                let time = sample.presentationTimeStamp.seconds + Double(i) / asbd.mSampleRate
                if time >= start && time < end {
                    square += Double(values[i * channels] * values[i * channels]); count += 1
                }
            }
        }
        XCTAssertEqual(reader.status, .completed)
        return count == 0 ? 0 : sqrt(square / Double(count))
    }

    func testIndependentSourcesOffsetsAndWaveforms() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        try tone(take.directory.appendingPathComponent("mic.caf"), frequency: 880)
        try tone(take.directory.appendingPathComponent("system.caf"), frequency: 220)
        take.audioSources = [RecordedAudio(kind: .microphone, filename: "mic.caf", offset: 0.25),
                             RecordedAudio(kind: .systemAudio, filename: "system.caf", offset: -0.2)]
        let p = try await TimelineMedia.initialProject(for: take)
        XCTAssertEqual(p.tracks.count, 3)
        XCTAssertEqual(p.tracks[1].clips[0].start, 0.25, accuracy: 0.001)
        XCTAssertEqual(p.tracks[2].clips[0].sourceStart, 0.2, accuracy: 0.001)
        XCTAssertFalse(p.sources.contains { $0.kind == .embeddedAudio })
        let waveform = try await AudioWaveform.load(url: take.directory.appendingPathComponent("mic.caf"), source: p.sources[1], bins: 100)
        XCTAssertEqual(waveform.peaks.count, 100)
        XCTAssertGreaterThan(waveform.peaks[50], 0.35)
        XCTAssertLessThan(waveform.peaks[50], 0.45)
    }

    func testMovedMutedAudioGainAndFadeAreRenderedIntoExport() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        try tone(take.directory.appendingPathComponent("mic.caf"), frequency: 880)
        try tone(take.directory.appendingPathComponent("system.caf"), frequency: 220)
        take.audioSources = [RecordedAudio(kind: .microphone, filename: "mic.caf", offset: 0),
                             RecordedAudio(kind: .systemAudio, filename: "system.caf", offset: 0)]
        var p = try await TimelineMedia.initialProject(for: take)
        p.tracks[1].clips[0].start = 1
        p.tracks[1].clips[0].duration = 0.5
        p.tracks[1].clips[0].volume = 0.5
        p.tracks[1].clips[0].fadeIn = 0.1
        p.tracks[1].clips[0].fadeOut = 0.1
        p.tracks[1].volume = 0.4
        p.tracks[2].isMuted = true
        let prepared = try await TimelineComposer.prepare(recording: take, project: p)
        XCTAssertNotNil(prepared.playerItem().audioMix)
        let url = take.directory.appendingPathComponent("edited.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: url)
        let silence = try await rms(url, start: 0.2, end: 0.4)
        let middle = try await rms(url, start: 1.15, end: 1.3)
        let fade = try await rms(url, start: 1.005, end: 1.025)
        let tail = try await rms(url, start: 1.7, end: 1.9)
        XCTAssertLessThan(silence, 0.002)
        XCTAssertGreaterThan(middle, 0.03); XCTAssertLessThan(middle, 0.08)
        XCTAssertLessThan(fade, middle * 0.5)
        XCTAssertLessThan(tail, 0.002)
    }

    func testVideoGapRendersBackgroundAndKeepsDuration() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        var p = try await TimelineMedia.initialProject(for: take)
        let rightID = try XCTUnwrap(p.split(at: 1, clipID: p.tracks[0].clips[0].id))
        var right = try XCTUnwrap(p.clip(rightID)); right.start = 1.5; try p.update(right)
        p.backdrop = .paper
        let prepared = try await TimelineComposer.prepare(recording: take, project: p)
        let url = take.directory.appendingPathComponent("gap.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: url)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 2.5, accuracy: 0.04)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: 1.25, preferredTimescale: 600)).image
        let bitmap = NSBitmapImageRep(cgImage: image)
        let center = try XCTUnwrap(bitmap.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(center.redComponent, Backdrop.paper.color.redComponent, accuracy: 0.06)
        XCTAssertEqual(center.greenComponent, Backdrop.paper.color.greenComponent, accuracy: 0.06)
    }

    func testImportedAudioTailAndBoostedSoloTrackAreExported() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        try tone(take.directory.appendingPathComponent("music.caf"), frequency: 440)
        var p = try await TimelineMedia.initialProject(for: take)
        try await TimelineMedia.appendAudio(filename: "music.caf", directory: take.directory, name: "Music", at: 1, to: &p)
        let index = p.tracks.count - 1
        p.tracks[index].isSolo = true
        p.tracks[index].volume = 1.5
        p.tracks[index].clips[0].volume = 1.5
        let prepared = try await TimelineComposer.prepare(recording: take, project: p)
        let url = take.directory.appendingPathComponent("tail.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: url)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, 3, accuracy: 0.04)
        let silence = try await rms(url, start: 0.2, end: 0.4)
        let tail = try await rms(url, start: 2.2, end: 2.4)
        XCTAssertLessThan(silence, 0.002)
        XCTAssertEqual(tail, 0.4 / sqrt(2) * 2.25, accuracy: 0.06)
    }

    func testCameraMappingFollowsRippleCutAndLegacyAudioRemainsEditable() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        take.cameraOffset = 0.5
        var p = try await TimelineMedia.initialProject(for: take)
        XCTAssertEqual(p.tracks.count, 2)
        XCTAssertEqual(p.sources[1].kind, .embeddedAudio)
        try p.rippleCut(from: 0.75, to: 1.25)
        let prepared = try await TimelineComposer.prepare(recording: take, project: p)
        XCTAssertEqual(prepared.duration, 1.5, accuracy: 0.01)
        let tracks = try await prepared.asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 2)
        let segments = try XCTUnwrap(tracks.last).segments.filter { !$0.isEmpty }
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].timeMapping.target.start.seconds, 0.5, accuracy: 0.001)
        XCTAssertEqual(segments[1].timeMapping.target.start.seconds, 0.75, accuracy: 0.001)
        XCTAssertEqual(segments[1].timeMapping.source.start.seconds, 0.75, accuracy: 0.001)
    }
}
