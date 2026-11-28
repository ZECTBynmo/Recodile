import XCTest
import AVFoundation
import AppKit
@testable import RecodileCore

@MainActor
final class VideoEditorTests: XCTestCase {
    private func fixture() throws -> Recording {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RecodileTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["screen.mp4", "camera.mov"] {
            let source = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
            try FileManager.default.copyItem(at: source, to: root.appendingPathComponent(name))
        }
        return Recording(title: "Test recording", duration: 2, width: 640, height: 360,
                         cameraOffset: -0.25, directory: root)
    }

    func testRecordPreviewExportPreservesAudioAndTrim() async throws {
        let recording = try fixture()
        defer { try? FileManager.default.removeItem(at: recording.directory) }
        var settings = EditSettings(duration: 2)
        settings.trimStart = 0.25
        settings.trimEnd = 1.5
        settings.backdrop = .lavender
        let prepared = try await VideoEditor.prepare(recording: recording, settings: settings)
        XCTAssertNotNil(prepared.playerItem().videoComposition)
        let destination = recording.directory.appendingPathComponent("export.mp4")
        try await VideoExporter().export(prepared, settings: settings, size: .original, to: destination)
        let exported = AVURLAsset(url: destination)
        let duration = try await exported.load(.duration).seconds
        XCTAssertEqual(duration, 1.25, accuracy: 0.06)
        let audio = try await exported.loadTracks(withMediaType: .audio)
        let tracks = try await exported.loadTracks(withMediaType: .video)
        XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(tracks.count, 1)
        let size = try await XCTUnwrap(tracks.first).load(.naturalSize)
        XCTAssertEqual(size, prepared.videoComposition.renderSize)
        let generator = AVAssetImageGenerator(asset: exported)
        let image = try await generator.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
        let bitmap = NSBitmapImageRep(cgImage: image)
        let corner = try XCTUnwrap(bitmap.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(corner.redComponent, Backdrop.lavender.color.redComponent, accuracy: 0.08)
        // Camera is green and placed at bottom-right in both preview and export.
        let camera = try XCTUnwrap(bitmap.colorAt(x: Int(size.width * 0.85), y: Int(size.height * 0.80))?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(camera.greenComponent, camera.redComponent + 0.25)
    }

    func testCameraCanBeRemovedAndPositiveOffsetIsRetained() async throws {
        var recording = try fixture()
        defer { try? FileManager.default.removeItem(at: recording.directory) }
        recording.cameraOffset = 0.5
        var settings = EditSettings(duration: 2)
        let visible = try await VideoEditor.prepare(recording: recording, settings: settings)
        let videoTracks = try await visible.asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 2)
        let cameraTrack = try XCTUnwrap(videoTracks.last)
        let firstMediaSegment = try XCTUnwrap(cameraTrack.segments.first { !$0.isEmpty })
        XCTAssertEqual(firstMediaSegment.timeMapping.target.start.seconds, 0.5, accuracy: 0.01)
        settings.showCamera = false
        let hidden = try await VideoEditor.prepare(recording: recording, settings: settings)
        let hiddenTracks = try await hidden.asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(hiddenTracks.count, 1)
        XCTAssertEqual(hidden.videoComposition.renderSize, CGSize(width: 640, height: 360))
    }

    func testFailedExportDoesNotReplaceExistingFileAndRetryWorks() async throws {
        let recording = try fixture()
        defer { try? FileManager.default.removeItem(at: recording.directory) }
        var settings = EditSettings(duration: 2)
        let prepared = try await VideoEditor.prepare(recording: recording, settings: settings)
        let destination = recording.directory.appendingPathComponent("existing.mp4")
        let original = Data("Keep this existing file".utf8)
        try original.write(to: destination)
        let exporter = VideoExporter()
        settings.trimEnd = 100
        do {
            try await exporter.export(prepared, settings: settings, size: .hd, to: destination)
            XCTFail("Invalid trim must fail")
        } catch { XCTAssertEqual(try Data(contentsOf: destination), original) }
        settings.trimEnd = 2
        try await exporter.export(prepared, settings: settings, size: .hd, to: destination)
        XCTAssertGreaterThan(try Data(contentsOf: destination).count, original.count)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: recording.directory.path).filter { $0.hasPrefix(".recodile-") }
        XCTAssertTrue(leftovers.isEmpty)
    }
}
