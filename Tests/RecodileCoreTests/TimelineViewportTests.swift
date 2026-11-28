import XCTest
@testable import RecodileCore

final class TimelineViewportTests: XCTestCase {
    func testZoomKeepsAnchorAtSameScreenPosition() {
        let view = TimelineViewport(duration: 120, zoom: 2, start: 20)
        let zoomed = view.zoomed(to: 4, anchor: 35)
        XCTAssertEqual(zoomed.visibleDuration, 30)
        XCTAssertEqual((35 - view.start) / view.visibleDuration, (35 - zoomed.start) / zoomed.visibleDuration, accuracy: 0.0001)
        XCTAssertEqual(zoomed.start, 27.5)
    }
    func testDurationChangesDoNotMakeClipsJumpOrChangeScale() {
        let view = TimelineViewport(duration: 120, zoom: 4, start: 20)
        let shorter = view.extending(to: 60)
        let longer = view.extending(to: 150)
        for changed in [shorter, longer] {
            XCTAssertEqual(changed.start, 20)
            XCTAssertEqual(changed.visibleDuration, 30)
        }
        XCTAssertEqual(shorter.duration, 120)
        XCTAssertEqual(longer.duration, 150)
    }
    func testPanAndFitClampAtBothEnds() {
        let view = TimelineViewport(duration: 120, zoom: 4, start: 20)
        XCTAssertEqual(view.panned(to: -10).start, 0)
        XCTAssertEqual(view.panned(to: 1000).start, 90)
        let fit = view.zoomed(to: 1, anchor: 119)
        XCTAssertEqual(fit.start, 0)
        XCTAssertEqual(fit.end, 120)
        XCTAssertEqual(view.centered(on: 120).end, 120)
        XCTAssertEqual(view.time(at: -10), 0)
        XCTAssertEqual(view.time(at: 20), 120)
    }
    func testLongRecordingCanZoomToSubsecondWindowAndTicksStayReadable() {
        let view = TimelineViewport(duration: 3600, zoom: 1e9, start: 2000)
        XCTAssertEqual(view.visibleDuration, 0.25, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(view.tickInterval(width: 800) / view.visibleDuration * 800, 85)
        XCTAssertLessThan(view.tickInterval(width: 800), 0.1)
        let invalid = TimelineViewport(duration: .nan, zoom: .infinity, start: .nan)
        XCTAssertTrue(invalid.start.isFinite)
        XCTAssertTrue(invalid.end.isFinite)
    }
    func testFrameTimecodeRollsOverWithoutOffByOneFrame() {
        XCTAssertEqual(TimeLabel.timecode(1.0 / 30, fps: 30), "00:00:01")
        XCTAssertEqual(TimeLabel.timecode(59 + 29.0 / 30, fps: 30), "00:59:29")
        XCTAssertEqual(TimeLabel.timecode(60, fps: 30), "01:00:00")
        XCTAssertEqual(TimeLabel.timecode(-1, fps: 60), "00:00:00")
    }
}
