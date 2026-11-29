@preconcurrency import AVFoundation
import RecodileCore

/// Keep microphone lifetime independent of ScreenCaptureKit's window stream.
/// Session operations, sample delivery, and the writer share one serial queue.
final class MicrophoneRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let writer: AudioSampleWriter
    private var accepting = false

    init(to url: URL) { writer = AudioSampleWriter(url: url) }

    func start(deviceID: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writer.sampleQueue.async {
                do {
                    guard let device = AVCaptureDevice(uniqueID: deviceID) else {
                        throw MediaError.captureFailed("The selected microphone is disconnected.")
                    }
                    let input = try AVCaptureDeviceInput(device: device)
                    guard self.session.canAddInput(input) else {
                        throw MediaError.captureFailed("The selected microphone is unavailable.")
                    }
                    self.session.addInput(input)
                    guard self.session.canAddOutput(self.output) else {
                        throw MediaError.captureFailed("Audio capture is unavailable for this microphone.")
                    }
                    self.output.setSampleBufferDelegate(self, queue: self.writer.sampleQueue)
                    self.session.addOutput(self.output)
                    self.accepting = true
                    self.session.startRunning()
                    guard self.session.isRunning else {
                        throw MediaError.captureFailed("The microphone could not start. Check its connection and permissions.")
                    }
                    continuation.resume()
                } catch {
                    self.accepting = false
                    self.session.stopRunning()
                    self.output.setSampleBufferDelegate(nil, queue: nil)
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting else { return }
        let time = CMSyncConvertTime(sampleBuffer.presentationTimeStamp,
            from: session.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock())
        writer.append(sampleBuffer, hostTime: time.seconds)
    }

    func stop() async throws -> Double? {
        await withCheckedContinuation { continuation in
            writer.sampleQueue.async {
                self.accepting = false
                self.session.stopRunning()
                self.output.setSampleBufferDelegate(nil, queue: nil)
                continuation.resume()
            }
        }
        return try await writer.finish()
    }
}
