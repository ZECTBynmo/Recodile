import SwiftUI
import AVFoundation

@MainActor
final class TestTone: ObservableObject {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let buffer: AVAudioPCMBuffer

    init() {
        let rate = 48_000.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 2))!
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(buffer.frameLength) {
            buffer.floatChannelData![0][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / rate) * 0.04)
        }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func play() {
        // A finite buffer stops on the audio render thread after two seconds,
        // even if the UI, automation, or main thread stops responding.
        player.stop()
        player.scheduleBuffer(buffer)
        do { try engine.start(); player.play() }
        catch { engine.stop() }
    }

    func stop() { player.stop(); engine.stop() }
}

// A separate animated window for manual capture QA, without recording personal content.
@main
struct CaptureCheck: App {
    private let start = Date()
    @StateObject private var tone = TestTone()
    var body: some Scene {
        Window("Recodile capture check", id: "capture-check") {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let seconds = context.date.timeIntervalSince(start)
                VStack(alignment: .leading, spacing: 20) {
                    Text("Recodile").font(.system(size: 42, weight: .bold, design: .rounded))
                    Text("Capture → Preview → Export").font(.title2)
                    Text(String(format: "%.1f seconds", seconds)).font(.system(size: 28, design: .monospaced))
                    GeometryReader { geometry in
                        Circle().fill(.white).frame(width: 52, height: 52)
                            .offset(x: (sin(seconds * 1.8) + 1) / 2 * (geometry.size.width - 52))
                    }.frame(height: 60)
                    Text("Animated capture check · 30 fps").foregroundStyle(.white.opacity(0.7))
                    Button("Play 2-second test tone") { tone.play() }
                }
                .padding(48).frame(width: 640, height: 360, alignment: .leading)
                .foregroundStyle(.white).background(Color(red: 0.30, green: 0.22, blue: 0.70))
            }
            .onDisappear { tone.stop() }
        }.windowResizability(.contentSize)
    }
}
