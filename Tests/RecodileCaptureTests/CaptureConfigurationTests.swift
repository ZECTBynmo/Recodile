import XCTest
import CoreAudio
@testable import Recodile

@MainActor
final class CaptureConfigurationTests: XCTestCase {
    func testAudioNeverBelongsToScreenCaptureKitStream() {
        var options = CaptureOptions()
        options.kind = .window
        options.microphoneID = "test-microphone"
        options.systemAudio = true
        let config = CaptureCatalog.configuration(size: CGSize(width: 640, height: 360), scale: 2, options: options)
        XCTAssertFalse(config.captureMicrophone)
        XCTAssertNil(config.microphoneCaptureDeviceID)
        XCTAssertFalse(config.capturesAudio)
        XCTAssertEqual(config.width, 1280)
        XCTAssertEqual(config.height, 720)
    }

    func testMicrophoneDoesNotImplicitlyEnableSystemAudio() {
        var options = CaptureOptions()
        options.microphoneID = "test-microphone"
        options.systemAudio = false
        let config = CaptureCatalog.configuration(size: CGSize(width: 640, height: 360), scale: 1, options: options)
        XCTAssertFalse(config.capturesAudio)
        XCTAssertFalse(config.captureMicrophone)
    }

    func testSystemAudioTapIsPrivateUnmutedAndExcludesRecorder() throws {
        let tap = SystemAudioRecorder.tapDescription(excluding: 42)
        XCTAssertEqual(tap.processes, [42])
        XCTAssertTrue(tap.isExclusive)
        XCTAssertTrue(tap.isPrivate)
        XCTAssertTrue(tap.isMixdown)
        XCTAssertFalse(tap.isMono)
        XCTAssertEqual(tap.muteBehavior, .unmuted)
        let device = SystemAudioRecorder.aggregateDescription(tapUID: tap.uuid.uuidString)
        XCTAssertEqual(device[kAudioAggregateDeviceIsPrivateKey] as? Bool, true)
        XCTAssertEqual(device[kAudioAggregateDeviceTapAutoStartKey] as? Bool, false)
        XCTAssertNil(device[kAudioAggregateDeviceSubDeviceListKey])
        let taps = try XCTUnwrap(device[kAudioAggregateDeviceTapListKey] as? [[String: Any]])
        XCTAssertEqual(taps.count, 1)
        XCTAssertEqual(taps.first?[kAudioSubTapUIDKey] as? String, tap.uuid.uuidString)
    }
}
