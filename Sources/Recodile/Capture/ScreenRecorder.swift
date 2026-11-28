@preconcurrency import ScreenCaptureKit
@preconcurrency import AVFoundation
import RecodileCore

final class FirstFrameObserver: NSObject, SCStreamOutput, @unchecked Sendable {
    private let lock = NSLock()
    private var timestamp: Double?
    var firstHostTime: Double? { lock.withLock { timestamp } }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue else { return }
        lock.withLock {
            if timestamp == nil {
                timestamp = CMSyncConvertTime(sampleBuffer.presentationTimeStamp,
                    from: stream.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock()).seconds
            }
        }
    }
}

@MainActor
final class ScreenRecorder: NSObject, SCRecordingOutputDelegate, SCStreamDelegate {
    private var stream: SCStream?
    private var recordingOutput: SCRecordingOutput?
    private var camera: CameraRecorder?
    private var observer: FirstFrameObserver?
    private var audioOutputs: [CaptureAudioOutput] = []
    private var finishedResult: Result<Void, Error>?
    private var finishWaiter: CheckedContinuation<Void, Error>?
    private var startWaiter: CheckedContinuation<Void, Error>?
    private var startTimeout: Task<Void, Never>?
    private var stopRequested = false
    var onUnexpectedStop: ((Error) -> Void)?

    func start(filter: SCContentFilter, options: CaptureOptions, recording: Recording) async throws {
        finishedResult = nil
        stopRequested = false
        let config = CaptureCatalog.configuration(filter: filter, options: options)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        let observer = FirstFrameObserver()
        self.observer = observer
        try stream.addStreamOutput(observer, type: .screen, sampleHandlerQueue: DispatchQueue(label: "app.recodile.first-frame"))
        audioOutputs = []
        for (enabled, kind, type) in [(options.systemAudio, TimelineSource.Kind.systemAudio, SCStreamOutputType.audio),
                                     (options.microphoneID != "off", TimelineSource.Kind.microphone, SCStreamOutputType.microphone)] where enabled {
            let audio = CaptureAudioOutput(kind: kind, directory: recording.directory)
            audioOutputs.append(audio)
            try stream.addStreamOutput(audio, type: type, sampleHandlerQueue: audio.writer.sampleQueue)
        }
        let outputConfig = SCRecordingOutputConfiguration()
        outputConfig.outputURL = recording.screenURL
        outputConfig.videoCodecType = .h264
        outputConfig.outputFileType = .mp4
        let output = SCRecordingOutput(configuration: outputConfig, delegate: self)
        recordingOutput = output
        try stream.addRecordingOutput(output)
        do {
            if options.cameraID != "off" {
                let camera = CameraRecorder()
                self.camera = camera
                try await camera.start(deviceID: options.cameraID, to: recording.directory.appendingPathComponent("camera.mov"))
            }
            try await withCheckedThrowingContinuation { continuation in
                startWaiter = continuation
                startTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled, let self, let waiter = self.startWaiter else { return }
                    self.startWaiter = nil
                    waiter.resume(throwing: MediaError.captureFailed("Screen recording didn’t start. Check Screen Recording permission and try again."))
                }
                Task {
                    do { try await stream.startCapture() }
                    catch { completeStart(.failure(error)) }
                }
            }
        } catch {
            stopRequested = true
            try? await stream.stopCapture()
            if let camera { _ = try? await camera.stop() }
            for audio in audioOutputs { _ = try? await audio.writer.finish() }
            audioOutputs = []
            self.camera = nil
            self.stream = nil
            throw error
        }
    }

    func stop() async throws -> (cameraOffset: Double?, audioSources: [RecordedAudio]?, warning: String?) {
        guard let stream else { throw MediaError.missingFrames }
        stopRequested = true
        var cameraTime: Double?
        var warnings: [String] = []
        // Stop both sources promptly; awaiting finalization must not lengthen either take.
        async let cameraResult: Result<Double?, Error> = finishCamera()
        do {
            try await stream.stopCapture()
        } catch {
            // A system-initiated stop may already have finalized the recording.
            if finishedResult == nil { finish(.failure(error)) }
        }
        switch await cameraResult {
        case .success(let time): cameraTime = time
        case .failure(let error): warnings.append("The screen recording was saved, but the camera recording failed: \(error.localizedDescription)")
        }
        var audioSources: [RecordedAudio] = []
        var separateAudioFailed = false
        for audio in audioOutputs {
            do {
                if let hostTime = try await audio.writer.finish(), let screenTime = observer?.firstHostTime {
                    audioSources.append(RecordedAudio(kind: audio.kind, filename: audio.filename, offset: hostTime - screenTime))
                }
            } catch {
                separateAudioFailed = true
                warnings.append("\(audio.kind.label) could not be saved separately: \(error.localizedDescription). The combined audio in the screen recording will be used instead.")
            }
        }
        defer {
            self.stream = nil
            recordingOutput = nil
            camera = nil
            audioOutputs = []
        }
        try await withCheckedThrowingContinuation { continuation in
            if let finishedResult { continuation.resume(with: finishedResult) }
            else {
                finishWaiter = continuation
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(20))
                    guard let self, self.finishWaiter != nil else { return }
                    self.finish(.failure(MediaError.captureFailed("The recording could not be finalized. The source file has been kept in the recordings folder.")))
                }
            }
        }
        let offset = cameraTime.flatMap { cameraTime in observer?.firstHostTime.map { cameraTime - $0 } }
        return (offset, separateAudioFailed ? nil : audioSources, warnings.isEmpty ? nil : warnings.joined(separator: "\n\n"))
    }

    private func finishCamera() async -> Result<Double?, Error> {
        guard let camera else { return .success(nil) }
        do { return .success(try await camera.stop()) }
        catch { return .failure(error) }
    }

    private func completeStart(_ result: Result<Void, Error>) {
        startTimeout?.cancel()
        startTimeout = nil
        startWaiter?.resume(with: result)
        startWaiter = nil
    }

    private func finish(_ result: Result<Void, Error>) {
        guard finishedResult == nil else { return }
        finishedResult = result
        finishWaiter?.resume(with: result)
        finishWaiter = nil
        if case .failure(let error) = result { completeStart(.failure(error)) }
    }

    nonisolated func recordingOutputDidStartRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.completeStart(.success(())) }
    }
    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {
        Task { @MainActor in self.finish(.success(())) }
    }
    nonisolated func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(.failure(error))
            if !self.stopRequested { self.onUnexpectedStop?(error) }
        }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            self.completeStart(.failure(error))
            if !self.stopRequested { self.onUnexpectedStop?(error) }
        }
    }
}
