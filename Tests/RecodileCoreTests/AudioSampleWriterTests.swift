import XCTest
@preconcurrency import AVFoundation
@testable import RecodileCore

final class AudioSampleWriterTests: XCTestCase {
    private func sample(rate: Double, channels: Int, time: Double, frequency: Double) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate,
                                               channels: AVAudioChannelCount(channels), interleaved: true))
        var description: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: format.streamDescription,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &description), noErr)
        let frames = Int(rate / 100)
        var values = [Float](repeating: 0, count: frames * channels)
        for i in 0..<frames {
            for channel in 0..<channels { values[i * channels + channel] = Float(sin(Double(i) / rate * frequency * .pi * 2) * 0.2) }
        }
        var block: CMBlockBuffer?
        let byteCount = values.count * MemoryLayout<Float>.size
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
            blockLength: byteCount, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
            offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block), kCMBlockBufferNoErr)
        let buffer = try XCTUnwrap(block)
        _ = values.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: buffer, offsetIntoDestination: 0, dataLength: byteCount) }
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault,
            dataBuffer: buffer, formatDescription: try XCTUnwrap(description), sampleCount: frames,
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 48000), packetDescriptions: nil,
            sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    func testSeparateMicrophoneAndSystemWritersKeepHostOffsetsAndDecode() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let microphone = AudioSampleWriter(url: root.appendingPathComponent("microphone.m4a"))
        let system = AudioSampleWriter(url: root.appendingPathComponent("system.m4a"))
        for i in 0..<50 {
            let time = 9000 + Double(i) * 0.01
            let micSample = try sample(rate: 44100, channels: 1, time: time + 0.012, frequency: 880)
            let systemSample = try sample(rate: 48000, channels: 2, time: time, frequency: 220)
            microphone.sampleQueue.sync { microphone.append(micSample, hostTime: time + 0.012) }
            system.sampleQueue.sync { system.append(systemSample, hostTime: time) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let micTime = try await microphone.finish()
        let systemTime = try await system.finish()
        XCTAssertEqual(try XCTUnwrap(micTime) - XCTUnwrap(systemTime), 0.012, accuracy: 0.0001)
        for filename in ["microphone.m4a", "system.m4a"] {
            let asset = AVURLAsset(url: root.appendingPathComponent(filename))
            let duration = try await asset.load(.duration).seconds
            let tracks = try await asset.loadTracks(withMediaType: .audio)
            XCTAssertEqual(tracks.count, 1)
            XCTAssertEqual(duration, 0.5, accuracy: 0.06)
            let source = TimelineSource(kind: .microphone, filename: filename, duration: duration)
            let waveform = try await AudioWaveform.load(url: root.appendingPathComponent(filename), source: source, bins: 20)
            XCTAssertGreaterThan(waveform.peaks.max() ?? 0, 0.1)
        }
    }

    func testSilentStreamFinalizesWithoutInventingAFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        let writer = AudioSampleWriter(url: url)
        let firstTime = try await writer.finish()
        XCTAssertNil(firstTime)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
