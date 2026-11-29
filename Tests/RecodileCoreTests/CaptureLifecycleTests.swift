import XCTest
@testable import RecodileCore

@MainActor
final class CaptureLifecycleTests: XCTestCase {
    private enum Failure: Error { case alreadyStopped }

    func testClosedWindowRequestsOneSaveAndStopsTransport() async {
        let capture = CaptureLifecycle()
        var notifications = 0
        capture.onAutomaticStop = { notifications += 1 }
        capture.sourceDidClose()
        capture.sourceDidClose()
        XCTAssertEqual(capture.stopReason, .sourceClosed)
        XCTAssertEqual(notifications, 1)
        var stopCalls = 0
        await capture.stopStream { stopCalls += 1 }
        await capture.stopStream { stopCalls += 1 }
        XCTAssertEqual(stopCalls, 1)
    }

    func testSystemStopDoesNotStopAnAlreadyStoppedStream() async {
        let capture = CaptureLifecycle()
        capture.streamDidStop(error: Failure.alreadyStopped)
        await capture.stopStream { XCTFail("Must not stop the transport twice") }
        XCTAssertTrue(capture.stopRequested)
        XCTAssertNotNil(capture.transportError)
    }

    func testTransportStopFailureStillAllowsFinalization() async {
        let capture = CaptureLifecycle()
        await capture.stopStream { throw Failure.alreadyStopped }
        // Returning normally lets the caller finalize local video/audio writers.
        XCTAssertTrue(capture.stopRequested)
        XCTAssertNotNil(capture.transportError)
    }

    func testCloseDuringStartupIsDeliveredWhenAppIsReady() {
        let capture = CaptureLifecycle()
        capture.sourceDidClose()
        capture.streamDidStop(error: Failure.alreadyStopped)
        var notifications = 0
        capture.onAutomaticStop = { notifications += 1 }
        XCTAssertEqual(notifications, 1)
        capture.onAutomaticStop = { notifications += 1 }
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(capture.stopReason, .sourceClosed)
    }

    func testManualStopAndCloseRaceDoesNotRequestAnotherSave() async {
        let capture = CaptureLifecycle()
        capture.onAutomaticStop = { XCTFail("The manual stop already owns finalization") }
        var stopCalls = 0
        await capture.stopStream {
            stopCalls += 1
            capture.sourceDidClose()
            capture.streamDidStop(error: Failure.alreadyStopped)
        }
        await capture.stopStream { stopCalls += 1 }
        XCTAssertEqual(stopCalls, 1)
    }

    func testStreamStopBeforeCloseRequestsOneSave() {
        let capture = CaptureLifecycle()
        var notifications = 0
        capture.onAutomaticStop = { notifications += 1 }
        capture.streamDidStop(error: Failure.alreadyStopped)
        capture.sourceDidClose()
        XCTAssertEqual(notifications, 1)
        XCTAssertEqual(capture.stopReason, .sourceClosed)
    }

    func testWriterFailureStillStopsTheRunningStream() async {
        let capture = CaptureLifecycle()
        var notifications = 0
        capture.onAutomaticStop = { notifications += 1 }
        capture.writerDidFail(error: Failure.alreadyStopped)
        var stopped = false
        await capture.stopStream { stopped = true }
        XCTAssertTrue(stopped)
        XCTAssertEqual(notifications, 1)
    }
}
