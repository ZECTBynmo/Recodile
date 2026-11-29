import XCTest
@preconcurrency import AVFoundation
@testable import RecodileCore

final class ScreenSampleWriterTests: XCTestCase {
    private func sample(time: Double) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
        let pixelBuffer = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        memset(CVPixelBufferGetBaseAddress(pixelBuffer), 160, CVPixelBufferGetDataSize(pixelBuffer))
        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescriptionOut: &format), noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer, formatDescription: try XCTUnwrap(format), sampleTiming: &timing,
            sampleBufferOut: &sample), noErr)
        return try XCTUnwrap(sample)
    }

    private func verifyVideo(_ url: URL, duration expectedDuration: Double) async throws {
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration).seconds
        XCTAssertEqual(duration, expectedDuration, accuracy: 0.04)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        while let sample = output.copyNextSampleBuffer() {
            XCTAssertNotNil(sample.imageBuffer)
            frames += 1
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(frames, 0)
        let generator = AVAssetImageGenerator(asset: asset)
        _ = try await generator.image(at: CMTime(seconds: max(0, expectedDuration - 0.05), preferredTimescale: 600))
    }

    func testStaticScreenExtendsLastFrameToClosureAndDecodes() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = ScreenSampleWriter(url: url, width: 64, height: 48, frameRate: 30)
        let first = try sample(time: 9000)
        writer.sampleQueue.sync { writer.append(first, hostTime: 100) }
        // No subsequent complete frame is delivered for an unchanged screen.
        let firstTime = try await writer.finish(atHostTime: 102.5)
        XCTAssertEqual(firstTime, 100)
        try await verifyVideo(url, duration: 2.5)
    }

    @MainActor
    func testFramesSurviveCaptureServiceFailureAndReopenInEditor() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try RecordingStore(root: root)
        var take = try store.create(title: "Closed window", frameRate: 30)
        let writer = ScreenSampleWriter(url: take.screenURL, width: 64, height: 48, frameRate: 30)
        for i in 0..<12 {
            let frame = try sample(time: 5000 + Double(i) / 30)
            writer.sampleQueue.sync { writer.append(frame, hostTime: 100 + Double(i) / 30) }
            try await Task.sleep(for: .milliseconds(5))
        }
        let lifecycle = CaptureLifecycle()
        lifecycle.sourceDidClose()
        await lifecycle.stopStream { throw MediaError.captureFailed("Capture service disconnected") }
        _ = try await writer.finish(atHostTime: 100.4)
        try await verifyVideo(take.screenURL, duration: 0.4)
        take.duration = 0.4; take.width = 64; take.height = 48; take.audioSources = []
        try store.save(take)
        let restored = try XCTUnwrap(store.load().first)
        let project = try await TimelineMedia.initialProject(for: restored)
        XCTAssertEqual(project.tracks.count, 1)
        XCTAssertEqual(project.duration, 0.4, accuracy: 0.04)
        let prepared = try await TimelineComposer.prepare(recording: restored, project: project)
        let destination = take.directory.appendingPathComponent("export.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: project.duration), size: .original, to: destination)
        try await verifyVideo(destination, duration: 0.4)
    }

    func testEmptyCaptureFailsWithoutPublishingAnEmptyVideo() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        let writer = ScreenSampleWriter(url: url, width: 64, height: 48, frameRate: 30)
        do { _ = try await writer.finish(atHostTime: 100); XCTFail("No frames must fail") }
        catch { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }
    }

    func testImmediateStopAfterQueuedFramesKeepsTheFullDuration() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = ScreenSampleWriter(url: url, width: 64, height: 48, frameRate: 30)
        for i in 0..<60 {
            let frame = try sample(time: 9000 + Double(i) / 30)
            writer.sampleQueue.sync { writer.append(frame, hostTime: 100 + Double(i) / 30) }
        }
        _ = try await writer.finish(atHostTime: 102)
        try await verifyVideo(url, duration: 2)
    }

    func testWriterFailureIsReportedAndNeverLooksSuccessful() async throws {
        let failure = expectation(description: "Writer failure requests automatic stop")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let writer = ScreenSampleWriter(url: root.appendingPathComponent("missing/screen.mp4"), width: 64, height: 48, frameRate: 30) { _ in failure.fulfill() }
        let frame = try sample(time: 9000)
        writer.sampleQueue.sync { writer.append(frame, hostTime: 100) }
        await fulfillment(of: [failure], timeout: 2)
        do { _ = try await writer.finish(atHostTime: 101); XCTFail("Encoder failure must fail") }
        catch { XCTAssertFalse(FileManager.default.fileExists(atPath: root.path)) }
    }
}
