@preconcurrency import AVFoundation
import Foundation

/// One AAC sidecar per capture stream. append must run on sampleQueue; finish drains it.
public final class AudioSampleWriter: @unchecked Sendable {
    public let sampleQueue: DispatchQueue
    private let url: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var firstHostTime: Double?
    private var failure: Error?
    private var finished = false

    public init(url: URL) {
        self.url = url
        sampleQueue = DispatchQueue(label: "app.recodile.audio.\(UUID().uuidString)", qos: .userInitiated)
    }

    public func append(_ sample: CMSampleBuffer, hostTime: Double) {
        dispatchPrecondition(condition: .onQueue(sampleQueue))
        guard !finished, failure == nil, sample.isValid, CMSampleBufferDataIsReady(sample),
              sample.presentationTimeStamp.isNumeric, hostTime.isFinite,
              CMSampleBufferGetNumSamples(sample) > 0 else { return }
        do {
            if writer == nil {
                guard let format = sample.formatDescription,
                      let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else {
                    throw MediaError.captureFailed("The audio stream has an unsupported format.")
                }
                let writer = try AVAssetWriter(url: url, fileType: .m4a)
                let channels = min(2, max(1, Int(asbd.mChannelsPerFrame)))
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                    AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels * 96_000
                ], sourceFormatHint: format)
                input.expectsMediaDataInRealTime = true
                guard writer.canAdd(input) else { throw MediaError.exportUnavailable }
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? MediaError.exportUnavailable }
                writer.startSession(atSourceTime: sample.presentationTimeStamp)
                self.writer = writer; self.input = input; firstHostTime = hostTime
            }
            guard let input, input.isReadyForMoreMediaData else {
                throw MediaError.captureFailed("The independent audio encoder couldn’t keep up with capture.")
            }
            guard input.append(sample) else { throw writer?.error ?? MediaError.exportUnavailable }
        } catch { failure = error }
    }

    public func finish() async throws -> Double? {
        try await withCheckedThrowingContinuation { continuation in
            sampleQueue.async {
                guard !self.finished else {
                    continuation.resume(throwing: MediaError.captureFailed("This audio stream has already been finalized.")); return
                }
                self.finished = true
                if let failure = self.failure {
                    self.writer?.cancelWriting(); continuation.resume(throwing: failure); return
                }
                guard let writer = self.writer else { continuation.resume(returning: nil); return }
                self.input?.markAsFinished()
                writer.finishWriting {
                    self.sampleQueue.async {
                        if self.writer?.status == .completed { continuation.resume(returning: self.firstHostTime) }
                        else { continuation.resume(throwing: self.writer?.error ?? MediaError.exportUnavailable) }
                    }
                }
            }
        }
    }
}
