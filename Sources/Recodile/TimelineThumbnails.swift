import AppKit
import AVFoundation
import SwiftUI
import RecodileCore

@MainActor
final class TimelineThumbnails: ObservableObject {
    struct Request: Hashable {
        let url: URL
        let frame: Int
        let fps: Int
        var key: NSString { "\(url.path)#\(fps)#\(frame)" as NSString }
    }
    private let cache = NSCache<NSString, NSImage>()
    @Published private(set) var revision = 0
    init() { cache.countLimit = 240; cache.totalCostLimit = 40 * 1024 * 1024 }
    func image(for request: Request) -> NSImage? { cache.object(forKey: request.key) }
    func clear() { cache.removeAllObjects(); revision += 1 }

    func load(_ requests: [Request]) async {
        // A pan/zoom can replace this request immediately; don't decode intermediate views.
        do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        guard let url = requests.first?.url else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 256, height: 160)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        defer { generator.cancelAllCGImageGeneration() }
        for request in requests where image(for: request) == nil {
            guard !Task.isCancelled else { return }
            do {
                let result = try await generator.image(at: CMTime(value: Int64(request.frame), timescale: Int32(request.fps)))
                guard !Task.isCancelled else { return }
                let image = NSImage(cgImage: result.image, size: .zero)
                cache.setObject(image, forKey: request.key, cost: result.image.bytesPerRow * result.image.height)
                revision += 1
            } catch {
                if Task.isCancelled { return }
            }
        }
    }
}

/// Only visible tiles are decoded. Source time follows each clip's trims and cuts.
struct TimelineFilmstrip: View {
    @ObservedObject var thumbnails: TimelineThumbnails
    let url: URL
    let clip: TimelineClip
    let visibleStart: Double
    let visibleDuration: Double
    let scale: Double
    let fps: Int
    private let tileWidth = 104.0

    var body: some View {
        let interval = tileWidth / scale
        let first = max(0, Int(floor((visibleStart - clip.start) / interval)))
        let count = min(80, max(1, Int(ceil(visibleDuration * scale / tileWidth)) + 1))
        let indices = Array(first..<(first + count))
        let requests = indices.map { index in
            let time = max(clip.sourceStart, min(clip.sourceStart + clip.duration - 1 / Double(fps), clip.sourceStart + Double(index) * interval))
            return TimelineThumbnails.Request(url: url, frame: max(0, Int((time * Double(fps)).rounded())), fps: fps)
        }
        HStack(spacing: 0) {
            ForEach(Array(requests.enumerated()), id: \.offset) { _, request in
                ZStack {
                    Color.black.opacity(0.4)
                    if let image = thumbnails.image(for: request) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo").font(.system(size: 15)).foregroundStyle(.white.opacity(0.35))
                    }
                }.frame(width: tileWidth, height: 58).clipped()
                    .overlay(alignment: .trailing) { Color.black.opacity(0.2).frame(width: 1) }
            }
        }
        .offset(x: Double(first) * tileWidth - (visibleStart - clip.start) * scale)
        .frame(width: visibleDuration * scale, height: 58, alignment: .leading)
        .clipped().allowsHitTesting(false)
        .task(id: requests) { await thumbnails.load(requests) }
        .accessibilityHidden(true)
    }
}
