@preconcurrency import AVFoundation
import RecodileCore

/// A short-lived input meter. It never writes audio or routes it to speakers.
/// All session operations and callbacks run on the same serial queue.
final class MicrophoneMonitor: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.recodile.input-meter", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var onLevel: (@Sendable (Float) -> Void)?
    private var lastUpdate: Double = 0

    func start(deviceID: String, onLevel: @escaping @Sendable (Float) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                self.session?.stopRunning()
                self.session = nil
                do {
                    guard let device = AVCaptureDevice(uniqueID: deviceID) else {
                        throw MediaError.captureFailed("The selected microphone is disconnected.")
                    }
                    let session = AVCaptureSession()
                    let input = try AVCaptureDeviceInput(device: device)
                    let output = AVCaptureAudioDataOutput()
                    guard session.canAddInput(input) else {
                        throw MediaError.captureFailed("The selected microphone is unavailable.")
                    }
                    session.addInput(input)
                    guard session.canAddOutput(output) else {
                        throw MediaError.captureFailed("Input metering is unavailable for this microphone.")
                    }
                    output.setSampleBufferDelegate(self, queue: self.queue)
                    session.addOutput(output)
                    self.onLevel = onLevel
                    self.lastUpdate = 0
                    self.session = session
                    session.startRunning()
                    guard session.isRunning else {
                        throw MediaError.captureFailed("The microphone could not start. Check its connection and permissions.")
                    }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.onLevel = nil
                self.session?.stopRunning()
                self.session = nil
                continuation.resume()
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = CMClockGetTime(CMClockGetHostTimeClock()).seconds
        guard now - lastUpdate >= 0.1 else { return }
        lastUpdate = now
        let decibels = connection.audioChannels.map(\.averagePowerLevel).max() ?? -160
        onLevel?(max(0, min(1, (decibels + 60) / 60)))
    }
}
