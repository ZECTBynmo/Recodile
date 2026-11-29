@preconcurrency import AVFoundation
import Foundation

/// Copies borrowed Core Audio IO buffers into an owned, timestamped sample before
/// the device callback returns. Supports interleaved and planar PCM.
public final class AudioBufferSample: @unchecked Sendable {
    private let format: AudioStreamBasicDescription
    private let description: CMAudioFormatDescription

    public init(format: AudioStreamBasicDescription) throws {
        guard format.mFormatID == kAudioFormatLinearPCM, format.mSampleRate.isFinite,
              format.mSampleRate > 0, format.mBytesPerFrame > 0, format.mChannelsPerFrame > 0 else {
            throw MediaError.captureFailed("The system audio format is unsupported.")
        }
        self.format = format
        var asbd = format
        var description: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd,
            layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
            extensions: nil, formatDescriptionOut: &description)
        guard status == noErr, let description else {
            throw MediaError.captureFailed("The system audio format could not be prepared (\(status)).")
        }
        self.description = description
    }

    public func copy(_ buffers: UnsafePointer<AudioBufferList>, at time: CMTime) throws -> CMSampleBuffer? {
        let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: buffers))
        guard let first = list.first, first.mDataByteSize > 0, time.isNumeric else { return nil }
        let frames = Int(first.mDataByteSize / format.mBytesPerFrame)
        let expectedBuffers = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 ? Int(format.mChannelsPerFrame) : 1
        guard frames > 0, list.count == expectedBuffers,
              list.allSatisfy({ $0.mData != nil && $0.mDataByteSize == UInt32(frames) * format.mBytesPerFrame }) else {
            throw MediaError.captureFailed("The system audio buffer format changed during recording.")
        }
        var sample: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateWithPacketDescriptions(allocator: kCFAllocatorDefault,
            dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
            formatDescription: description, sampleCount: frames, presentationTimeStamp: time,
            packetDescriptions: nil, sampleBufferOut: &sample)
        guard status == noErr, let sample else {
            throw MediaError.captureFailed("System audio samples could not be prepared (\(status)).")
        }
        let copied = CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: kCFAllocatorSystemDefault,
            blockBufferMemoryAllocator: kCFAllocatorSystemDefault, flags: 0, bufferList: buffers)
        guard copied == noErr, CMSampleBufferSetDataReady(sample) == noErr else {
            throw MediaError.captureFailed("System audio samples could not be copied (\(copied)).")
        }
        return sample
    }
}
