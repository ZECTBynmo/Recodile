import XCTest
@testable import RecodileCore

final class TimelineTests: XCTestCase {
    private func project() -> TimelineProject {
        let video = TimelineSource(kind: .screen, filename: "screen.mp4", duration: 10)
        let audio = TimelineSource(kind: .microphone, filename: "microphone.m4a", duration: 10)
        return TimelineProject(recordingID: UUID(), sources: [video, audio], tracks: [
            TimelineTrack(name: "Screen", kind: .video, clips: [TimelineClip(sourceID: video.id, duration: 10)]),
            TimelineTrack(name: "Mic", kind: .audio, clips: [TimelineClip(sourceID: audio.id, duration: 10)])
        ])
    }

    func testLeadingTrimKeepsEndFixedAndMatchesMediaAndNeighborBounds() throws {
        var p = project()
        let firstID = p.tracks[1].clips[0].id
        let rightID = try XCTUnwrap(p.split(at: 4, clipID: firstID))
        var right = try XCTUnwrap(p.clip(rightID)); right.start = 6; try p.update(right)
        let extended = try XCTUnwrap(p.trimmedClip(rightID, by: -5, leading: true, minimumDuration: 1.0 / 30))
        XCTAssertEqual(extended.start, 4) // Stops at preceding clip, without overlapping or snapping back.
        XCTAssertEqual(extended.sourceStart, 2)
        XCTAssertEqual(extended.end, right.end)
        try p.update(extended)
        let shortened = try XCTUnwrap(p.trimmedClip(rightID, by: 2, leading: true, minimumDuration: 1.0 / 30))
        XCTAssertEqual(shortened.start, 6)
        XCTAssertEqual(shortened.sourceStart, 4)
        XCTAssertEqual(shortened.end, right.end)
        try p.update(shortened)
        XCTAssertEqual(p.tracks[0].clips[0].duration, 10)
    }

    func testTrimmingVideoStopsAtZeroAndOneFrameAndPreservesOtherTracks() throws {
        var p = project()
        let id = p.tracks[0].clips[0].id
        let original = p
        let atZero = try XCTUnwrap(p.trimmedClip(id, by: -100, leading: true, minimumDuration: 1.0 / 30))
        XCTAssertEqual(atZero, original.tracks[0].clips[0])
        let trimmed = try XCTUnwrap(p.trimmedClip(id, by: 100, leading: true, minimumDuration: 1.0 / 30))
        XCTAssertEqual(trimmed.duration, 1.0 / 30, accuracy: 0.00001)
        XCTAssertEqual(trimmed.end, 10, accuracy: 0.00001)
        try p.update(trimmed)
        XCTAssertEqual(p.tracks[1], original.tracks[1])
        let restored = try XCTUnwrap(p.trimmedClip(id, by: -100, leading: true, minimumDuration: 1.0 / 30))
        XCTAssertEqual(restored.start, 0, accuracy: 0.00001)
        XCTAssertEqual(restored.sourceStart, 0, accuracy: 0.00001)
        try p.update(restored)
    }

    func testTrailingTrimClampsAtNextClipAndSourceEnd() throws {
        var p = project()
        let id = p.tracks[1].clips[0].id
        _ = try p.split(at: 4, clipID: id)
        let blocked = try XCTUnwrap(p.trimmedClip(id, by: 100, leading: false, minimumDuration: 1.0 / 30))
        XCTAssertEqual(blocked.duration, 4)
        let video = try XCTUnwrap(p.trimmedClip(p.tracks[0].clips[0].id, by: 100, leading: false, minimumDuration: 1.0 / 30))
        XCTAssertEqual(video.duration, 10)
        let short = try XCTUnwrap(p.trimmedClip(id, by: -100, leading: false, minimumDuration: 1.0 / 30))
        XCTAssertEqual(short.duration, 1.0 / 30)
        try p.update(short)
    }

    func testSplitAndMoveAudioLeavesVideoUntouched() throws {
        var p = project()
        let video = p.tracks[0]
        let rightID = try XCTUnwrap(p.split(at: 4, clipID: p.tracks[1].clips[0].id))
        var moved = try XCTUnwrap(p.clip(rightID))
        moved.start = 6
        try p.update(moved)
        XCTAssertEqual(p.tracks[0], video)
        XCTAssertEqual(moved.sourceStart, 4)
        XCTAssertEqual(moved.duration, 6)
        XCTAssertEqual(p.duration, 12)
    }

    func testRippleCutSplitsEveryTrackAndClosesSameInterval() throws {
        var p = project()
        try p.rippleCut(from: 3, to: 5)
        for track in p.tracks {
            XCTAssertEqual(track.clips.map(\.start), [0, 3])
            XCTAssertEqual(track.clips.map(\.sourceStart), [0, 5])
            XCTAssertEqual(track.clips.map(\.duration), [3, 5])
        }
        XCTAssertEqual(p.duration, 8)
    }

