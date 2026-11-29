import SwiftUI
import RecodileCore

struct AppearanceInspector: View {
    @ObservedObject var model: AppModel
    @State private var category: Backdrop.Category = .colors
    @State private var customThumbnail: NSImage?
    private var backdrop: Backdrop { model.project?.backdrop ?? .none }
    private var style: VideoFrameStyle { model.project?.frameStyle ?? VideoFrameStyle() }
    private var shortEdge: Double { Double(max(1, min(model.recording?.width ?? 1080, model.recording?.height ?? 1080))) }
    private static let thumbnails: [Backdrop: NSImage] = Dictionary(uniqueKeysWithValues: Backdrop.allCases.filter { $0 != .image }.compactMap {
        guard let image = try? BackgroundArtwork.image($0, size: CGSize(width: 240, height: 150)) else { return nil }
        return ($0, NSImage(cgImage: image, size: CGSize(width: 240, height: 150)))
    })

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("APPEARANCE").font(.system(size: 10, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
            Picker("Background type", selection: $category) {
                ForEach(Backdrop.Category.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                ForEach(Backdrop.allCases.filter { $0.category == category && ($0 != .image || model.project?.wallpaperFilename != nil) }) { preset in
                    Button {
                        model.changeProject {
                            if $0.framing == nil, preset != .none { $0.frameStyle = VideoFrameStyle() }
                            $0.backdrop = preset
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            ZStack {
                                Color(nsColor: .controlBackgroundColor)
                                if let image = preset == .image ? customThumbnail : Self.thumbnails[preset] {
                                    Image(nsImage: image).resizable().scaledToFill()
                                }
                                if preset == .none { Image(systemName: "nosign").foregroundStyle(.white.opacity(0.8)) }
                            }
                            .frame(height: 56).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(backdrop == preset ? recorderAccent : .primary.opacity(0.15), lineWidth: backdrop == preset ? 2 : 1))
                            Text(preset.rawValue).font(.system(size: 11, weight: backdrop == preset ? .semibold : .regular))
                                .foregroundStyle(backdrop == preset ? .primary : .secondary)
                        }
                    }.buttonStyle(.plain).accessibilityLabel("\(preset.rawValue) background")
                        .accessibilityAddTraits(backdrop == preset ? .isSelected : [])
                }
            }
            if category == .wallpapers {
                Button { Task { await model.importWallpaper() } } label: {
                    Label(model.isImportingWallpaper ? "Adding image…" : "Choose Image…", systemImage: "photo.badge.plus")
                        .frame(maxWidth: .infinity)
                }.disabled(model.isImportingWallpaper)
                Text("Images are saved with this recording.").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Divider()
            VStack(spacing: 14) {
                adjustment("Padding", value: style.padding * 100, range: 0...30, label: "\(Int((style.padding * 100).rounded()))%") {
                    $0.padding = $1 / 100
                }
                adjustment("Corners", value: style.cornerRadius * shortEdge, range: 0...(shortEdge * 0.1), label: "\(Int((style.cornerRadius * shortEdge).rounded())) px") {
                    $0.cornerRadius = $1 / shortEdge
                }
                adjustment("Shadow", value: style.shadow * 100, range: 0...100, label: "\(Int((style.shadow * 100).rounded()))%") {
                    $0.shadow = $1 / 100
                }
                Button("Reset framing") { model.changeProject { $0.frameStyle = VideoFrameStyle() } }
                    .font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(backdrop == .none)
            if backdrop == .none {
                Text("Choose a background to frame your video.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if model.recording?.cameraURL != nil {
                Toggle("Camera overlay", isOn: Binding(get: { model.project?.showCamera ?? true },
                    set: { value in model.changeProject { $0.showCamera = value } }))
                    .toggleStyle(.switch).controlSize(.small)
            }
        }
        .disabled(!model.canEdit)
        .onAppear { category = backdrop.category }
        .onDisappear { model.appearanceAdjustmentChanged(false) }
        .onChange(of: backdrop) { _, value in category = value.category }
        .task(id: model.project?.wallpaperFilename) {
            customThumbnail = nil
            guard let filename = model.project?.wallpaperFilename, let directory = model.recording?.directory else { return }
            let image = await Task.detached {
                guard let image = try? BackgroundArtwork.loadImage(at: directory.appendingPathComponent(filename)) else { return nil as CGImage? }
                return try? BackgroundArtwork.image(.image, size: CGSize(width: 240, height: 150), customImage: image)
            }.value
            guard !Task.isCancelled, let image else { return }
            customThumbnail = NSImage(cgImage: image, size: CGSize(width: 240, height: 150))
        }
    }

    private func adjustment(_ title: String, value: Double, range: ClosedRange<Double>, label: String,
                            update: @escaping (inout VideoFrameStyle, Double) -> Void) -> some View {
        VStack(spacing: 5) {
            HStack { Text(title); Spacer(); Text(label).monospacedDigit().foregroundStyle(.secondary) }.font(.system(size: 12))
            Slider(value: Binding(get: { value }, set: { newValue in
                model.changeProject { project in
                    var style = project.frameStyle; update(&style, newValue); project.frameStyle = style
                }
            }), in: range, onEditingChanged: { model.appearanceAdjustmentChanged($0) })
            .accessibilityLabel(title).accessibilityValue(label)
        }
    }
}
