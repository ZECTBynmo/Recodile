import AppKit
import ImageIO
import UniformTypeIdentifiers

public enum Backdrop: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "None", paper = "Paper", lavender = "Lavender", midnight = "Midnight"
    case sunrise = "Sunrise", ocean = "Ocean", dusk = "Dusk"
    case dunes = "Dunes", aurora = "Aurora", image = "Custom image"
    public enum Category: String, CaseIterable, Identifiable {
        case colors = "Colors", gradients = "Gradients", wallpapers = "Wallpapers"
        public var id: Self { self }
    }
    public var id: Self { self }
    public var category: Category {
        switch self {
        case .none, .paper, .lavender, .midnight: .colors
        case .sunrise, .ocean, .dusk: .gradients
        case .dunes, .aurora, .image: .wallpapers
        }
    }
    public var color: NSColor { NSColor(cgColor: cgColor)! }
    public var cgColor: CGColor {
        switch self {
        case .none: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case .paper: CGColor(srgbRed: 0.93, green: 0.92, blue: 0.89, alpha: 1)
        case .lavender: CGColor(srgbRed: 0.79, green: 0.78, blue: 0.94, alpha: 1)
        default: CGColor(srgbRed: 0.10, green: 0.12, blue: 0.19, alpha: 1)
        }
    }
}

public struct VideoFrameStyle: Codable, Equatable, Sendable {
    /// Fractions of the source video's shorter edge; independent of export resolution.
    public var padding: Double = 0.12
    public var cornerRadius: Double = 0.025
    public var shadow: Double = 0.4
    public init(padding: Double = 0.12, cornerRadius: Double = 0.025, shadow: Double = 0.4) {
        self.padding = padding; self.cornerRadius = cornerRadius; self.shadow = shadow
    }
    public static let legacy = VideoFrameStyle(padding: 0.045, cornerRadius: 0, shadow: 0)
    public func validate() throws {
        guard padding.isFinite, (0...0.3).contains(padding),
              cornerRadius.isFinite, (0...0.1).contains(cornerRadius),
              shadow.isFinite, (0...1).contains(shadow) else { throw TimelineError.invalidProject }
    }
    public func inset(for size: CGSize, backdrop: Backdrop) -> Double {
        backdrop == .none ? 0 : floor(min(size.width, size.height) * padding / 2) * 2
    }
}

/// Original procedural wallpapers and gradients, shared by inspector swatches and video rendering.
public enum BackgroundArtwork {
    public static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    public static func image(_ backdrop: Backdrop, size: CGSize, customImage: CGImage? = nil) throws -> CGImage {
        let width = max(2, Int(size.width)), height = max(2, Int(size.height))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MediaError.exportUnavailable }
        context.scaleBy(x: CGFloat(width), y: CGFloat(height))
        let bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
        func color(_ hex: UInt32) -> CGColor {
            CGColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255,
                    blue: Double(hex & 255) / 255, alpha: 1)
        }
        func gradient(_ values: [UInt32], from: CGPoint = CGPoint(x: 0, y: 1), to: CGPoint = CGPoint(x: 1, y: 0)) {
            let gradient = CGGradient(colorsSpace: colorSpace, colors: values.map(color) as CFArray, locations: nil)!
            context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        switch backdrop {
        case .none, .paper, .lavender, .midnight:
            context.setFillColor(backdrop.cgColor); context.fill(bounds)
        case .sunrise: gradient([0x743DDE, 0xED7693, 0xFFC875])
        case .ocean: gradient([0x0C427D, 0x229DB4, 0x93E2CD])
        case .dusk: gradient([0x202854, 0x6552A1, 0xCB86BC])
        case .dunes:
            gradient([0x6BC3E7, 0x28609C], from: .zero, to: CGPoint(x: 1, y: 1))
            let bands: [(CGFloat, [UInt32])] = [(0.95, [0xFFE0A0, 0xF7A838]), (0.64, [0xFFBE62, 0xDF693C]), (0.29, [0xE87148, 0xA73963])]
            for (level, colors) in bands {
                context.saveGState()
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -0.2, y: level))
                path.addCurve(to: CGPoint(x: 1.2, y: level - 0.4), control1: CGPoint(x: 0.3, y: level + 0.45), control2: CGPoint(x: 0.45, y: level - 0.7))
                path.addLine(to: CGPoint(x: 1.2, y: -0.2)); path.addLine(to: CGPoint(x: -0.2, y: -0.2)); path.closeSubpath()
                context.addPath(path); context.clip()
                gradient(colors, from: CGPoint(x: 0.4, y: level), to: CGPoint(x: 0.6, y: 0))
                context.restoreGState()
            }
        case .aurora:
            gradient([0x142E55, 0x385988, 0x152D45])
            for (index, colors) in [[UInt32(0x356E86), 0x91E1C6], [0x4E549B, 0xC3A4E8], [0x183D65, 0x48A9B6]].enumerated() {
                context.saveGState()
                let offset = CGFloat(index) * 0.28
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -0.1, y: 0.1 + offset))
                path.addCurve(to: CGPoint(x: 1.1, y: 0.5 + offset), control1: CGPoint(x: 0.35, y: 1.1 + offset), control2: CGPoint(x: 0.6, y: -0.3 + offset))
                path.addLine(to: CGPoint(x: 1.1, y: -0.1)); path.addLine(to: CGPoint(x: -0.1, y: -0.1)); path.closeSubpath()
                context.addPath(path); context.clip(); gradient(colors); context.restoreGState()
            }
        case .image:
            guard let customImage else { throw MediaError.captureFailed("The background image is missing. Choose another image in Video → Appearance.") }
            // Aspect fill, centered; transparent images sit over a solid base.
            context.setFillColor(Backdrop.midnight.cgColor); context.fill(bounds)
            let scale = max(CGFloat(width) / CGFloat(customImage.width), CGFloat(height) / CGFloat(customImage.height))
            let w = CGFloat(customImage.width) * scale / CGFloat(width), h = CGFloat(customImage.height) * scale / CGFloat(height)
            context.interpolationQuality = .high
            context.draw(customImage, in: CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h))
        }
        guard let image = context.makeImage() else { throw MediaError.exportUnavailable }
        return image
    }

    public static func loadImage(at url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw MediaError.captureFailed("This image couldn’t be opened. Choose a PNG, JPEG, or HEIC image.") }
        return image
    }

    /// Normalize orientation, cap decoding size, and keep an owned copy with the take.
    public static func importImage(from source: URL, into directory: URL) throws -> String {
        let image = try loadImage(at: source)
        let filename = "wallpaper-\(UUID().uuidString).png"
        let url = directory.appendingPathComponent(filename)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw MediaError.exportUnavailable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: url)
            throw MediaError.captureFailed("The background image couldn’t be saved with this recording.")
        }
        return filename
    }
}
