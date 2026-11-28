import SwiftUI
import RecodileCore

final class CompactRecorderPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct CompactRecorderView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            BrandMark(size: 25)
                .help("Drag to move the recorder")
            sourceMenu
            Divider().frame(height: 30)
            deviceMenu("Microphone", symbol: model.options.microphoneID == "off" ? "mic.slash" : "mic",
                       selection: $model.options.microphoneID,
                       devices: model.microphones.map { ($0.uniqueID, $0.localizedName) })
            deviceMenu("Camera", symbol: model.options.cameraID == "off" ? "video.slash" : "video",
                       selection: $model.options.cameraID,
                       devices: model.cameras.map { ($0.uniqueID, $0.localizedName) })
            Button { model.options.systemAudio.toggle() } label: {
                Image(systemName: model.options.systemAudio ? "speaker.wave.2" : "speaker.slash")
                    .frame(width: 30, height: 36)
                    .foregroundStyle(model.options.systemAudio ? recorderAccent : .secondary)
            }
            .help("System audio: \(model.options.systemAudio ? "on" : "off")")
            .accessibilityLabel("System audio")
            .accessibilityValue(model.options.systemAudio ? "On" : "Off")
            .disabled(model.phase != .setup)
            optionsMenu
            Divider().frame(height: 30)
            Button { model.toggleRecorderMode() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .frame(width: 30, height: 36)
            }
            .help("Show full recorder (⇧⌘M)")
            .accessibilityLabel("Show full recorder")
            .disabled(model.phase != .setup)
            Spacer(minLength: 0)
            recordControl.frame(width: 112)
            Button { model.hideUI() } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .medium))
                    .frame(width: 22, height: 36).foregroundStyle(.secondary)
            }
            .help("Hide to menu bar — Recodile keeps running")
            .accessibilityLabel("Hide to menu bar")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .frame(width: 752, height: 64)
        .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.10), lineWidth: 1))
        .tint(recorderAccent)
        .alert("Something needs attention", isPresented: Binding(
            get: { model.errorMessage != nil && model.isCompact },
            set: { if !$0 { model.errorMessage = nil } })) {
                Button("OK", role: .cancel) { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(CaptureKind.allCases) { kind in
                Menu {
                    let sources = kind == .window ? model.windows : model.displays
                    if sources.isEmpty { Text(model.hasScreenPermission ? "No sources available" : "Allow screen recording first") }
                    ForEach(sources) { source in
                        Button {
                            model.selectCaptureSource(source.id, kind: kind)
                            if kind == .area { Task { await model.selectRegion() } }
                        } label: {
                            let name = source.window == nil ? source.name : "\(source.detail) — \(source.name)"
                            if model.options.kind == kind && model.options.sourceID == source.id {
                                Label(name, systemImage: "checkmark")
                            } else { Text(name) }
                        }
                    }
                } label: { Label(kind.rawValue, systemImage: kind.symbol) }
            }
            if model.options.kind == .area, model.selectedSource != nil {
                Divider()
                Button("Change area…") { Task { await model.selectRegion() } }
            }
            Divider()
            Button("Refresh sources") { Task { await model.refreshSources() } }
        } label: {
            Label("\(model.options.kind.rawValue) · \(sourceDetail)", systemImage: model.options.kind.symbol)
                .font(.system(size: 12, weight: .medium)).lineLimit(1)
        }
        .menuStyle(.borderlessButton).frame(width: 190, height: 36).tint(.primary)
        .help(model.selectedSource?.name ?? "Choose a capture source")
        .accessibilityLabel("Capture source")
        .disabled(model.phase != .setup)
    }

    private var sourceDetail: String {
        guard model.hasScreenPermission else { return "Screen access needed" }
        if model.options.kind == .area {
            if let region = model.options.region { return "\(Int(region.width)) × \(Int(region.height)) area" }
            return "Select an area"
        }
        return model.selectedSource?.name ?? "Choose a source"
    }

    private func deviceMenu(_ title: String, symbol: String, selection: Binding<String>, devices: [(String, String)]) -> some View {
        let name = devices.first { $0.0 == selection.wrappedValue }?.1 ?? "Off"
        return Menu {
            Picker(title, selection: selection) {
                Text("Off").tag("off")
                ForEach(devices, id: \.0) { id, name in Text(name).tag(id) }
            }.pickerStyle(.inline)
        } label: {
            Label(selection.wrappedValue == "off" ? "Off" : "On", systemImage: symbol)
                .font(.system(size: 12, weight: .medium))
        }
        .menuStyle(.borderlessButton).frame(width: 76, height: 36)
        .tint(selection.wrappedValue == "off" ? .primary : recorderAccent)
        .help("\(title): \(name)").accessibilityLabel(title)
        .disabled(model.phase != .setup)
    }

    private var optionsMenu: some View {
        Menu {
            Toggle("Show cursor", isOn: $model.options.showsCursor)
            Toggle("Highlight clicks", isOn: $model.options.showClicks)
            Toggle("3-second countdown", isOn: $model.options.countdown)
            Picker("Frame rate", selection: $model.options.frameRate) {
                Text("30 fps").tag(30)
                Text("60 fps").tag(60)
            }
            Divider()
            Button("Screen recording permissions…") { model.openPrivacySettings() }
        } label: {
            Image(systemName: "slider.horizontal.3").frame(width: 30, height: 36)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(.primary)
        .help("Recording options").accessibilityLabel("Recording options")
        .disabled(model.phase != .setup)
    }

    @ViewBuilder private var recordControl: some View {
        if model.phase == .countdown {
            Button { model.cancelCountdown() } label: {
                HStack(spacing: 6) {
                    Text("\(model.countdownRemaining)").monospacedDigit().fontWeight(.bold)
                    Text("Cancel")
                }.frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            .accessibilityLabel("Cancel countdown")
        } else if model.phase != .setup {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting…").font(.system(size: 12))
            }
        } else {
            Button {
                if !model.hasScreenPermission {
                    Task { await model.refreshSources(requestPermission: true) }
                } else if model.options.kind == .area && model.options.region == nil {
                    Task { await model.selectRegion() }
                } else { model.beginRecording() }
            } label: {
                Label(!model.hasScreenPermission ? "Allow access" : needsRegion ? "Select area" : "Record",
                      systemImage: !model.hasScreenPermission ? "lock.open" : needsRegion ? "viewfinder" : "record.circle")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.hasScreenPermission && model.selectedSource == nil)
            .accessibilityLabel(!model.hasScreenPermission ? "Allow screen recording" : needsRegion ? "Select area" : "Start recording")
        }
    }

    private var needsRegion: Bool { model.options.kind == .area && model.options.region == nil }
}
