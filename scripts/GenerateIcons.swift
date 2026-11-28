import AppKit

// Run from the repository root with: xcrun swift scripts/GenerateIcons.swift
// BiteWindow.png is the full-color source. Separate layers let the app tint
// the body for its appearance without turning the red eye into a template.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resources = root.appendingPathComponent("Resources")
let source = NSImage(contentsOf: resources.appendingPathComponent("BiteWindow.png"))!
let sourceCG = source.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let width = sourceCG.width, height = sourceCG.height
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
var pixels = [UInt8](repeating: 0, count: width * height * 4)
pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(data: buffer.baseAddress, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: colorSpace, bitmapInfo: bitmapInfo)!
    context.draw(sourceCG, in: CGRect(x: 0, y: 0, width: width, height: height))
}
var body = pixels, eye = pixels
var eyePixelCount = 0
for offset in stride(from: 0, to: pixels.count, by: 4) {
    let red = Double(pixels[offset]), green = Double(pixels[offset + 1]), blue = Double(pixels[offset + 2])
    let isEye = red > 40 && red > green * 1.5 && red > blue * 1.5
    if isEye {
        body.replaceSubrange(offset..<(offset + 4), with: [0, 0, 0, 0])
        eyePixelCount += 1
    } else {
        eye.replaceSubrange(offset..<(offset + 4), with: [0, 0, 0, 0])
    }
}
precondition(eyePixelCount > 0 && eyePixelCount < width * height / 20, "Expected one small red eye")

func saveLayer(_ bytes: [UInt8], name: String) throws {
    let data = Data(bytes)
    let provider = CGDataProvider(data: data as CFData)!
    let cg = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                     bytesPerRow: width * 4, space: colorSpace,
                     bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
                     decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    try NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])!
        .write(to: resources.appendingPathComponent(name))
}
try saveLayer(body, name: "BiteWindowBody.png")
try saveLayer(eye, name: "BiteWindowEye.png")

func iconPNG(size: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    context.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    NSColor(srgbRed: 0.95, green: 0.97, blue: 0.93, alpha: 1).setFill()
    NSBezierPath(roundedRect: NSRect(x: 76, y: 76, width: 872, height: 872),
                 xRadius: 226, yRadius: 226).fill()
    source.draw(in: NSRect(x: 144, y: 144, width: 736, height: 736))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let iconset = root.appendingPathComponent("build/Recodile.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        try iconPNG(size: points * scale).write(to: iconset.appendingPathComponent("icon_\(points)x\(points)\(suffix).png"))
    }
}
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconset.path, "-o", resources.appendingPathComponent("AppIcon.icns").path]
try process.run()
process.waitUntilExit()
precondition(process.terminationStatus == 0, "iconutil failed")
try iconPNG(size: 256).write(to: root.appendingPathComponent("docs/images/icon.png"))
print("Generated app icon, appearance layers, and README icon from BiteWindow.png")
