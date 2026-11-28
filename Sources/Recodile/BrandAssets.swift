import SwiftUI

/// The supplied Bite Window artwork is shared by the app, Dock, and menu bar.
enum BrandAssets {
    static let body: NSImage = load("BiteWindowBody", extension: "png")
    static let eye: NSImage = load("BiteWindowEye", extension: "png")
    static let appIcon: NSImage = load("AppIcon", extension: "icns")

    static func menuBarIcon(recording: Bool, highlighted: Bool, appearance: NSAppearance) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 22))
        appearance.performAsCurrentDrawingAppearance {
            image.lockFocus()
            let rect = NSRect(origin: .zero, size: image.size)
            body.draw(in: rect)
            let tint: NSColor = highlighted ? .selectedMenuItemTextColor : (recording ? .systemRed : .labelColor)
            tint.setFill()
            rect.fill(using: .sourceAtop)
            eye.draw(in: rect)
            image.unlockFocus()
        }
        image.isTemplate = false
        image.accessibilityDescription = "Recodile"
        return image
    }

    static let markColor = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 0.53, green: 0.83, blue: 0.72, alpha: 1)
        }
        return NSColor(srgbRed: 0.02, green: 0.23, blue: 0.20, alpha: 1)
    })

    private static func load(_ name: String, extension suffix: String) -> NSImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: suffix),
              let image = NSImage(contentsOf: url) else {
            assertionFailure("Missing bundled branding asset: \(name).\(suffix)")
            return NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Recodile")!
        }
        return image
    }
}

struct BrandMark: View {
    var size: CGFloat = 28
    var body: some View {
        ZStack {
            Image(nsImage: BrandAssets.body)
                .resizable().renderingMode(.template).scaledToFit()
                .foregroundStyle(BrandAssets.markColor)
            Image(nsImage: BrandAssets.eye)
                .resizable().renderingMode(.original).scaledToFit()
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore).accessibilityLabel("Recodile")
    }
}
