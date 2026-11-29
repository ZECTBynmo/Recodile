import XCTest
@preconcurrency import AVFoundation
import AppKit
@testable import RecodileCore

@MainActor
final class AppearanceTests: XCTestCase {
    private func fixture() throws -> Recording {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RecodileAppearance-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["screen.mp4", "camera.mov"] {
            try FileManager.default.copyItem(at: XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")), to: root.appendingPathComponent(name))
        }
        return Recording(title: "Appearance", duration: 2, width: 640, height: 360, directory: root)
    }
    private func frame(_ asset: AVAsset, composition: AVVideoComposition? = nil, time: Double = 0.5) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = composition
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
        return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }
    private func rgb(_ image: CGImage, _ x: Int, _ y: Int) throws -> [Double] {
        let c = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent]
    }
    private func playerFrame(_ player: AVPlayer, output: AVPlayerItemVideoOutput, seconds: Double) async throws -> CGImage {
        let time = CMTime(seconds: seconds, preferredTimescale: 60000)
        let sought = await player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(sought)
        var buffer: CVPixelBuffer?
        for _ in 0..<40 {
            buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
            if buffer != nil { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(player.currentItem?.status, .readyToPlay, "\(String(describing: player.currentItem?.error))")
        let image = CIImage(cvPixelBuffer: try XCTUnwrap(buffer, "No player frame at \(seconds)"),
                            options: [.colorSpace: BackgroundArtwork.colorSpace])
        let context = CIContext(options: [.workingColorSpace: BackgroundArtwork.colorSpace,
                                          .outputColorSpace: BackgroundArtwork.colorSpace])
        return try XCTUnwrap(context.createCGImage(image, from: image.extent))
    }
    private func compare(_ a: CGImage, _ b: CGImage, points: [(Int, Int)], tolerance: Double = 0.07) throws {
        XCTAssertEqual(a.width, b.width); XCTAssertEqual(a.height, b.height)
        for (x, y) in points {
            for (actual, expected) in zip(try rgb(a, x, y), try rgb(b, x, y)) {
                XCTAssertEqual(actual, expected, accuracy: tolerance, "Pixel \(x),\(y)")
            }
        }
    }
    private func saveArtifact(_ image: CGImage, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["RECODILE_TEST_ARTIFACTS"] else { return }
        let root = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: root.appendingPathComponent(name + ".png"))
    }

    func testGradientsAndWallpapersMatchPreviewAndExportWithRoundedCorners() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        for backdrop in [Backdrop.sunrise, .ocean, .dusk, .dunes, .aurora] {
            var project = try await TimelineMedia.initialProject(for: take)
            project.backdrop = backdrop
            project.frameStyle = VideoFrameStyle(padding: 0.2, cornerRadius: 0.08, shadow: 0)
            let prepared = try await TimelineComposer.prepare(recording: take, project: project)
            XCTAssertTrue(prepared.playerItem().videoComposition?.customVideoCompositorClass === AppearanceCompositor.self)
            let preview = try await frame(prepared.asset, composition: prepared.videoComposition)
            let destination = take.directory.appendingPathComponent("\(backdrop.rawValue).mp4")
            try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: destination)
            let exported = try await frame(AVURLAsset(url: destination))
            XCTAssertEqual(preview.width, 784); XCTAssertEqual(preview.height, 504)
            // Sample inside the straight edge: H.264 chroma subsampling blends
            // boundary pixels differently between hardware and software encoders.
            let points = [(8, 8), (775, 495), (73, 73), (390, 250), (80, 250), (390, 430)]
            try compare(preview, exported, points: points)
            let background = try BackgroundArtwork.image(backdrop, size: prepared.videoComposition.renderSize)
            // The square source corner is clipped away, revealing the actual background.
            try compare(preview, background, points: [(73, 73), (710, 73)], tolerance: 0.025)
            let colors = try [rgb(preview, 8, 8), rgb(preview, 775, 495), rgb(preview, 775, 8)]
            XCTAssertGreaterThan(zip(colors[0], colors[1]).map { abs($0 - $1) }.max() ?? 0, 0.08)
            try saveArtifact(exported, name: backdrop.rawValue)
        }
    }

    func testShadowPaddingNoneAndCameraAreRenderedConsistently() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        take.cameraOffset = 0.2
        var project = try await TimelineMedia.initialProject(for: take)
        project.backdrop = .paper
        project.frameStyle = VideoFrameStyle(padding: 0.2, cornerRadius: 0.035, shadow: 0)
        let plain = try await TimelineComposer.prepare(recording: take, project: project)
        let noShadow = try await frame(plain.asset, composition: plain.videoComposition)
        project.frameStyle.shadow = 0.8
        let styled = try await TimelineComposer.prepare(recording: take, project: project)
        let preview = try await frame(styled.asset, composition: styled.videoComposition)
        XCTAssertGreaterThan(try rgb(noShadow, 66, 250)[0] - rgb(preview, 66, 250)[0], 0.03)
        let destination = take.directory.appendingPathComponent("shadow.mp4")
        try await VideoExporter().export(styled, settings: EditSettings(duration: styled.duration), size: .hd, to: destination)
        let exported = try await frame(AVURLAsset(url: destination))
        try saveArtifact(exported, name: "Shadow exported")
        // The HD preset may resize the canvas; inspect the same normalized locations.
        for (x, y) in [(66, 250), (650, 370), (8, 8)] {
            let actual = try rgb(exported, Int(Double(x) * Double(exported.width) / Double(preview.width)), Int(Double(y) * Double(exported.height) / Double(preview.height)))
            for (a, b) in zip(actual, try rgb(preview, x, y)) { XCTAssertEqual(a, b, accuracy: 0.08) }
        }
        let camera = try rgb(preview, 650, 370)
        XCTAssertGreaterThan(camera[1], camera[0] + 0.25)
        try saveArtifact(preview, name: "Shadow and camera")
        project.frameStyle.padding = 0
        let zeroPadding = try await TimelineComposer.prepare(recording: take, project: project)
        XCTAssertEqual(zeroPadding.videoComposition.renderSize, CGSize(width: 640, height: 360))
        project.backdrop = .none; project.frameStyle.padding = 0.3
        let none = try await TimelineComposer.prepare(recording: take, project: project)
        XCTAssertEqual(none.videoComposition.renderSize, CGSize(width: 640, height: 360))
        let unframed = try await frame(none.asset, composition: none.videoComposition)
        let original = try await frame(AVURLAsset(url: take.screenURL))
        try compare(unframed, original, points: [(1, 1), (638, 1), (320, 180)], tolerance: 0.03)
    }

    func testCustomWallpaperSurvivesMoveAndMissingImageFailsExplicitly() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        let external = take.directory.deletingLastPathComponent().appendingPathComponent("\(UUID()).png")
        let image = try BackgroundArtwork.image(.dunes, size: CGSize(width: 300, height: 600))
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: external)
        let filename = try BackgroundArtwork.importImage(from: external, into: take.directory)
        try FileManager.default.removeItem(at: external)
        var project = try await TimelineMedia.initialProject(for: take)
        project.backdrop = .image; project.wallpaperFilename = filename
        let originalDirectory = take.directory
        let moved = originalDirectory.appendingPathExtension("moved")
        try FileManager.default.moveItem(at: originalDirectory, to: moved); take.directory = moved
        let restored = try JSONDecoder().decode(TimelineProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(project, restored)
        let prepared = try await TimelineComposer.prepare(recording: take, project: restored)
        let preview = try await frame(prepared.asset, composition: prepared.videoComposition)
        let destination = moved.appendingPathComponent("wallpaper.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: destination)
        let exported = try await frame(AVURLAsset(url: destination))
        try compare(preview, exported, points: [(4, 4), (preview.width - 5, 5), (4, preview.height - 5)])
        try FileManager.default.removeItem(at: moved.appendingPathComponent(filename))
        do { _ = try await TimelineComposer.prepare(recording: take, project: restored); XCTFail("Missing wallpaper must be reported") } catch {}
        project.wallpaperFilename = "../outside.png"
        XCTAssertThrowsError(try project.validate())
    }

    func testPortraitSourceKeepsOrientationInsideTheFrame() async throws {
        var take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        let source = AVURLAsset(url: take.screenURL)
        let tracks = try await source.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(tracks.first)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: sourceTrack, at: .zero)
        track.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 360, ty: 0)
        let rotatedURL = take.directory.appendingPathComponent("rotated.mp4")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        try await exporter.export(to: rotatedURL, as: .mp4)
        try FileManager.default.removeItem(at: take.screenURL)
        try FileManager.default.moveItem(at: rotatedURL, to: take.screenURL)
        take.width = 360; take.height = 640
        let reference = try await frame(AVURLAsset(url: take.screenURL))
        var project = try await TimelineMedia.initialProject(for: take)
        project.backdrop = .ocean; project.frameStyle = VideoFrameStyle(padding: 0.2, cornerRadius: 0, shadow: 0)
        let prepared = try await TimelineComposer.prepare(recording: take, project: project)
        let preview = try await frame(prepared.asset, composition: prepared.videoComposition)
        XCTAssertEqual(preview.width, 504); XCTAssertEqual(preview.height, 784)
        let content = try XCTUnwrap(preview.cropping(to: CGRect(x: 72, y: 72, width: 360, height: 640)))
        try compare(content, reference, points: [(20, 20), (310, 100), (180, 320), (20, 610)], tolerance: 0.07)
        let destination = take.directory.appendingPathComponent("portrait.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: destination)
        try compare(preview, await frame(AVURLAsset(url: destination)), points: [(4, 4), (382, 172), (252, 392)])
        try saveArtifact(preview, name: "Portrait")
    }

    func testVersionOneAppearanceStaysUnchangedAndInvalidSettingsAreRejected() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        var original = try await TimelineMedia.initialProject(for: take)
        original.backdrop = .lavender
        var data = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        data["version"] = 1; data.removeValue(forKey: "framing"); data.removeValue(forKey: "wallpaperFilename")
        var legacy = try JSONDecoder().decode(TimelineProject.self, from: JSONSerialization.data(withJSONObject: data))
        XCTAssertEqual(legacy.frameStyle, .legacy)
        let prepared = try await TimelineComposer.prepare(recording: take, project: legacy)
        XCTAssertEqual(prepared.videoComposition.renderSize, CGSize(width: 672, height: 392))
        for value in [Double.nan, .infinity, -0.1, 0.31] {
            legacy.frameStyle.padding = value
            XCTAssertThrowsError(try legacy.validate())
        }
        legacy.frameStyle = VideoFrameStyle()
        XCTAssertEqual(legacy.version, 2)
        XCTAssertNoThrow(try legacy.validate())
    }

    func testPlayerCanSeekThroughStyledRecordingIncludingLastFrame() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        var project = try await TimelineMedia.initialProject(for: take)
        project.backdrop = .dunes
        let prepared = try await TimelineComposer.prepare(recording: take, project: project)
        let item = prepared.playerItem()
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item); player.isMuted = true
        defer { player.pause(); player.replaceCurrentItem(with: nil) }
        // Exercise the player reaching its endpoint before seeking back through it.
        _ = await player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        player.playImmediately(atRate: 1)
        try await Task.sleep(for: .seconds(2.5))
        player.pause()
        for seconds in [59.0 / 30, 0.0, 0.5, 1.0, 1.5] {
            let rendered = try await playerFrame(player, output: output, seconds: seconds)
            let reference = try await frame(prepared.asset, composition: prepared.videoComposition, time: seconds)
            try compare(rendered, reference, points: [(4, 4), (350, 220), (4, 400)])
        }
    }

    func testStyledTimelineCutsAndGapsKeepBackgroundInPreviewAndExport() async throws {
        let take = try fixture(); defer { try? FileManager.default.removeItem(at: take.directory) }
        var project = try await TimelineMedia.initialProject(for: take)
        project.backdrop = .ocean
        let lane = try XCTUnwrap(project.tracks.firstIndex(where: { $0.kind == .video }))
        let sourceID = try XCTUnwrap(project.tracks[lane].clips.first?.sourceID)
        project.tracks[lane].clips = [
            TimelineClip(sourceID: sourceID, start: 0.25, sourceStart: 0, duration: 0.5),
            TimelineClip(sourceID: sourceID, start: 1.25, sourceStart: 1, duration: 0.5)
        ]
        let prepared = try await TimelineComposer.prepare(recording: take, project: project)
        let background = try BackgroundArtwork.image(.ocean, size: prepared.videoComposition.renderSize)
        let destination = take.directory.appendingPathComponent("gaps.mp4")
        try await VideoExporter().export(prepared, settings: EditSettings(duration: prepared.duration), size: .original, to: destination)
        let exportedTracks = try await AVURLAsset(url: destination).loadTracks(withMediaType: .video)
        let exportedRange = try await XCTUnwrap(exportedTracks.first).load(.timeRange)
        XCTAssertEqual(exportedRange.end.seconds, 2, accuracy: 1.0 / 30)
        for seconds in [0.1, 0.5, 1.0, 1.5, 1.9] {
            let preview = try await frame(prepared.asset, composition: prepared.videoComposition, time: seconds)
            let exported = try await frame(AVURLAsset(url: destination), time: seconds)
            try compare(preview, exported, points: [(4, 4), (350, 220), (4, 400)])
            if seconds == 0.1 || seconds == 1.0 || seconds == 1.9 {
                try compare(preview, background, points: [(350, 220)], tolerance: 0.025)
            }
        }
    }
}
