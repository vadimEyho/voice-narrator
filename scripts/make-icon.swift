import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fatalError("usage: swift scripts/make-icon.swift output.iconset")
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

func rounded(_ bounds: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func gradient(_ colors: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors.map(\.1) as CFArray, locations: colors.map(\.0))!
}

func cast(_ c: CGContext, _ colors: [(CGFloat, CGColor)],
          _ start: CGPoint, _ end: CGPoint) {
    c.drawLinearGradient(gradient(colors), start: start, end: end,
                         options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func halo(_ c: CGContext, _ color: UInt32, alpha: CGFloat, from point: CGPoint, radius: CGFloat) {
    c.drawRadialGradient(gradient([(0, ink(color, alpha)), (0.53, ink(color, alpha * 0.39)), (1, ink(color, 0))]),
                         startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
}

func render(_ size: Int, _ filename: String) throws {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setAllowsAntialiasing(true)
    c.interpolationQuality = .high
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    let tile = CGRect(x: 70, y: 80, width: 884, height: 884)
    let rim = rounded(tile, 204)
    c.saveGState()
    if size >= 64 { c.setShadow(offset: .init(width: 0, height: -19), blur: 29, color: ink(0x050912, 0.47)) }
    c.addPath(rim)
    c.setFillColor(ink(0x111820))
    c.fillPath()
    c.restoreGState()

    c.saveGState()
    c.addPath(rim)
    c.clip()
    cast(c, [(0, ink(0x303E51)), (0.30, ink(0x182432)), (0.60, ink(0x111820)), (1, ink(0x0B111A))],
         CGPoint(x: 229, y: 966), CGPoint(x: 749, y: 75))
    halo(c, 0xAFC3E8, alpha: 0.38, from: CGPoint(x: 208, y: 965), radius: 625)
    halo(c, 0x827FAF, alpha: 0.29, from: CGPoint(x: 879, y: 195), radius: 462)
    halo(c, 0xB9C9F0, alpha: 0.10, from: CGPoint(x: 512, y: 526), radius: 323)

    if size >= 32 {
        // A broad softbox refracts across the substrate. It is not a second
        // glyph: the waveform remains the only high-contrast silhouette.
        let refraction = CGMutablePath()
        refraction.move(to: CGPoint(x: -70, y: 809))
        refraction.addQuadCurve(to: CGPoint(x: 1031, y: 474), control: CGPoint(x: 470, y: 945))
        refraction.addQuadCurve(to: CGPoint(x: 992, y: 593), control: CGPoint(x: 1002, y: 545))
        refraction.addQuadCurve(to: CGPoint(x: -72, y: 933), control: CGPoint(x: 460, y: 1028))
        refraction.closeSubpath()
        c.saveGState()
        c.addPath(refraction)
        c.clip()
        cast(c, [(0, ink(0xDCE5F5, 0.17)), (0.47, ink(0x92A9D6, 0.04)), (1, ink(0x92A9D6, 0))],
             CGPoint(x: 122, y: 954), CGPoint(x: 784, y: 585))
        c.restoreGState()
    }

    // Rounded volume boundary: thick upper diffuse bounce, fine specular
    // edge, quieter violet light along the lower edge.
    for (inset, width, opacity) in [(5.0, 9.0, 1.0), (19, 16, 0.21), (33, 5, 0.36)] {
        c.saveGState()
        c.addPath(rounded(tile.insetBy(dx: inset, dy: inset), 204 - inset))
        c.setLineWidth(width)
        c.replacePathWithStrokedPath()
        c.clip()
        cast(c, [(0, ink(0xE2E9F9, 0.65 * opacity)), (0.31, ink(0xADBAD5, 0.29 * opacity)),
                 (0.59, ink(0x6B81B2, 0.03)), (1, ink(0xB0A4D9, 0.38 * opacity))],
             CGPoint(x: 238, y: 962), CGPoint(x: 853, y: 137))
        c.restoreGState()
    }
    c.restoreGState()

    let xs: [CGFloat] = [274, 391, 512, 633, 750]
    let heights: [CGFloat] = [156, 292, 465, 310, 161]
    for i in xs.indices {
        let w: CGFloat = i == 2 ? 79 : 67
        let box = CGRect(x: xs[i] - w / 2, y: 523 - heights[i] / 2, width: w, height: heights[i])
        let pill = rounded(box, w / 2)
        c.saveGState()
        if size >= 64 {
            c.setShadow(offset: .init(width: 0, height: -5), blur: 15, color: ink(0x9EBCF5, 0.47))
        }
        c.addPath(pill)
        c.setFillColor(ink(0xE7EEFA))
        c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(pill)
        c.clip()
        cast(c, [(0, ink(0xFFFFFF)), (0.34, ink(0xEFF4FD)), (0.66, ink(0xC5D7F4)), (1, ink(0x9CAFD7))],
             CGPoint(x: box.midX - 28, y: box.maxY), CGPoint(x: box.midX + 30, y: box.minY))
        c.restoreGState()
        if size >= 128 {
            c.addPath(rounded(box.insetBy(dx: 2, dy: 2), w / 2 - 2))
            c.setStrokeColor(ink(0xF5F7FF, 0.36))
            c.setLineWidth(4)
            c.strokePath()
        }
    }

    let image = c.makeImage()!
    let bitmap = NSBitmapImageRep(cgImage: image)
    try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(filename))
}

for base in [16, 32, 128, 256, 512] {
    try render(base, "icon_\(base)x\(base).png")
    try render(base * 2, "icon_\(base)x\(base)@2x.png")
}
