import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Four tones per module: a deep base, a mid tone, a bright tone and a warm/cool accent corner.
struct Palette {
    let deep: Color
    let mid: Color
    let bright: Color
    let accent: Color

    static func of(_ module: Module) -> Palette {
        switch module {
        case .overview:   Palette(deep: Color(hex: 0x0A1C1F), mid: Color(hex: 0x123E3C), bright: Color(hex: 0x1D6B5C), accent: Color(hex: 0xC9A452))
        case .system:     Palette(deep: Color(hex: 0x1A0E13), mid: Color(hex: 0x431C25), bright: Color(hex: 0x7A3A36), accent: Color(hex: 0xD08A5A))
        case .developer:  Palette(deep: Color(hex: 0x0A1428), mid: Color(hex: 0x14335A), bright: Color(hex: 0x22607F), accent: Color(hex: 0x6CC3BA))
        case .projects:   Palette(deep: Color(hex: 0x190D1B), mid: Color(hex: 0x401838), bright: Color(hex: 0x763256), accent: Color(hex: 0xD9776A))
        case .largeFiles: Palette(deep: Color(hex: 0x16110C), mid: Color(hex: 0x3F2E1C), bright: Color(hex: 0x715034), accent: Color(hex: 0xD8B57E))
        case .trash:      Palette(deep: Color(hex: 0x14121A), mid: Color(hex: 0x332B3E), bright: Color(hex: 0x5A4C6B), accent: Color(hex: 0xC3B3D8))
        case .apps:       Palette(deep: Color(hex: 0x10131A), mid: Color(hex: 0x2A3442), bright: Color(hex: 0x4A5F73), accent: Color(hex: 0xA9C0D6))
        case .automation: Palette(deep: Color(hex: 0x0A1520), mid: Color(hex: 0x173447), bright: Color(hex: 0x26685A), accent: Color(hex: 0x8CC68A))
        }
    }

    /// Text drawn on top of the accent color.
    var onAccent: Color { deep }
}

/// Full-window mesh gradient with a light film grain, recolored per module.
struct ModuleBackground: View {
    let module: Module

    var body: some View {
        let p = Palette.of(module)
        ZStack {
            MeshGradient(
                width: 3, height: 3,
                points: [
                    [0, 0], [0.55, 0], [1, 0],
                    [0, 0.45], [0.62, 0.52], [1, 0.4],
                    [0, 1], [0.4, 1], [1, 1],
                ],
                colors: [
                    p.deep, p.mid, p.deep,
                    p.mid, p.bright, p.mid,
                    p.mid.mix(with: p.accent, by: 0.35), p.mid, p.deep,
                ]
            )
            // Darken the edges so text always reads well.
            LinearGradient(colors: [.black.opacity(0.35), .clear, .black.opacity(0.25)],
                           startPoint: .top, endPoint: .bottom)
            Rectangle()
                .fill(ImagePaint(image: Image(nsImage: Grain.image), scale: 0.5))
                .blendMode(.overlay)
                .opacity(0.3)
        }
        .ignoresSafeArea()
    }
}

enum Grain {
    /// A small tile of random noise, generated once.
    static let image: NSImage = {
        let size = 160
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                         bitsPerSample: 8, samplesPerPixel: 2, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceWhite, bytesPerRow: size * 2, bitsPerPixel: 16),
              let data = rep.bitmapData else { return NSImage() }
        var rng = SystemRandomNumberGenerator()
        for i in 0..<(size * size) {
            data[i * 2] = UInt8.random(in: 0...255, using: &rng)
            data[i * 2 + 1] = UInt8.random(in: 20...60, using: &rng)
        }
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(rep)
        return image
    }()
}

/// A translucent panel that sits on top of the gradient.
struct Glass: ViewModifier {
    var radius: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

extension View {
    func glass(radius: CGFloat = 18) -> some View { modifier(Glass(radius: radius)) }
}

extension Font {
    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}
