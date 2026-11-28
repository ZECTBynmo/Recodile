import SwiftUI

/// The supplied Bite Window artwork is shared by the app, Dock, and menu bar.
enum BrandAssets {
    static let mark: NSImage = load("BiteWindow", extension: "png")
    static let appIcon: NSImage = load("AppIcon", extension: "icns")

    static let menuBarIcon: NSImage = {
        let image = mark.copy() as! NSImage
        image.size = NSSize(width: 22, height: 22)
        // Use the artwork's alpha silhouette so macOS supplies the correct menu-bar
        // color in light/dark appearances and against different wallpapers.
        image.isTemplate = true
        image.accessibilityDescription = "Recodile"
        return image
    }()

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
        Image(nsImage: BrandAssets.mark)
            .resizable().renderingMode(.template).scaledToFit()
            .foregroundStyle(BrandAssets.markColor)
            .frame(width: size, height: size)
            .accessibilityLabel("Recodile")
    }
}
