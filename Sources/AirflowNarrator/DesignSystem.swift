import NarrationCore
import AppKit
import SwiftUI

enum StudioPalette {
    static let graphite = color(0x111820)
    static let steel = color(0x33465D)
    static let glacier = color(0x8299B4)
    static let ice = color(0xB9C9F0)
    static let silver = color(0xF1F4F8)

    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? native(0xB9C9F0) : native(0x3E5082)
    })

    fileprivate static func color(_ rgb: UInt32) -> Color {
        Color(nsColor: native(rgb))
    }

    private static func native(_ rgb: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255,
            alpha: 1
        )
    }
}

/// Ambient sculpture, deliberately different from a waveform. The stationary
/// geometry is shared across sizes; only reflected light reacts to playback.
struct StudioGlassRibbon: View {
    let level: Double
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var light: Double {
        guard !reduceMotion, level.isFinite else { return 0 }
        let bounded = max(0, min(level, 1))
        return (bounded * 15).rounded(.down) / 15
    }

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            RibbonSculpture(dark: dark).equatable()
            Canvas { context, size in
                guard light > 0 else { return }
                let space = RibbonSpace(size)
                let center = space.point(.init(x: 468, y: 120))
                let radius = 68 * space.scale
                let glow = Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                   width: radius * 2, height: radius * 2))
                context.fill(glow, with: .radialGradient(
                    Gradient(colors: [StudioPalette.ice.opacity(light * (dark ? 0.16 : 0.13)), .clear]),
                    center: center, startRadius: 0, endRadius: radius))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct RibbonSpace {
    let scale: CGFloat
    let origin: CGPoint

    init(_ size: CGSize) {
        scale = max(0.001, min(size.width / 610, size.height / 340))
        origin = .init(x: (size.width - 610 * scale) / 2, y: (size.height - 340 * scale) / 2)
    }

    func point(_ p: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale)
    }

}

private struct RibbonSculpture: View, Equatable {
    let dark: Bool

    var body: some View {
        Canvas { context, size in
            let space = RibbonSpace(size)
            guard size.width > 1, size.height > 1 else { return }
            paintAtmosphere(context, space)
            for arc in RibbonArc.geometry {
                paint(arc, context: context, space: space)
            }
        }
    }

    private func paintAtmosphere(_ context: GraphicsContext, _ space: RibbonSpace) {
        let spread = 262 * space.scale
        let center = space.point(.init(x: 345, y: 166))
        let ambient = Path(ellipseIn: CGRect(x: center.x - spread, y: center.y - spread,
                                              width: spread * 2, height: spread * 2))
        context.fill(ambient, with: .radialGradient(
            Gradient(stops: [
                .init(color: StudioPalette.ice.opacity(dark ? 0.15 : 0.22), location: 0),
                .init(color: StudioPalette.glacier.opacity(dark ? 0.07 : 0.08), location: 0.48),
                .init(color: .clear, location: 1)
            ]), center: center, startRadius: 0, endRadius: spread))
    }

    private func paint(_ arc: RibbonArc, context: GraphicsContext, space: RibbonSpace) {
        let p = arc.edge(1, through: space)
        let q = arc.edge(-1, through: space)
        guard let a = p.first, let b = q.last else { return }
        var slab = Path()
        slab.addLines(p + q.reversed())
        slab.closeSubpath()
        let fade = arc.opacity * (dark ? 0.96 : 0.9)
        let glint = min(1, 0.48 + max(0, arc.depth) * 0.45)
        let core = arc.ornament ? StudioPalette.ice : StudioPalette.color(0x8FA6D7)
        context.fill(slab, with: .linearGradient(
            Gradient(stops: [
                .init(color: StudioPalette.silver.opacity(fade * (dark ? 0.41 : 0.83)), location: 0),
                .init(color: StudioPalette.ice.opacity(fade * 0.26), location: 0.26),
                .init(color: core.opacity(fade * 0.19), location: 0.49),
                .init(color: StudioPalette.steel.opacity(fade * (dark ? 0.61 : 0.36)), location: 0.72),
                .init(color: StudioPalette.ice.opacity(fade * 0.41), location: 1)
            ]), startPoint: space.point(.init(x: 120, y: 58)),
                endPoint: space.point(.init(x: 220, y: 278))))

        // Reflected softboxes; radial falloff reads as transmitted light
        // without banding between the front and back lobes.
        for light in [(x: 472.0, y: 114.0, r: 88.0, alpha: 0.52),
                      (x: 106.0, y: 194.0, r: 119.0, alpha: 0.43),
                      (x: 411.0, y: 246.0, r: 99.0, alpha: 0.32)] {
            let at = space.point(.init(x: light.x, y: light.y))
            context.fill(slab, with: .radialGradient(
                Gradient(stops: [
                    .init(color: StudioPalette.silver.opacity(fade * light.alpha), location: 0),
                    .init(color: StudioPalette.ice.opacity(fade * light.alpha * 0.36), location: 0.54),
                    .init(color: .clear, location: 1)
                ]), center: at, startRadius: 0, endRadius: light.r * space.scale))
        }

        func trace(_ edge: [CGPoint], shading: GraphicsContext.Shading, width: CGFloat) {
            var path = Path()
            path.addLines(edge)
            context.stroke(path, with: shading,
                           style: StrokeStyle(lineWidth: width * space.scale, lineCap: .round, lineJoin: .round))
        }

        // Each side has a different reflection: there is no opaque outline.
        trace(q, shading: .color(StudioPalette.steel.opacity(fade * (dark ? 0.5 : 0.32))), width: 1.35)
        trace(p, shading: .linearGradient(
            Gradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: StudioPalette.silver.opacity(fade * glint), location: 0.24),
                .init(color: StudioPalette.silver.opacity(fade * 0.92), location: 0.57),
                .init(color: StudioPalette.ice.opacity(fade * 0.34), location: 1)
            ]), startPoint: a, endPoint: p.last ?? b), width: arc.ornament ? 1.0 : 1.8)
        trace(arc.edge(0.7, through: space),
              shading: .color(StudioPalette.silver.opacity(fade * (dark ? 0.38 : 0.51))), width: 0.7)
        if !arc.ornament {
            trace(arc.edge(-0.67, through: space),
                  shading: .color(StudioPalette.color(0x777FB7).opacity(fade * 0.41)), width: 0.85)
        }
    }
}

