import AppKit
import SwiftUI

struct OpticalTransportSurface: ViewModifier {
    @Environment(\.studioGlassColor) private var tone
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.tint(tone.glaze.opacity(0.13)), in: .rect(cornerRadius: 24))
        } else {
            content.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        }
    }
}

struct StudioRailStyle: ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.studioGlassColor) private var tone
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: selected ? .semibold : .medium))
            .foregroundStyle(selected ? .primary : .secondary)
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .padding(.horizontal, 9)
            .background(selected ? tone.glaze.opacity(0.23) :
                .primary.opacity(configuration.isPressed ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 12))
            .opacity(enabled ? 1 : 0.54)
            .contentShape(.rect)
    }
}

struct StudioAtmosphere: View {
    let level: Double
    let busy: Bool
    @Environment(\.colorScheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioGlassColor) private var tone

    private static let artwork = Bundle.main.url(forResource: "OpticalGlass", withExtension: "jpg")
        .flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        let dark = theme == .dark
        ZStack {
            dark ? StudioPalette.graphite : StudioPalette.silver
            GeometryReader { proxy in
                if let artwork = Self.artwork {
                    Image(nsImage: artwork)
                        .resizable().interpolation(.high).scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .opacity(dark ? 0.60 : 0.32)
                } else {
                    StudioGlassRibbon(level: level)
                }
            }
            if dark {
                LinearGradient(colors: [tone.glaze.opacity(0.12), StudioPalette.graphite.opacity(0.17), StudioPalette.graphite.opacity(0.34)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                StudioPalette.silver.opacity(0.38)
            }
            RadialGradient(colors: [
                tone.glaze.opacity(reduceMotion ? 0 : (busy ? 0.11 : level * 0.09)), .clear
            ], center: UnitPoint(x: 0.62, y: 0.72), startRadius: 10, endRadius: 265)
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.50), value: busy)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Glass-framed panels reproduce the optical bands of the art direction
/// while retaining native focus and control rendering.
struct StudioOpticalPanel: ViewModifier {
    @Environment(\.colorScheme) private var theme
    @Environment(\.studioGlassColor) private var tone
    let corner: CGFloat
    let topOpacity: Double
    let bottomOpacity: Double

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        content
            .background {
                shape.fill(LinearGradient(
                    colors: theme == .dark ? [tone.glaze.opacity(topOpacity), tone.glaze.opacity(bottomOpacity)] :
                        [StudioPalette.silver.opacity(0.77), StudioPalette.silver.opacity(0.41)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                shape.strokeBorder(LinearGradient(
                    colors: [.white.opacity(theme == .dark ? 0.25 : 0.65),
                             StudioPalette.ice.opacity(0.07), .white.opacity(0.14)],
                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8)
                    .allowsHitTesting(false)
            }
    }
}

struct StudioWindowEdge: View {
    @Environment(\.colorScheme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: 20)
            .strokeBorder(LinearGradient(colors: [
                .white.opacity(theme == .dark ? 0.74 : 0.85),
                StudioPalette.ice.opacity(0.16),
                .white.opacity(0.42),
                .white.opacity(0.08)
            ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9)
            .padding(3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct StudioSheetHeader: View {
    let title: String
    let subtitle: String
    let icon: String
    @Environment(\.studioGlassColor) private var tone
    @Environment(\.colorScheme) private var theme

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tone.accent(for: theme))
                .frame(width: 38, height: 38)
                .background(tone.glaze.opacity(theme == .dark ? 0.13 : 0.25), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.title2.weight(.semibold))
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func studioSheet() -> some View { modifier(StudioSheetSurface()) }
}

private struct StudioSheetSurface: ViewModifier {
    @Environment(\.studioGlassColor) private var tone
    @Environment(\.colorScheme) private var theme

    func body(content: Content) -> some View {
        content
            .tint(tone.accent(for: theme))
            .background {
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    LinearGradient(colors: [
                        tone.glaze.opacity(theme == .dark ? 0.14 : 0.30),
                        tone.glaze.opacity(theme == .dark ? 0.04 : 0.06),
                        .clear
                    ], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
                .ignoresSafeArea()
            }
    }
}