    func testRippleCutHandlesPartialClipsGapsAndClipsAfterRange() throws {
        var p = project()
        let audio = p.sources[1]
        p.tracks[1].clips = [
            TimelineClip(sourceID: audio.id, start: 1, sourceStart: 1, duration: 3),
            TimelineClip(sourceID: audio.id, start: 6, sourceStart: 6, duration: 1),
            TimelineClip(sourceID: audio.id, start: 8, sourceStart: 8, duration: 2)
        ]
        try p.rippleCut(from: 2, to: 7)
        XCTAssertEqual(p.tracks[1].clips.map(\.start), [1, 3])
        XCTAssertEqual(p.tracks[1].clips.map(\.sourceStart), [1, 8])
        XCTAssertEqual(p.tracks[1].clips.map(\.duration), [1, 2])
    }

    func testDeleteAudioLeavesGapAndDeletingAllVideoIsRejectedAtomically() throws {
        var p = project()
        let audioID = p.tracks[1].clips[0].id
        try p.delete(clipID: audioID)
        XCTAssertTrue(p.tracks[1].clips.isEmpty)
        XCTAssertEqual(p.duration, 10)
        let before = p
        XCTAssertThrowsError(try p.delete(clipID: p.tracks[0].clips[0].id))
        XCTAssertEqual(p, before)
        XCTAssertThrowsError(try p.rippleCut(from: 0, to: 10))
        XCTAssertEqual(p, before)
    }

    func testInvalidMovesTrimBoundsAndOverlapAreRejectedWithoutMutation() throws {
        var p = project()
        let right = try XCTUnwrap(p.split(at: 5, clipID: p.tracks[0].clips[0].id))
        let before = p
        var clip = try XCTUnwrap(p.clip(right))
        clip.start = 4
        XCTAssertThrowsError(try p.update(clip))
        clip.start = 5; clip.duration = 6
        XCTAssertThrowsError(try p.update(clip))
        clip.duration = 5; clip.start = .nan
        XCTAssertThrowsError(try p.update(clip))
        XCTAssertEqual(p, before)
    }

    func testProjectPersistenceAndRelativeSourcesSurviveLibraryMove() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try RecordingStore(root: root.appendingPathComponent("original"))
        let recording = try store.create(title: "Editable", frameRate: 30)
        try Data([0]).write(to: recording.screenURL)
        try store.save(recording)
        var p = project(); p.recordingID = recording.id
        p.backdrop = .paper; p.showCamera = false; p.tracks[1].volume = 0.4; p.tracks[1].isMuted = true
        try p.rippleCut(from: 2, to: 3)
        try store.saveProject(p, for: recording)
        let moved = root.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: store.root, to: moved)
        let newStore = try RecordingStore(root: moved)
        let restored = try XCTUnwrap(newStore.load().first)
        XCTAssertEqual(try newStore.loadProject(for: restored), p)
        XCTAssertEqual(p.sources.map(\.filename), ["screen.mp4", "microphone.m4a"])
    }

    func testLegacyRecordingDecodesWithoutAudioSourcesAndUnsafeProjectsFail() throws {
        let original = Recording(title: "Legacy", duration: 2, directory: URL(fileURLWithPath: "/tmp/take"))
        let encoded = try JSONEncoder().encode(original)
        XCTAssertNil(try JSONDecoder().decode(Recording.self, from: encoded).audioSources)
        var p = project()
        p.sources[0].filename = "../private.mp4"
        XCTAssertThrowsError(try p.validate())
        p = project(); p.version = 2
        XCTAssertThrowsError(try p.validate())
        p = project(); p.tracks[1].clips[0].volume = .infinity
        XCTAssertThrowsError(try p.validate())
    }

    func testSoloAndMuteResolveWithoutMutingTheVideo() throws {
        var p = project()
        p.tracks.append(TimelineTrack(name: "Music", kind: .audio, clips: []))
        p.tracks[2].isSolo = true
        XCTAssertFalse(p.audible(p.tracks[1]))
        XCTAssertTrue(p.audible(p.tracks[2]))
        p.tracks[2].isMuted = true
        XCTAssertFalse(p.audible(p.tracks[2]))
        XCTAssertNoThrow(try p.validate())
    }

    func testSplitAndRippleCutPreservePartialFadeCurves() throws {
        var p = project()
        p.tracks[1].clips[0].fadeIn = 4
        p.tracks[1].clips[0].fadeOut = 3
        let original = p.tracks[1].clips[0]
        try p.split(at: 2, clipID: original.id)
        let left = p.tracks[1].clips[0], right = p.tracks[1].clips[1]
        XCTAssertEqual(left.gain(at: 1), original.gain(at: 1), accuracy: 0.0001)
        XCTAssertEqual(left.gain(at: 2), 0.5, accuracy: 0.0001)
        XCTAssertEqual(right.gain(at: 0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(right.gain(at: 1), original.gain(at: 3), accuracy: 0.0001)
        try p.rippleCut(from: 3, to: 8)
        let tail = try XCTUnwrap(p.tracks[1].clips.last)
        XCTAssertEqual(tail.gain(at: 0), original.gain(at: 8), accuracy: 0.0001)
        XCTAssertEqual(tail.gain(at: 1), original.gain(at: 9), accuracy: 0.0001)
    }
}
