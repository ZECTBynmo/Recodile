@preconcurrency import ScreenCaptureKit
@preconcurrency import AVFoundation
import RecodileCore

final class ScreenCaptureOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let writer: ScreenSampleWriter

    init(writer: ScreenSampleWriter) { self.writer = writer }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int,
              status == SCFrameStatus.complete.rawValue else { return }
        let hostTime = CMSyncConvertTime(sampleBuffer.presentationTimeStamp,
            from: stream.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock()).seconds
        writer.append(sampleBuffer, hostTime: hostTime)
    }
}

@MainActor
final class ScreenRecorder: NSObject, SCStreamDelegate {
    private var stream: SCStream?
    private var camera: CameraRecorder?
    private var microphone: MicrophoneRecorder?
    private var screenOutput: ScreenCaptureOutput?
    private var systemAudio: SystemAudioRecorder?
    private let lifecycle = CaptureLifecycle()
    private var startWaiter: CheckedContinuation<Void, Error>?
    private var startTimeout: Task<Void, Never>?
    private var windowMonitor: Task<Void, Never>?
    private var capturedWindowID: CGWindowID?
    private var stoppedAt: Double?
    var onAutomaticStop: (() -> Void)? {
        get { lifecycle.onAutomaticStop }
        set { lifecycle.onAutomaticStop = newValue }
    }

