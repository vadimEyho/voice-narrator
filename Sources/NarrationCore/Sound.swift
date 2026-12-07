import Foundation

public struct SoundSettings: Sendable, Codable, Equatable {
    public var warmth: Double
    public var clarity: Double
    public var deEss: Double
    public var compression: Double
    public var lowCut: Bool
    public var trim: Bool
    public var outputHeadroom: Double
    public var detail: Double
    public var masterLUFS: Double?
    public var rnnoiseStrength: Double?
    public var deepFilterStrength: Double?

    public init(warmth: Double = 0, clarity: Double = 0, deEss: Double = 0,
                compression: Double = 0, lowCut: Bool = false, trim: Bool = true,
                outputHeadroom: Double = 3, detail: Double = 10, masterLUFS: Double? = nil,
                rnnoiseStrength: Double? = nil, deepFilterStrength: Double? = nil) {
        self.warmth = warmth
        self.clarity = clarity
        self.deEss = deEss
        self.compression = compression
        self.lowCut = lowCut
        self.trim = trim
        self.outputHeadroom = outputHeadroom
        self.detail = detail
        self.masterLUFS = masterLUFS
        self.rnnoiseStrength = rnnoiseStrength
        self.deepFilterStrength = deepFilterStrength
    }
}

public enum SoundPreset: String, CaseIterable, Identifiable, Sendable {
    case dry = "Без обработки", natural = "Естественный", warm = "Тёплый диктор"
    case dark = "Глубокий", clear = "Чёткая речь", soft = "Мягкий", studio = "Студия · YouTube"
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .dry: studioText(rawValue, "Unprocessed")
        case .natural: studioText(rawValue, "Natural")
        case .warm: studioText(rawValue, "Warm Narrator")
        case .dark: studioText(rawValue, "Deep")
        case .clear: studioText(rawValue, "Clear Speech")
        case .soft: studioText(rawValue, "Soft")
        case .studio: studioText(rawValue, "Studio · YouTube")
        }
    }
    public var settings: SoundSettings {
        switch self {
        case .dry: .init(trim: false)
        case .natural: .init(warmth: 0.6, clarity: 0.6, deEss: 0.18, compression: 0.18, lowCut: true)
        case .warm: .init(warmth: 2.4, clarity: -0.5, deEss: 0.24, compression: 0.25, lowCut: true)
        case .dark: .init(warmth: 1.65, clarity: -2.7, deEss: 0.32, compression: 0.25, lowCut: true)
        case .clear: .init(warmth: -0.8, clarity: 2.25, deEss: 0.3, compression: 0.32, lowCut: true)
        case .studio: .init(warmth: 0.7, clarity: 0.8, deEss: 0.28, compression: 0.26, lowCut: true, outputHeadroom: 1.7, masterLUFS: -16)
        case .soft: .init(warmth: 0.9, clarity: -0.45, deEss: 0.58, compression: 0.14, lowCut: true)
        }
    }
}

public enum SoundProcess {
    // Smooth band shelves rather than artificial per-speaker pitch shifting.
    @inline(__always) private static func lp(_ f: Double, _ rate: Int) -> Float {
        Float(1 - exp(-2 * Double.pi * f / Double(rate)))
    }

    public static func apply(_ audio: inout [Float], rate: Int, settings: SoundSettings) {
        if !settings.lowCut && settings.warmth == 0 && settings.clarity == 0 &&
            settings.compression == 0 && settings.deEss == 0 { return }
        let hp = lp(75,rate), bass = lp(205,rate), body = lp(950,rate), edge = lp(4300,rate)
        let high = lp(5750,rate), highTop = lp(9900,rate)
        let attack = lp(105,rate), release = lp(8,rate)
        let bassGain = Float(pow(10,settings.warmth / 20) - 1)
        let clarityGain = Float(pow(10,settings.clarity / 20) - 1)
        let comp = Float(settings.compression), deEss = Float(settings.deEss)
        var lo: Float = 0, l1: Float = 0, l2: Float = 0, l3: Float = 0, s1: Float = 0, s2: Float = 0
        var energy: Float = 0, sEnergy: Float = 0
        for i in audio.indices {
            let input = audio[i]
            lo += hp * (input - lo)
            let x = settings.lowCut ? input - lo : input
            l1 += bass * (x - l1)
            l2 += body * (x - l2)
            l3 += edge * (x - l3)
            var colored = x + bassGain * l1 + clarityGain * (l3 - l2)
            s1 += high * (colored - s1)
            s2 += highTop * (colored - s2)
            let sBand = s2 - s1
            let absolute = abs(colored)
            let sAbs = abs(sBand)
            energy += (absolute > energy ? attack : release) * (absolute - energy)
            sEnergy += (sAbs > sEnergy ? attack : release) * (sAbs - sEnergy)
            let harsh = min(1,max(0,(sEnergy / max(0.007,energy) - 0.06) * 7))
            colored -= sBand * harsh * deEss * 3.2
            let reduction = 1 / (1 + comp * 3.2 * max(0,energy - 0.065))
            audio[i] = colored * reduction
        }
    }
}
