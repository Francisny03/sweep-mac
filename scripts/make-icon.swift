// Renders the app icon (1024px) with SwiftUI. Usage: swift scripts/make-icon.swift out.png
import SwiftUI
import AppKit

struct Icon: View {
    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3,
                points: [[0,0],[0.5,0],[1,0],[0,0.5],[0.6,0.45],[1,0.5],[0,1],[0.5,1],[1,1]],
                colors: [
                    Color(red: 0.03, green: 0.12, blue: 0.13), Color(red: 0.05, green: 0.30, blue: 0.29), Color(red: 0.03, green: 0.12, blue: 0.13),
                    Color(red: 0.05, green: 0.30, blue: 0.29), Color(red: 0.12, green: 0.54, blue: 0.44), Color(red: 0.05, green: 0.30, blue: 0.29),
                    Color(red: 0.89, green: 0.70, blue: 0.24), Color(red: 0.12, green: 0.54, blue: 0.44), Color(red: 0.03, green: 0.12, blue: 0.13),
                ])
            LinearGradient(colors: [.white.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
            Image(systemName: "sparkles")
                .font(.system(size: 460, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 30, y: 18)
        }
        .frame(width: 824, height: 824)
        .clipShape(RoundedRectangle(cornerRadius: 185, style: .continuous))
        .frame(width: 1024, height: 1024)
    }
}

@MainActor func render() {
    let renderer = ImageRenderer(content: Icon())
    renderer.scale = 1
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { fatalError("render failed") }
    try! png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
}
MainActor.assumeIsolated { render() }
