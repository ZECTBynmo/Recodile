import SwiftUI
import RecodileCore

struct CaptureSetupView: View {
    @ObservedObject var model: AppModel
    @State private var optionsPresented = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                sourceControls
                deviceControls
                if let issue = model.captureDeviceIssue ?? model.microphoneMeterError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle")
                        Text(issue).lineLimit(2)
                        Spacer(minLength: 8)
                        if model.needsDevicePermission {
                            Button("Check Access…") { model.openDevicePrivacySettings() }
                        }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            .disabled(model.phase != .setup)
            Divider()
            VStack(spacing: 12) {
                preview
                previewStatus
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sourceControls: some View {
        HStack(spacing: 12) {
            Picker("Capture type", selection: Binding(get: { model.options.kind }, set: model.selectCaptureKind)) {
                ForEach(CaptureKind.allCases) { kind in
                    Label(kind.rawValue, systemImage: kind.symbol).tag(kind)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 224)
            Menu {
                if model.availableSources.isEmpty { Text("No sources available") }
                ForEach(model.availableSources) { source in
                    Button { model.selectCaptureSource(source.id) } label: {
                        let title = source.window == nil ? source.name : "\(source.detail) — \(source.name)"
                        if source.id == model.options.sourceID { Label(title, systemImage: "checkmark") }
                        else { Text(title) }
                    }
                }
            } label: {
                menuLabel(symbol: model.options.kind == .window ? "macwindow" : "display",
                          value: model.selectedSource?.name ?? (model.options.sourceID == nil ? "Choose a source" : "Source unavailable"))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).tint(.primary)
            .accessibilityElement(children: .combine).accessibilityLabel("Capture source")
            .help(model.selectedSource.map { "\($0.detail) — \($0.name)" } ?? "Choose a source to record")
            .disabled(!model.hasScreenPermission)
            if model.options.kind == .area {
                Button { Task { await model.selectRegion() } } label: {
                    Label(model.options.region == nil ? "Select Area…" : "Change Area…", systemImage: "viewfinder")
                }
                .controlSize(.large).disabled(model.selectedSource == nil)
            }
            Button { Task { await model.refreshSources() } } label: {
                Image(systemName: "arrow.clockwise").frame(width: 28, height: 32)
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Refresh sources and preview").accessibilityLabel("Refresh capture sources")
            .disabled(model.loadingSources)
        }
    }

    private var deviceControls: some View {
        HStack(spacing: 12) {
            deviceMenu("Camera", symbol: "video", selection: $model.options.cameraID,
                       devices: model.cameras.map { ($0.uniqueID, $0.localizedName) })
            deviceMenu("Mic", symbol: "mic", selection: $model.options.microphoneID,
                       devices: model.microphones.map { ($0.uniqueID, $0.localizedName) })
            if model.options.microphoneID != "off" {
                InputLevelMeter(level: model.microphoneLevel, active: model.microphoneMeterActive)
                    .help(model.microphoneMeterActive ? "Microphone input level — audio is not saved until you record" : "Preparing microphone input")
            }
            Toggle("System audio", isOn: $model.options.systemAudio)
                .toggleStyle(.switch).controlSize(.small).fixedSize()
            Divider().frame(height: 24)
            Button { optionsPresented.toggle() } label: {
                    Label("Recording Options", systemImage: "slider.horizontal.3")
                    .frame(height: 32)
            }
            .buttonStyle(.plain).fixedSize().foregroundStyle(.primary)
            .accessibilityLabel("Recording Options")
            .help("Recording Options: \(optionsSummary)")
            .popover(isPresented: $optionsPresented, arrowEdge: .bottom) {
                RecordingOptionsView(options: $model.options)
            }
        }
        .font(.system(size: 13))
    }

    private func deviceMenu(_ title: String, symbol: String, selection: Binding<String>, devices: [(String, String)]) -> some View {
        let name = selection.wrappedValue == "off" ? "Off" : devices.first { $0.0 == selection.wrappedValue }?.1 ?? "Disconnected"
        return Menu {
            Picker(title == "Mic" ? "Microphone" : title, selection: selection) {
                Text("Off").tag("off")
                ForEach(devices, id: \.0) { id, name in Text(name).tag(id) }
            }.pickerStyle(.inline)
        } label: {
            menuLabel(symbol: symbol, title: title, value: name)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).tint(.primary)
        .accessibilityElement(children: .combine).accessibilityLabel(title == "Mic" ? "Microphone" : title)
        .help("\(title): \(name)")
    }

    private func menuLabel(symbol: String, title: String? = nil, value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
            if let title { Text(title).foregroundStyle(.secondary) }
            Text(value).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 2)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 34)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.12)))
        .contentShape(Rectangle())
    }

    private var preview: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .textBackgroundColor))
            if !model.hasScreenPermission {
                previewMessage("Allow Screen Recording", detail: "Give Recodile access to preview and record the source you choose.", symbol: "display.badge.shield.checkmark") {
                    HStack {
                        Button("Allow Access") { Task { await model.refreshSources(requestPermission: true) } }
                            .buttonStyle(.borderedProminent)
                        Button("Open System Settings") { model.openPrivacySettings() }
                    }
                }
            } else if let error = model.sourceLoadError {
                previewMessage("Sources unavailable", detail: "Recodile couldn’t load your displays and windows. Refresh to try again.", symbol: "exclamationmark.rectangle") {
                    Button("Refresh Sources") { Task { await model.refreshSources() } }.help(error)
                }
            } else if model.selectedSource == nil {
                if model.loadingSources {
                    loadingPreview("Finding capture sources…")
                } else {
                    previewMessage(model.options.sourceID == nil ? "Choose a capture source" : "Source unavailable",
                                   detail: model.options.sourceID == nil ? "Select a display, window, or area using the controls above." : "This source is no longer available. Choose another source above to continue.",
                                   symbol: model.options.kind.symbol) {
                        Button("Refresh Sources") { Task { await model.refreshSources() } }
                    }
                }
            } else if model.options.kind == .area && model.options.region == nil {
                previewMessage("Select an area", detail: "Drag a rectangle on the selected display to choose exactly what to record.", symbol: "viewfinder") {
                    Button("Select Area…") { Task { await model.selectRegion() } }.buttonStyle(.borderedProminent)
                }
            } else if let thumbnail = model.thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFit().padding(16)
                    .accessibilityLabel("Selected capture source preview")
            } else if let error = model.thumbnailError {
                previewMessage("Preview unavailable", detail: "The selected source couldn’t be previewed. You can retry or start recording this source.", symbol: "rectangle.slash") {
                    Button("Retry Preview") { Task { await model.refreshThumbnail() } }.help(error)
                }
            } else {
                loadingPreview("Loading preview…")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 280)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08)))
    }

    private func loadingPreview(_ title: String) -> some View {
        VStack(spacing: 14) { ProgressView().controlSize(.regular); Text(title).foregroundStyle(.secondary) }
    }

    private func previewMessage<Actions: View>(_ title: String, detail: String, symbol: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
            VStack(spacing: 8) {
                Text(title).font(.system(size: 18, weight: .semibold))
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            actions().controlSize(.large).padding(.top, 4)
        }
        .frame(maxWidth: 360).padding(24)
    }

    private var previewStatus: some View {
        HStack(spacing: 12) {
            if let dimensions = model.captureDimensions, model.thumbnail != nil {
                Label("\(Int(dimensions.width)) × \(Int(dimensions.height))", systemImage: model.options.kind.symbol)
            } else {
                Text(model.canRecord ? "Ready to record" : model.options.kind == .area && model.options.region == nil ? "Select an area to continue" : "Choose a source and check access")
            }
            Spacer(minLength: 12)
            Text(optionsSummary).lineLimit(1)
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    private var optionsSummary: String {
        "\(model.options.frameRate) fps · Cursor \(model.options.showsCursor ? "on" : "off") · Clicks \(model.options.showClicks ? "on" : "off") · \(model.options.countdown ? "3s countdown" : "No countdown")"
    }
}

private struct RecordingOptionsView: View {
    @Binding var options: CaptureOptions
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Recording Options").font(.headline)
            VStack(spacing: 14) {
                option("Show cursor", value: $options.showsCursor)
                option("Highlight clicks", value: $options.showClicks)
                option("3-second countdown", value: $options.countdown)
            }
            Divider()
            HStack {
                Text("Frame rate")
                Spacer()
                Picker("Frame rate", selection: $options.frameRate) {
                    Text("30 fps").tag(30)
                    Text("60 fps").tag(60)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 142)
            }
            Text("Original recordings are saved automatically on this Mac.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 13)).padding(20).frame(width: 312)
        .tint(recorderAccent)
    }

    private func option(_ title: String, value: Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch).controlSize(.small) }
    }
}

private struct InputLevelMeter: View {
    var level: Float
    var active: Bool
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<8) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(active && level > Float(index) / 8 ? recorderAccent : Color.primary.opacity(0.12))
                    .frame(width: 3, height: 6 + CGFloat(index) * 2)
            }
        }
        .frame(width: 38, height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Microphone input level")
        .accessibilityValue(active ? "\(Int(level * 100)) percent" : "Preparing")
    }
}
