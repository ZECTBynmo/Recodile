@preconcurrency import AVFoundation
import Foundation

/// Own the file writer so a ScreenCaptureKit service failure cannot discard the
/// frames already delivered to the app. All writer state lives on sampleQueue.
public final class ScreenSampleWriter: @unchecked Sendable {
    public let sampleQueue = DispatchQueue(label: "app.recodile.screen-writer", qos: .userInitiated)
    private let url: URL
    private let width: Int
    private let height: Int
    private let frameRate: Int
    private let onFailure: (@Sendable (Error) -> Void)?
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var firstHostTime: Double?
    private var lastHostTime: Double?
    private var lastSample: CMSampleBuffer?
    private var failure: Error?
    private var finished = false

    public init(url: URL, width: Int, height: Int, frameRate: Int,
                onFailure: (@Sendable (Error) -> Void)? = nil) {
        self.url = url
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.onFailure = onFailure
    }

    public func append(_ sample: CMSampleBuffer, hostTime: Double) {
        dispatchPrecondition(condition: .onQueue(sampleQueue))
        guard !finished, failure == nil, sample.isValid, CMSampleBufferDataIsReady(sample),
              sample.presentationTimeStamp.isNumeric, hostTime.isFinite,
              CMSampleBufferGetImageBuffer(sample) != nil else { return }
        do {
            if writer == nil {
                let writer = try AVAssetWriter(url: url, fileType: .mp4)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                    AVVideoCodecKey: AVVideoCodecType.h264,
                    AVVideoWidthKey: width, AVVideoHeightKey: height,
                    AVVideoCompressionPropertiesKey: [
                        AVVideoAverageBitRateKey: max(2_000_000, width * height * 6),
                        AVVideoExpectedSourceFrameRateKey: frameRate,
                        AVVideoMaxKeyFrameIntervalKey: frameRate * 2
                    ]
                ], sourceFormatHint: sample.formatDescription)
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else { throw MediaError.exportUnavailable }
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? MediaError.missingFrames }
                writer.startSession(atSourceTime: sample.presentationTimeStamp)
                self.writer = writer
                self.input = input
                firstHostTime = hostTime
            }
            // Dropping a video frame under backpressure is preferable to losing
            // the take. The last accepted frame still spans the elapsed time.
            guard let input, input.isReadyForMoreMediaData else { return }
            guard input.append(sample) else { throw writer?.error ?? MediaError.missingFrames }
            lastSample = sample
            lastHostTime = hostTime
        } catch {
            failure = error
            onFailure?(error)
        }
    }

    /// Drains delivered frames and extends a static final frame to the stop time.
    /// Returns the first frame's host time for alignment with audio and camera.
    public func finish(atHostTime stopTime: Double) async throws -> Double {
        try await withCheckedThrowingContinuation { continuation in
            sampleQueue.async {
                guard !self.finished else {
                    continuation.resume(throwing: MediaError.captureFailed("This screen recording has already been finalized."))
                    return
                }
                self.finished = true
                if let failure = self.failure {
                    self.writer?.cancelWriting()
                    continuation.resume(throwing: failure)
                    return
                }
                guard let writer = self.writer, let input = self.input,
                      let firstHostTime = self.firstHostTime, let lastHostTime = self.lastHostTime,
                      let lastSample = self.lastSample else {
                    continuation.resume(throwing: MediaError.missingFrames)
                    return
                }
                let frameDuration = CMTime(value: 1, timescale: Int32(self.frameRate))
                let elapsed = max(frameDuration.seconds, stopTime - lastHostTime)
                let endTime = lastSample.presentationTimeStamp + CMTime(seconds: elapsed, preferredTimescale: 60_000)
                let tailTime = endTime - frameDuration
                if tailTime > lastSample.presentationTimeStamp, input.isReadyForMoreMediaData {
                    var timing = CMSampleTimingInfo(duration: frameDuration, presentationTimeStamp: tailTime, decodeTimeStamp: .invalid)
                    var tail: CMSampleBuffer?
                    let status = CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault,
                        sampleBuffer: lastSample, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                        sampleBufferOut: &tail)
                    if status != noErr || tail == nil || !input.append(tail!) {
                        writer.cancelWriting()
                        continuation.resume(throwing: writer.error ?? MediaError.missingFrames)
                        return
                    }
                }
                self.lastSample = nil
                writer.endSession(atSourceTime: endTime)
                input.markAsFinished()
                writer.finishWriting {
                    self.sampleQueue.async {
                        if self.writer?.status == .completed { continuation.resume(returning: firstHostTime) }
                        else { continuation.resume(throwing: self.writer?.error ?? MediaError.missingFrames) }
                    }
                }
            }
        }
    }
}
