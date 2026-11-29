import XCTest
@preconcurrency import AVFoundation
@testable import RecodileCore

final class AudioBufferSampleTests: XCTestCase {
    private func pcm(interleaved: Bool, frames: AVAudioFrameCount = 480) throws -> AVAudioPCMBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                               channels: 2, interleaved: interleaved))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for audio in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            let data = try XCTUnwrap(audio.mData).assumingMemoryBound(to: Float.self)
            for i in 0..<(Int(audio.mDataByteSize) / MemoryLayout<Float>.size) { data[i] = 0.25 }
        }
        return buffer
    }

    func testCopiesBorrowedInterleavedAndPlanarBuffersBeforeCallbackReturns() throws {
        for interleaved in [true, false] {
            let pcm = try pcm(interleaved: interleaved)
            let bridge = try AudioBufferSample(format: pcm.format.streamDescription.pointee)
            let time = CMTime(value: 480_123, timescale: 48_000)
            let sample = try XCTUnwrap(bridge.copy(pcm.audioBufferList, at: time))
            XCTAssertTrue(CMSampleBufferDataIsReady(sample))
            XCTAssertEqual(sample.numSamples, 480)
            XCTAssertEqual(sample.presentationTimeStamp, time)
            XCTAssertEqual(sample.duration.seconds, 0.01, accuracy: 0.000001)
            for buffer in UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList) {
                memset(buffer.mData, 0, Int(buffer.mDataByteSize))
            }
            let block = try XCTUnwrap(sample.dataBuffer)
            var copied = [Float](repeating: 0, count: 960)
            let status = copied.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
            }
            XCTAssertEqual(status, kCMBlockBufferNoErr)
            XCTAssertTrue(copied.allSatisfy { $0 == 0.25 }, "The sample must own the data after Core Audio reuses its IO buffers.")
        }
    }

    func testEmptyBuffersAreIgnoredAndFormatChangesAreRejected() throws {
        let pcm = try pcm(interleaved: true)
        let bridge = try AudioBufferSample(format: pcm.format.streamDescription.pointee)
        pcm.frameLength = 0
        XCTAssertNil(try bridge.copy(pcm.audioBufferList, at: .zero))
        let planar = try self.pcm(interleaved: false)
        XCTAssertThrowsError(try bridge.copy(planar.audioBufferList, at: .zero))
        XCTAssertThrowsError(try AudioBufferSample(format: AudioStreamBasicDescription()))
    }

    func testTapSamplesEncodeIntoDecodableIndependentAudio() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        let pcm = try pcm(interleaved: false)
        let bridge = try AudioBufferSample(format: pcm.format.streamDescription.pointee)
        let writer = AudioSampleWriter(url: url)
        for i in 0..<25 {
            let time = CMTime(value: 480_000 + Int64(i) * 480, timescale: 48_000)
            let sample = try XCTUnwrap(bridge.copy(pcm.audioBufferList, at: time))
            writer.sampleQueue.sync { writer.append(sample, hostTime: time.seconds) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let firstTime = try await writer.finish()
        XCTAssertEqual(firstTime, 10)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(duration, 0.25, accuracy: 0.03)
        let source = TimelineSource(kind: .systemAudio, filename: url.lastPathComponent, duration: duration)
        let waveform = try await AudioWaveform.load(url: url, source: source, bins: 10)
        XCTAssertGreaterThan(waveform.peaks.max() ?? 0, 0.1)
    }
}