    func start(filter: SCContentFilter, windowID: CGWindowID?, options: CaptureOptions, recording: Recording) async throws {
        capturedWindowID = windowID
        let config = CaptureCatalog.configuration(filter: filter, options: options)
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        self.stream = stream
        let screen = ScreenCaptureOutput(writer: ScreenSampleWriter(url: recording.screenURL,
            width: config.width, height: config.height, frameRate: options.frameRate) { [weak self] error in
                Task { @MainActor in
                    self?.completeStart(.failure(error))
                    self?.lifecycle.writerDidFail(error: error)
                }
            })
        screenOutput = screen
        do {
            try stream.addStreamOutput(screen, type: .screen, sampleHandlerQueue: screen.writer.sampleQueue)
            // Core Audio may wait for the system-audio permission prompt. Resolve
            // that before starting microphone/camera hardware or the screen stream.
            if options.systemAudio {
                let audio = SystemAudioRecorder(to: recording.directory.appendingPathComponent("system-audio.m4a"))
                systemAudio = audio
                try await audio.start()
            }
            if options.microphoneID != "off" {
                let microphone = MicrophoneRecorder(to: recording.directory.appendingPathComponent("microphone.m4a"))
                self.microphone = microphone
                try await microphone.start(deviceID: options.microphoneID)
            }
            if options.cameraID != "off" {
                let camera = CameraRecorder()
                self.camera = camera
                try await camera.start(deviceID: options.cameraID, to: recording.directory.appendingPathComponent("camera.mov"))
            }
            try await withCheckedThrowingContinuation { continuation in
                startWaiter = continuation
                startTimeout = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    guard !Task.isCancelled, let self else { return }
                    self.completeStart(.failure(MediaError.captureFailed("Screen recording didn’t start. Check Screen Recording permission and try again.")))
                }
                Task {
                    do {
                        try await stream.startCapture()
                        completeStart(.success(()))
                    } catch { completeStart(.failure(error)) }
                }
            }
            // macOS 15.2+ reports closed windows through streamDidBecomeInactive.
            // Include offscreen windows in the fallback, so minimizing or switching
            // Spaces doesn't stop a take on older macOS versions.
            if #unavailable(macOS 15.2), capturedWindowID != nil {
                windowMonitor = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(250)) }
                        catch { return }
                        guard let self, !self.lifecycle.stopRequested else { return }
                        if self.sourceWindowIsGone {
                            self.sourceDidClose()
                            return
                        }
                    }
                }
            }
        } catch {
            await lifecycle.stopStream { try await stream.stopCapture() }
            if let microphone { _ = try? await microphone.stop() }
            if let camera { _ = try? await camera.stop() }
            if let systemAudio { _ = try? await systemAudio.stop() }
            _ = try? await screen.writer.finish(atHostTime: CMClockGetTime(CMClockGetHostTimeClock()).seconds)
            clearCapture()
            throw error
        }
    }

    func stop() async throws -> (cameraOffset: Double?, audioSources: [RecordedAudio]?, warning: String?) {
        guard let stream, let screenOutput else { throw MediaError.missingFrames }
        let stopTime = stoppedAt ?? CMClockGetTime(CMClockGetHostTimeClock()).seconds
        windowMonitor?.cancel()
        windowMonitor = nil
        // Stop all sources promptly, then drain and finalize their local writers.
        // No file depends on the capture service surviving the source's closure.
        async let cameraResult = finishCamera()
        async let microphoneResult = finishMicrophone()
        async let systemAudioResult = finishSystemAudio()
        await lifecycle.stopStream { try await stream.stopCapture() }
        async let screenTime = screenOutput.writer.finish(atHostTime: stopTime)
        var warnings: [String] = []
        var cameraTime: Double?
        switch await cameraResult {
        case .success(let time): cameraTime = time
        case .failure(let error): warnings.append("The screen recording was saved, but the camera recording failed: \(error.localizedDescription)")
        }
        let finishedMicrophone = await microphoneResult
        let finishedSystemAudio = await systemAudioResult
        defer { clearCapture() }
        let firstScreenTime = try await screenTime
        if case .interrupted(let message) = lifecycle.stopReason {
            warnings.insert("Recording stopped. The screen recording was saved. \(message)", at: 0)
        }
        var audioSources: [RecordedAudio] = []
        switch finishedSystemAudio {
        case .success(let output):
            if let time = output?.firstHostTime {
                audioSources.append(RecordedAudio(kind: .systemAudio, filename: "system-audio.m4a", offset: time - firstScreenTime))
            } else if systemAudio != nil {
                warnings.append("No system audio was captured. Check System Audio Recording permission. The other captured tracks have been kept.")
            }
            if let warning = output?.warning { warnings.append(warning) }
        case .failure(let error):
            warnings.append("System audio could not be finalized: \(error.localizedDescription). The other captured tracks have been kept.")
        }
        switch finishedMicrophone {
        case .success(let time):
            if let time {
                audioSources.append(RecordedAudio(kind: .microphone, filename: "microphone.m4a", offset: time - firstScreenTime))
            } else if microphone != nil {
                warnings.append("No microphone audio was captured. The other captured tracks have been kept.")
            }
        case .failure(let error):
            warnings.append("Microphone audio could not be finalized: \(error.localizedDescription). The other captured tracks have been kept.")
        }
        return (cameraTime.map { $0 - firstScreenTime }, audioSources,
                warnings.isEmpty ? nil : warnings.joined(separator: "\n\n"))
    }

    private func finishCamera() async -> Result<Double?, Error> {
        guard let camera else { return .success(nil) }
        do { return .success(try await camera.stop()) }
        catch { return .failure(error) }
    }

    private func finishMicrophone() async -> Result<Double?, Error> {
        guard let microphone else { return .success(nil) }
        do { return .success(try await microphone.stop()) }
        catch { return .failure(error) }
    }

    private func finishSystemAudio() async -> Result<SystemAudioRecorder.Output?, Error> {
        guard let systemAudio else { return .success(nil) }
        do { return .success(try await systemAudio.stop()) }
        catch { return .failure(error) }
    }

    private func clearCapture() {
        windowMonitor?.cancel()
        windowMonitor = nil
        stream = nil
        screenOutput = nil
        camera = nil
        microphone = nil
        systemAudio = nil
        capturedWindowID = nil
    }

    private func completeStart(_ result: Result<Void, Error>) {
        startTimeout?.cancel()
        startTimeout = nil
        startWaiter?.resume(with: result)
        startWaiter = nil
    }

    private func sourceDidClose() {
        stoppedAt = stoppedAt ?? CMClockGetTime(CMClockGetHostTimeClock()).seconds
        lifecycle.sourceDidClose()
    }

    private var sourceWindowIsGone: Bool {
        guard let capturedWindowID,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, capturedWindowID) as? [[String: Any]] else { return false }
        return windows.isEmpty
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor in
            guard self.stream === stream else { return }
            self.stoppedAt = self.stoppedAt ?? CMClockGetTime(CMClockGetHostTimeClock()).seconds
            // Quitting the source app can report a connection error instead of
            // an inactive stream. Closing that window is still an expected stop.
            if self.sourceWindowIsGone { self.lifecycle.sourceDidClose() }
            self.completeStart(.failure(error))
            self.lifecycle.streamDidStop(error: error)
        }
    }

    @available(macOS 15.2, *)
    nonisolated func streamDidBecomeInactive(_ stream: SCStream) {
        Task { @MainActor in
            guard self.stream === stream, self.capturedWindowID != nil else { return }
            self.sourceDidClose()
        }
    }
}
