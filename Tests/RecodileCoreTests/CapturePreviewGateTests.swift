import XCTest
@testable import RecodileCore

@MainActor
final class CapturePreviewGateTests: XCTestCase {
    func testRapidSourceChangesSerializeAndKeepOnlyLatestPendingPreview() async {
        let gate = CapturePreviewGate()
        let started = expectation(description: "First snapshot started")
        let secondQueued = expectation(description: "Second request queued")
        let thirdQueued = expectation(description: "Latest request queued")
        let release = AsyncStream<Void>.makeStream()
        var calls: [Int] = []
        let first = Task {
            await gate.run {
                calls.append(1)
                started.fulfill()
                for await _ in release.stream { break }
                calls.append(2)
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let second = Task {
            secondQueued.fulfill()
            await gate.run { calls.append(3) }
        }
        await fulfillment(of: [secondQueued], timeout: 2)
        let third = Task {
            thirdQueued.fulfill()
            await gate.run { calls.append(4) }
        }
        await fulfillment(of: [thirdQueued], timeout: 2)
        XCTAssertEqual(calls, [1])
        release.continuation.yield(())
        release.continuation.finish()
        await first.value; await second.value; await third.value
        XCTAssertEqual(calls, [1, 2, 4])
    }

    func testRecordingWaitsForScreenshotAndDiscardsPendingWork() async {
        let gate = CapturePreviewGate()
        let started = expectation(description: "Screenshot started")
        let queued = expectation(description: "Another screenshot queued")
        let suspending = expectation(description: "Recording requested")
        let release = AsyncStream<Void>.makeStream()
        var calls: [String] = []
        let first = Task {
            await gate.run {
                calls.append("screenshot started")
                started.fulfill()
                for await _ in release.stream { break }
                calls.append("screenshot finished")
            }
        }
        await fulfillment(of: [started], timeout: 2)
        let pending = Task {
            queued.fulfill()
            await gate.run { XCTFail("Discard queued screenshots when recording starts") }
        }
        await fulfillment(of: [queued], timeout: 2)
        let recording = Task {
            suspending.fulfill()
            await gate.suspendAndDrain()
            calls.append("recording started")
        }
        await fulfillment(of: [suspending], timeout: 2)
        XCTAssertEqual(calls, ["screenshot started"])
        await gate.run { XCTFail("No new snapshots while recording") }
        release.continuation.yield(())
        release.continuation.finish()
        await first.value; await pending.value; await recording.value
        XCTAssertEqual(calls, ["screenshot started", "screenshot finished", "recording started"])
        gate.resume()
        await gate.run { calls.append("next preview") }
        XCTAssertEqual(calls.last, "next preview")
    }
}
