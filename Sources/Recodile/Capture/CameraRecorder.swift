@preconcurrency import AVFoundation
import RecodileCore

/// All session and writer state is confined to one serial queue. Camera samples are
/// stored separately; their first host timestamp aligns them with the screen track.
final class CameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.recodile.camera", qos: .userInitiated)
    private let session = AVCaptureSession()
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var destination: URL?
    private var firstHostTime: Double?
    private var failure: Error?
    private var accepting = false

    func start(deviceID: String, to url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    guard let device = AVCaptureDevice(uniqueID: deviceID) else {
                        throw MediaError.captureFailed("The selected camera is no longer connected.")
                    }
                    let deviceInput = try AVCaptureDeviceInput(device: device)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .hd1280x720
                    guard self.session.canAddInput(deviceInput) else {
                        self.session.commitConfiguration()
                        throw MediaError.captureFailed("The camera is unavailable. Close other apps using it and try again.")
                    }
                    self.session.addInput(deviceInput)
                    let output = AVCaptureVideoDataOutput()
                    output.alwaysDiscardsLateVideoFrames = true
                    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                    output.setSampleBufferDelegate(self, queue: self.queue)
                    guard self.session.canAddOutput(output) else {
                        self.session.commitConfiguration()
                        throw MediaError.captureFailed("This camera doesn’t support video recording.")
                    }
                    self.session.addOutput(output)
                    self.session.commitConfiguration()
                    self.destination = url
                    self.accepting = true
                    self.session.startRunning()
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting, failure == nil, sampleBuffer.isValid else { return }
        do {
            if writer == nil {
                guard let destination, let format = sampleBuffer.formatDescription else { return }
                let dimensions = CMVideoFormatDescriptionGetDimensions(format)
                let writer = try AVAssetWriter(url: destination, fileType: .mov)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: Int(dimensions.width), AVVideoHeightKey: Int(dimensions.height),
                    AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 5_000_000]
                ])
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else { throw MediaError.exportUnavailable }
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? MediaError.missingFrames }
                writer.startSession(atSourceTime: sampleBuffer.presentationTimeStamp)
                let clock = session.synchronizationClock ?? CMClockGetHostTimeClock()
                firstHostTime = CMSyncConvertTime(sampleBuffer.presentationTimeStamp, from: clock, to: CMClockGetHostTimeClock()).seconds
                self.writer = writer
                self.input = input
            }
            if let input, input.isReadyForMoreMediaData, !input.append(sampleBuffer) {
                throw writer?.error ?? MediaError.missingFrames
            }
        } catch { failure = error }
    }

    func stop() async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.accepting = false
                self.session.stopRunning()
                if let error = self.failure {
                    self.writer?.cancelWriting()
                    continuation.resume(throwing: error)
                    return
                }
                guard let writer = self.writer, let firstHostTime = self.firstHostTime else {
                    continuation.resume(throwing: MediaError.missingFrames)
                    return
                }
                self.input?.markAsFinished()
                writer.finishWriting {
                    self.queue.async {
                        if self.writer?.status == .completed { continuation.resume(returning: firstHostTime) }
                        else { continuation.resume(throwing: self.writer?.error ?? MediaError.missingFrames) }
                    }
                }
            }
        }
    }
}