private struct RibbonArc {
    struct Frame {
        let center: CGPoint
        let cross: CGVector
    }

    let frames: [Frame]
    let depth: Double
    let opacity: Double
    let ornament: Bool

    func edge(_ position: CGFloat, through space: RibbonSpace) -> [CGPoint] {
        frames.map { frame in
            space.point(CGPoint(x: frame.center.x + frame.cross.dx * position,
                                y: frame.center.y + frame.cross.dy * position))
        }
    }

    static let geometry: [RibbonArc] = {
        // Painter-sort broad arcs around the crossing. Geometry is static, so
        // repeated meter ticks do not resample this shape.
        let main = makeArcs(ornament: false)
        let filament = makeArcs(ornament: true)
        return (main + filament).sorted { $0.depth < $1.depth }
    }()

    private static func makeArcs(ornament: Bool) -> [RibbonArc] {
        let bounds: [Double] = [0, .pi, 2 * .pi]
        return zip(bounds, bounds.dropFirst()).enumerated().map { index, span in
            let (first, last) = span
            let depth: Double = (index == 0 ? 0.6 : -0.5) + (ornament ? -0.41 : 0)
            let frames = (0...96).map { i in
                let t = first + (last - first) * Double(i) / 96
                return sample(t, ornament: ornament)
            }
            return RibbonArc(frames: frames, depth: depth,
                             opacity: (ornament ? 0.36 : 0.78) + max(0, depth) * (ornament ? 0.13 : 0.19),
                             ornament: ornament)
        }
    }

    private static func sample(_ t: Double, ornament: Bool) -> Frame {
        let offset: Double = ornament ? 0.44 : 0
        let xRadius: Double = ornament ? 242 : 217
        let yRadius: Double = ornament ? 67 : 70
        let x = 299 + xRadius * sin(t) + 37 * cos(2 * t + 0.28)
        let y = 172 + yRadius * sin(2 * t + offset) + 22 * sin(t + 0.36) + (ornament ? -8 : 13)
        let dx = xRadius * cos(t) - 74 * sin(2 * t + 0.28)
        let dy = 2 * yRadius * cos(2 * t + offset) + 22 * cos(t + 0.36)
        let length = max(1, hypot(dx, dy))
        let twist = abs(cos(t * 1.5 + (ornament ? 0.7 : 0.25)))
        let width = ornament ? 1.3 + 9 * twist : 4.5 + 32 * pow(twist, 1.55)
        let tilt = (ornament ? 2 : 8) * sin(t * 2 + 0.3)
        return Frame(center: .init(x: x, y: y),
                     cross: .init(dx: (-dy * width + dx * tilt) / length,
                                  dy: (dx * width + dy * tilt) / length))
    }
}

enum StudioGlassColor: String, CaseIterable, Identifiable {
    case ice, lavender, mint, amber

    var id: String { rawValue }
    var title: String {
        switch self {
        case .ice: studioText("Лёд", "Ice")
        case .lavender: studioText("Лаванда", "Lavender")
        case .mint: studioText("Мята", "Mint")
        case .amber: studioText("Янтарь", "Amber")
        }
    }

    var glaze: Color {
        switch self {
        case .ice: StudioPalette.color(0xB9C9F0)
        case .lavender: StudioPalette.color(0xCDBBEC)
        case .mint: StudioPalette.color(0xA7DCD1)
        case .amber: StudioPalette.color(0xECCAA7)
        }
    }

    var ink: Color {
        switch self {
        case .ice: StudioPalette.color(0x354A7D)
        case .lavender: StudioPalette.color(0x5C477B)
        case .mint: StudioPalette.color(0x22584E)
        case .amber: StudioPalette.color(0x734721)
        }
    }

    func accent(for theme: ColorScheme) -> Color { theme == .dark ? glaze : ink }
}

private struct StudioGlassColorKey: EnvironmentKey {
    static let defaultValue = StudioGlassColor.ice
}
extension EnvironmentValues {
    var studioGlassColor: StudioGlassColor {
        get { self[StudioGlassColorKey.self] }
        set { self[StudioGlassColorKey.self] = newValue }
    }
}

enum StudioGrid {
    static let margin: CGFloat = 16
    static let pane: CGFloat = 20
    static let group: CGFloat = 12
    static let sheet: CGFloat = 24
}
