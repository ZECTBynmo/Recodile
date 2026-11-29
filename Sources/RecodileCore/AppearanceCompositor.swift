@preconcurrency import AVFoundation
import CoreImage
import AppKit

/// Immutable artwork shared by every instruction in a prepared composition.
final class FrameScene: @unchecked Sendable {
    let size: CGSize
    let background: CIImage
    let style: VideoFrameStyle
    let styled: Bool
    let shortEdge: Double

    init(size: CGSize, contentSize: CGSize, project: TimelineProject, directory: URL) throws {
        self.size = size; style = project.frameStyle; styled = project.backdrop != .none
        shortEdge = min(contentSize.width, contentSize.height)
        if !styled {
            background = CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
            return
        }
        let custom = try project.backdrop == .image ? project.wallpaperFilename.map {
            try BackgroundArtwork.loadImage(at: directory.appendingPathComponent($0))
        } : nil
        let scale = min(1, 4096 / max(size.width, size.height))
        let artwork = try BackgroundArtwork.image(project.backdrop,
            size: CGSize(width: floor(size.width * scale), height: floor(size.height * scale)), customImage: custom)
        background = CIImage(cgImage: artwork).transformed(by: CGAffineTransform(
            scaleX: size.width / Double(artwork.width), y: size.height / Double(artwork.height)))
    }
}

final class FrameLayer: @unchecked Sendable {
    let trackID: CMPersistentTrackID
    let transform: CGAffineTransform
    let sourceTransform: CGAffineTransform
    let mask: CIImage
    let shadow: CIImage?

    init(trackID: CMPersistentTrackID, sourceSize: CGSize, transform: CGAffineTransform, scene: FrameScene) throws {
        self.trackID = trackID; sourceTransform = transform
        // AVFoundation transforms use a top-left origin. Core Image uses bottom-left.
        let sourceFlip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: sourceSize.height)
        let canvasFlip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: scene.size.height)
        self.transform = sourceFlip.concatenating(transform).concatenating(canvasFlip)
        let rect = CGRect(origin: .zero, size: sourceSize).applying(transform).applying(canvasFlip).standardized
        if !scene.styled {
            mask = CIImage(color: .white).cropped(to: rect); shadow = nil
            return
        }
        let radius = scene.styled ? min(scene.shortEdge * scene.style.cornerRadius, min(rect.width, rect.height) / 2) : 0
        let path = CGPath(roundedRect: CGRect(origin: .zero, size: rect.size), cornerWidth: radius, cornerHeight: radius, transform: nil)
        func bitmap(size: CGSize) throws -> CGContext {
            guard let context = CGContext(data: nil, width: max(1, Int(ceil(size.width))), height: max(1, Int(ceil(size.height))),
                bitsPerComponent: 8, bytesPerRow: 0, space: BackgroundArtwork.colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MediaError.exportUnavailable }
            return context
        }
        let maskContext = try bitmap(size: rect.size)
        maskContext.setFillColor(CGColor(gray: 1, alpha: 1)); maskContext.addPath(path); maskContext.fillPath()
        guard let maskImage = maskContext.makeImage() else { throw MediaError.exportUnavailable }
        mask = CIImage(cgImage: maskImage).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        if scene.styled, scene.style.shadow > 0 {
            let blur = scene.shortEdge * 0.035
            let spread = ceil(blur * 3 + scene.shortEdge * 0.02)
            let context = try bitmap(size: CGSize(width: rect.width + spread * 2, height: rect.height + spread * 2))
            context.translateBy(x: spread, y: spread)
            context.setShadow(offset: CGSize(width: 0, height: -scene.shortEdge * 0.015), blur: blur,
                              color: CGColor(gray: 0, alpha: scene.style.shadow))
            context.setFillColor(CGColor(gray: 0, alpha: 1)); context.addPath(path); context.fillPath()
            guard let image = context.makeImage() else { throw MediaError.exportUnavailable }
            shadow = CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: rect.minX - spread, y: rect.minY - spread))
        } else { shadow = nil }
    }
}

final class FrameInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = true
    // Ask for frames throughout each interval, including background-only gaps.
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?
    let scene: FrameScene
    let layers: [FrameLayer]
    init(range: CMTimeRange, scene: FrameScene, layers: [FrameLayer]) {
        timeRange = range; self.scene = scene; self.layers = layers
        requiredSourceTrackIDs = layers.map { NSNumber(value: $0.trackID) }
    }
}

/// AVPlayer, image generation, and export all ask this compositor for the same frames.
final class AppearanceCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.recodile.appearance-render", qos: .userInitiated)
    private let context = CIContext(options: [.workingColorSpace: BackgroundArtwork.colorSpace,
                                             .outputColorSpace: BackgroundArtwork.colorSpace])
    var canConformColorOfSourceFrames: Bool { true }
    var sourcePixelBufferAttributes: [String: any Sendable]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
         kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int]()]
    }
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                guard let instruction = request.videoCompositionInstruction as? FrameInstruction,
                      let destination = request.renderContext.newPixelBuffer() else {
                    request.finish(with: MediaError.exportUnavailable); return
                }
                var image = instruction.scene.background
                for layer in instruction.layers {
                    guard let buffer = request.sourceFrame(byTrackID: layer.trackID) else {
                        request.finish(with: MediaError.missingFrames); return
                    }
                    if let shadow = layer.shadow { image = shadow.composited(over: image) }
                    let video = CIImage(cvPixelBuffer: buffer).transformed(by: layer.transform)
                    image = video.applyingFilter("CIBlendWithMask", parameters: [
                        kCIInputBackgroundImageKey: image, kCIInputMaskImageKey: layer.mask])
                }
                // Export presets may request a scaled render context. Compose once in
                // project coordinates, then respect the requested output dimensions.
                let size = instruction.scene.size
                let output = image.cropped(to: CGRect(origin: .zero, size: size)).transformed(by: CGAffineTransform(
                    scaleX: Double(CVPixelBufferGetWidth(destination)) / size.width,
                    y: Double(CVPixelBufferGetHeight(destination)) / size.height))
                self.context.render(output, to: destination, bounds: CGRect(x: 0, y: 0,
                    width: CVPixelBufferGetWidth(destination), height: CVPixelBufferGetHeight(destination)), colorSpace: BackgroundArtwork.colorSpace)
                request.finish(withComposedVideoFrame: destination)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        // Finish outstanding work before returning, as required by AVVideoCompositing.
        queue.sync {}
    }
}
