import SwiftUI
import RecodileCore

/// A permanent transport, separate from the video surface and the timeline's editing tools.
struct PreviewTransportView: View {
    @ObservedObject var model: AppModel
    private var duration: Double { model.project?.duration ?? 0 }
    private var fps: Int { model.recording?.frameRate ?? 30 }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Text(TimeLabel.timecode(model.playhead, fps: fps)).foregroundStyle(.primary)
                    .accessibilityLabel("Current time \(TimeLabel.timecode(model.playhead, fps: fps))")
                Slider(value: Binding(get: { min(model.playhead, duration) }, set: { model.seekAndReveal($0) }), in: 0...max(0.001, duration))
                    .accessibilityLabel("Seek recording").help("Scrub the entire recording")
                Text(TimeLabel.timecode(duration, fps: fps)).foregroundStyle(.secondary)
            }.font(.system(size: 11, design: .monospaced)).monospacedDigit()
            HStack(spacing: 6) {
                Button { model.setPreviewMuted(!model.previewMuted) } label: {
                    Image(systemName: model.previewMuted ? "speaker.slash" : "speaker.wave.2").frame(width: 28, height: 28)
                }.help("Mute preview only").accessibilityLabel(model.previewMuted ? "Unmute preview" : "Mute preview")
                Menu {
                    ForEach([Float(0.5), 1, 1.5, 2], id: \.self) { speed in
                        Button("\(speed.formatted())×") { model.setPlaybackSpeed(speed) }
                    }
                } label: { Text("\(model.playbackSpeed.formatted())×").font(.system(size: 11, weight: .medium)).frame(width: 30) }
                    .menuIndicator(.hidden).fixedSize().help("Preview speed").accessibilityLabel("Preview speed")
                Spacer(minLength: 12)
                transportButton("backward.end.fill", "Go to start", "Go to start (Home)") { model.seekAndReveal(0) }
                transportButton("backward.frame", "Previous frame", "Previous frame (←) · Hold Shift for one second") { model.stepFrames(-1) }
                Button { model.togglePlayback() } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold)).frame(width: 42, height: 30)
                        .foregroundStyle(.white).background(recorderAccent, in: RoundedRectangle(cornerRadius: 8))
                }.help("Play / pause (Space)").accessibilityLabel(model.isPlaying ? "Pause recording" : "Play recording")
                    .disabled(model.preparingPreview || model.player == nil)
                transportButton("forward.frame", "Next frame", "Next frame (→) · Hold Shift for one second") { model.stepFrames(1) }
                transportButton("forward.end.fill", "Go to end", "Go to end (End)") { model.seekAndReveal(duration) }
                Spacer(minLength: 12)
                Text("\(fps) fps").font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 70, alignment: .trailing)
            }.buttonStyle(.plain)
        }.disabled(!model.canNavigateTimeline)
    }
    private func transportButton(_ icon: String, _ label: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 13)).frame(width: 28, height: 28).contentShape(Rectangle()) }
            .accessibilityLabel(label).help(help)
    }
}
