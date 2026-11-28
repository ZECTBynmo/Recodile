import SwiftUI
import RecodileCore

struct ClipInspector: View {
    @ObservedObject var model: AppModel
    let clip: TimelineClip
    let track: TimelineTrack
    @State private var draft: TimelineClip
    @State private var trackVolume: Double

    init(model: AppModel, clip: TimelineClip, track: TimelineTrack) {
        self.model = model; self.clip = clip; self.track = track
        _draft = State(initialValue: clip); _trackVolume = State(initialValue: track.volume)
    }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(track.name, systemImage: track.kind == .audio ? "waveform" : "video")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("\(TimeLabel.timecode(clip.start, fps: model.recording?.frameRate ?? 30)) → \(TimeLabel.timecode(clip.end, fps: model.recording?.frameRate ?? 30))")
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    if track.kind == .audio {
                        HStack {
                            Toggle("Mute", isOn: Binding(get: { track.isMuted }, set: { model.updateTrack(track.id, mute: $0) }))
                            Toggle("Solo", isOn: Binding(get: { track.isSolo }, set: { model.updateTrack(track.id, solo: $0) }))
                        }.toggleStyle(.checkbox).font(.system(size: 12))
                        VStack(alignment: .leading, spacing: 6) {
                            HStack { Text("Track volume"); Spacer(); Text("\(Int(trackVolume * 100))%").foregroundStyle(.secondary).monospacedDigit() }
                            Slider(value: $trackVolume, in: 0...2, onEditingChanged: { editing in
                                if !editing { model.updateTrack(track.id, volume: trackVolume) }
                            }).accessibilityLabel("Track volume")
                        }.font(.system(size: 11))
                        HStack(spacing: 8) {
                            Text("Clip gain")
                            Slider(value: $draft.volume, in: 0...2).accessibilityLabel("Clip gain")
                            Text("\(Int(draft.volume * 100))%").monospacedDigit().frame(width: 34)
                        }.font(.system(size: 11))
                        HStack(spacing: 12) {
                            fadeField("Fade in", value: $draft.fadeIn)
                            fadeField("Fade out", value: $draft.fadeOut)
                        }
                        Divider()
                    }
                    HStack { Text("Timing").fontWeight(.semibold); Spacer(); Text("seconds").foregroundStyle(.secondary) }.font(.system(size: 11))
                    timeField("Position", value: $draft.start)
                    timeField("Source in", value: $draft.sourceStart)
                    timeField("Duration", value: $draft.duration)
                }.padding(16)
            }
            if draft != clip {
                Divider()
                HStack {
                    Button("Revert") { draft = clip }
                    Spacer()
                    Button("Apply Changes") { model.updateClip(draft) }.buttonStyle(.borderedProminent)
                }.controlSize(.small).padding(12)
            }
        }.disabled(!model.canEdit)
            .onChange(of: clip) { _, next in draft = next }
            .onChange(of: track) { _, next in trackVolume = next.volume }
    }
    private func fadeField(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(label, value: value, format: .number.precision(.fractionLength(2)))
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Clip \(label.lowercased())")
                    .onSubmit { model.updateClip(draft) }
                Text("s").foregroundStyle(.secondary)
            }
        }.font(.system(size: 11))
    }
    private func timeField(_ label: String, value: Binding<Double>) -> some View {
        HStack {
            Text(label).font(.system(size: 11)).frame(width: 64, alignment: .leading)
            TextField(label, value: value, format: .number.precision(.fractionLength(3)))
                .textFieldStyle(.roundedBorder).font(.system(size: 11, design: .monospaced))
                .accessibilityLabel("Clip \(label.lowercased())")
                .onSubmit { model.updateClip(draft) }
        }
    }
}
