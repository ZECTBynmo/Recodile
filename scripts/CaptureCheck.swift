import SwiftUI

// A separate animated window for manual capture QA, without recording personal content.
@main
struct CaptureCheck: App {
    private let start = Date()
    var body: some Scene {
        Window("Recodile capture check", id: "capture-check") {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let seconds = context.date.timeIntervalSince(start)
                VStack(alignment: .leading, spacing: 20) {
                    Text("Recodile").font(.system(size: 42, weight: .bold, design: .rounded))
                    Text("Capture → Preview → Export").font(.title2)
                    Text(String(format: "%.1f seconds", seconds)).font(.system(size: 28, design: .monospaced))
                    GeometryReader { geometry in
                        Circle().fill(.white).frame(width: 52, height: 52)
                            .offset(x: (sin(seconds * 1.8) + 1) / 2 * (geometry.size.width - 52))
                    }.frame(height: 60)
                    Text("Animated capture check · 30 fps").foregroundStyle(.white.opacity(0.7))
                }
                .padding(48).frame(width: 640, height: 360, alignment: .leading)
                .foregroundStyle(.white).background(Color(red: 0.30, green: 0.22, blue: 0.70))
            }
        }.windowResizability(.contentSize)
    }
}
