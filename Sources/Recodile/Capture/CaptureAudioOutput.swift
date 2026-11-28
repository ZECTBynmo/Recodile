@preconcurrency import ScreenCaptureKit
@preconcurrency import AVFoundation
import RecodileCore

final class CaptureAudioOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let kind: TimelineSource.Kind
    let filename: String
    let writer: AudioSampleWriter
    init(kind: TimelineSource.Kind, directory: URL) {
        self.kind = kind
        filename = kind == .microphone ? "microphone.m4a" : "system-audio.m4a"
        writer = AudioSampleWriter(url: directory.appendingPathComponent(filename))
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard (kind == .microphone && type == .microphone) || (kind == .systemAudio && type == .audio) else { return }
        let host = CMSyncConvertTime(sampleBuffer.presentationTimeStamp,
                                    from: stream.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock())
        writer.append(sampleBuffer, hostTime: host.seconds)
    }
}
