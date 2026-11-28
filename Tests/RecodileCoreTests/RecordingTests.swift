import XCTest
@testable import RecodileCore

final class RecordingTests: XCTestCase {
    func testRetinaCaptureIsEvenAndBoundedWithoutUpscaling() {
        XCTAssertEqual(CaptureGeometry.pixelSize(points: CGSize(width: 1512, height: 982), scale: 2),
                       CGSize(width: 3024, height: 1964))
        XCTAssertEqual(CaptureGeometry.pixelSize(points: CGSize(width: 6016, height: 3384), scale: 1),
                       CGSize(width: 3840, height: 2160))
        XCTAssertEqual(CaptureGeometry.pixelSize(points: CGSize(width: 301, height: 199), scale: 1),
                       CGSize(width: 300, height: 198))
    }

    func testRegionCoordinatesFlipAndClampToDisplay() {
        XCTAssertEqual(CaptureGeometry.captureRect(selection: CGRect(x: 100, y: 100, width: 400, height: 250),
                                                   displaySize: CGSize(width: 1440, height: 900)),
                       CGRect(x: 100, y: 550, width: 400, height: 250))
        XCTAssertEqual(CaptureGeometry.captureRect(selection: CGRect(x: -20, y: 800, width: 100, height: 200),
                                                   displaySize: CGSize(width: 1440, height: 900)),
                       CGRect(x: 0, y: 0, width: 80, height: 100))
    }

    func testLibrarySurvivesMoveAndIgnoresIncompleteTakes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try RecordingStore(root: root.appendingPathComponent("original"))
        let take = try store.create(title: "My display", frameRate: 60)
        try Data([1, 2, 3]).write(to: take.screenURL)
        try store.save(take)
        _ = try store.create(title: "Unfinished", frameRate: 30)
        let destination = root.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: store.root, to: destination)
        let moved = try RecordingStore(root: destination).load()
        XCTAssertEqual(moved.count, 1)
        XCTAssertEqual(moved.first?.id, take.id)
        XCTAssertEqual(moved.first?.directory.deletingLastPathComponent().resolvingSymlinksInPath().path,
                       destination.resolvingSymlinksInPath().path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(moved.first).screenURL.path))
    }

    func testInvalidTrimIsRejected() {
        var settings = EditSettings(duration: 10)
        settings.trimStart = 5
        settings.trimEnd = 4
        XCTAssertThrowsError(try settings.timeRange(duration: 10))
        settings.trimStart = .nan
        XCTAssertThrowsError(try settings.timeRange(duration: 10))
        settings.trimStart = 0
        settings.trimEnd = 11
        XCTAssertThrowsError(try settings.timeRange(duration: 10))
    }

    func testTimeLabelsHandleHoursAndInvalidNumbers() {
        XCTAssertEqual(TimeLabel.string(3661), "1:01:01")
        XCTAssertEqual(TimeLabel.string(65.9), "01:05")
        XCTAssertEqual(TimeLabel.string(.nan), "00:00")
        XCTAssertEqual(TimeLabel.string(-3), "00:00")
    }
}
