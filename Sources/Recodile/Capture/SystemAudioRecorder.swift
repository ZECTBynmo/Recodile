@preconcurrency import AVFoundation
import CoreAudio
import RecodileCore

/// A private global process tap; it is never attached to a source window or replayd.
/// Hardware lifecycle runs on controlQueue, separate from synchronous IO callbacks.
final class SystemAudioRecorder: @unchecked Sendable {
    struct Output {
        let firstHostTime: Double?
        let warning: String?
    }

    private let controlQueue = DispatchQueue(label: "app.recodile.system-audio-control")
    private let writer: AudioSampleWriter
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var deviceID: AudioObjectID = kAudioObjectUnknown
    private var ioProc: AudioDeviceIOProcID?
    private var running = false
    // Confined to writer.sampleQueue.
    private var accepting = false
    private var sampleFailure: Error?

    init(to url: URL) { writer = AudioSampleWriter(url: url) }

    static func tapDescription(excluding processID: AudioObjectID) -> CATapDescription {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [processID])
        description.name = "Recodile system audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        return description
    }

    static func aggregateDescription(tapUID: String) -> [String: Any] {
        [kAudioAggregateDeviceNameKey: "Recodile system audio",
         kAudioAggregateDeviceUIDKey: UUID().uuidString,
         kAudioAggregateDeviceIsPrivateKey: true,
         kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID,
                                           kAudioSubTapDriftCompensationKey: true]],
         // Don't wait for a tapped app to play sound before starting a take.
         kAudioAggregateDeviceTapAutoStartKey: false]
    }

    func start() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            controlQueue.async { [self] in
                do {
                    var pid = ProcessInfo.processInfo.processIdentifier
                    var ownProcess = AudioObjectID(kAudioObjectUnknown)
                    var size = UInt32(MemoryLayout<AudioObjectID>.size)
                    var address = Self.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
                    try Self.check(AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                        UInt32(MemoryLayout<pid_t>.size), &pid, &size, &ownProcess), "Find the recorder's audio process")
                    guard ownProcess != kAudioObjectUnknown else {
                        throw MediaError.captureFailed("The recorder's audio process is unavailable.")
                    }
                    let description = Self.tapDescription(excluding: ownProcess)
                    try Self.check(AudioHardwareCreateProcessTap(description, &self.tapID), "Create system audio tap")
                    var format = AudioStreamBasicDescription()
                    address = Self.address(kAudioTapPropertyFormat)
                    size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
                    try Self.check(AudioObjectGetPropertyData(self.tapID, &address, 0, nil, &size, &format), "Read system audio format")
                    let samples = try AudioBufferSample(format: format)

                    // The tap is the only input. Adding a physical output device here
                    // also exposes its microphone channels on duplex audio interfaces.
                    let aggregate = Self.aggregateDescription(tapUID: description.uuid.uuidString)
                    try Self.check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &self.deviceID), "Create system audio device")
                    try Self.check(AudioDeviceCreateIOProcIDWithBlock(&self.ioProc, self.deviceID, self.writer.sampleQueue) { [weak self] _, input, inputTime, _, _ in
                        guard let self, self.accepting, self.sampleFailure == nil else { return }
                        guard inputTime.pointee.mFlags.contains(.hostTimeValid) else { return }
                        let time = CMClockMakeHostTimeFromSystemUnits(inputTime.pointee.mHostTime)
                        do {
                            if let sample = try samples.copy(input, at: time) {
                                self.writer.append(sample, hostTime: time.seconds)
                            }
                        } catch { self.sampleFailure = error }
                    }, "Prepare system audio recording")
                    self.writer.sampleQueue.sync { self.accepting = true }
                    try Self.check(AudioDeviceStart(self.deviceID, self.ioProc), "Start system audio recording")
                    self.running = true
                    continuation.resume()
                } catch {
                    _ = self.tearDown()
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() async throws -> Output {
        let cleanupWarning = await withCheckedContinuation { continuation in
            controlQueue.async { continuation.resume(returning: self.tearDown()) }
        }
        let time = try await writer.finish()
        let sampleWarning = await withCheckedContinuation { continuation in
            writer.sampleQueue.async { continuation.resume(returning: self.sampleFailure?.localizedDescription) }
        }
        let warnings = [sampleWarning, cleanupWarning].compactMap { $0 }
        return Output(firstHostTime: time, warning: warnings.isEmpty ? nil : warnings.joined(separator: "\n"))
    }

    private func tearDown() -> String? {
        dispatchPrecondition(condition: .onQueue(controlQueue))
        var failures: [String] = []
        func check(_ status: OSStatus, _ operation: String) {
            if status != noErr { failures.append("\(operation) (\(status))") }
        }
        // Stop and unregister IO before destroying the device and its tap. Never
        // run this on the IO queue: AudioDeviceStop waits for callbacks to return.
        if running { check(AudioDeviceStop(deviceID, ioProc), "Stop system audio"); running = false }
        if let ioProc { check(AudioDeviceDestroyIOProcID(deviceID, ioProc), "Release system audio IO"); self.ioProc = nil }
        writer.sampleQueue.sync { accepting = false }
        if deviceID != kAudioObjectUnknown {
            check(AudioHardwareDestroyAggregateDevice(deviceID), "Release system audio device")
            deviceID = kAudioObjectUnknown
        }
        if tapID != kAudioObjectUnknown {
            check(AudioHardwareDestroyProcessTap(tapID), "Release system audio tap")
            tapID = kAudioObjectUnknown
        }
        return failures.isEmpty ? nil : failures.joined(separator: "; ")
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func check(_ status: OSStatus, _ operation: String) throws {
        if status == OSStatus(MACH_RCV_TIMED_OUT) {
            throw MediaError.captureFailed("System audio setup timed out waiting for macOS. If the system-audio permission prompt is still open, allow Recodile, then start a new recording.")
        }
        guard status == noErr else {
            throw MediaError.captureFailed("\(operation) failed (\(status)). Check System Audio Recording permission and the selected output device.")
        }
    }
}
