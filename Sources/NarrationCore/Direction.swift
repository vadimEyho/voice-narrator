import Foundation

public struct Direction: Sendable, Equatable {
    public var speed: Float = 1
    public var gain: Float = 1
    public var gap: Double = 0.39
    public var question = false

    public func punctuate(_ text:String) -> String {
        guard question else { return text }
        var result = text
        while let last = result.last, ".!?…".contains(last) { result.removeLast() }
        return result + "?"
    }
    public static func parse(_ instruction: String) throws -> Self {
        var result = Self()
        for part in instruction.lowercased().components(separatedBy: CharacterSet(charactersIn: ",;\n")) {
            let item = part.trimmingCharacters(in: .whitespacesAndNewlines)
            switch item {
            case "", "neutral", "нейтрально": break
            case "conversational", "разговорно": result = Self(speed: 1.0, gain: 1, gap: 0.36)
            case "calm", "спокойно": result = Self(speed: 0.94, gain: 0.96, gap: 0.49)
            case "energetic", "энергично": result = Self(speed: 1.07, gain: 1.04, gap: 0.29)
            case "slower", "медленнее": result.speed *= 0.94
            case "faster", "быстрее": result.speed *= 1.06
            case "softer", "тише": result.gain *= 0.92
            case "emphasis", "акцент":
                result.speed *= 0.96
                result.gain *= 1.12
            case "question", "вопросительно": result.question = true
            case "short pauses", "короткие паузы": result.gap = 0.27
            case "long pauses", "длинные паузы": result.gap = 0.61
            default: throw DirectionError.unknownInstruction(item)
            }
        }
        result.speed = min(1.18, max(0.82, result.speed))
        result.gain = min(1.20, max(0.72, result.gain))
        return result
    }
}

public enum DirectionError: LocalizedError {
    case unknownInstruction(String), invalidCue(String), lateAnchor(Double, Double), unusedCue

    public var errorDescription: String? {
        switch self {
        case .unknownInstruction(let s):
            studioText("Неизвестное указание: «\(s)». Используйте подсказки или сочетайте команды через запятую.", "Unknown direction: “\(s)”. See the guide or combine directions with commas.")
        case .invalidCue(let s):
            studioText("Проверьте режиссёрскую метку: \(s).", "Check the script direction: \(s).")
        case .lateAnchor(let target, let over):
            studioText("Текст перед \(Self.clock(target)) длиннее главы на \(String(format: "%.1f", over)) с. Ускорьте темп или сократите этот фрагмент.", "The text before \(Self.clock(target)) overruns by \(String(format: "%.1f", over)) seconds. Speed up or shorten that passage.")
        case .unusedCue:
            studioText("В конце сценария осталась пометка без текста. Для финальной тишины используйте [end: 15:00].", "The script ends with a cue but no text. For trailing silence, use [end: 15:00].")
        }
    }

    private static func clock(_ t: Double) -> String {
        String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60)
    }
}

public struct DirectedSection: Sendable {
    public let section: Section
    public let direction: Direction
    public let pauseBefore: Double
    public let startAt: Double?
    public let voxPrompt: String?
}

public struct DirectedScript: Sendable {
    public let parts: [DirectedSection]
    public let end: Double?

    public static func parse(_ input: String, global: String = "", language: Language = .english) throws -> Self {
        let base = try Direction.parse(global)
        var direction = base
        var voxPrompt: String?
        var parts = [DirectedSection]()
        var pendingPause = 0.0
        var anchor: Double?
        var lastAnchor = -1.0
        var closing: Double?
        var lines = [String]()
        var fence = false
        func flush() throws {
            let sections = Script.sections(lines.joined(separator: "\n"), language: language)
            lines.removeAll(keepingCapacity: true)
            if let closing, !sections.isEmpty { throw DirectionError.invalidCue("[end: \(closing)]") }
            for (i, section) in sections.enumerated() {
                parts.append(.init(section: section, direction: direction,
                                   pauseBefore: i == 0 ? pendingPause : 0,
                                   startAt: i == 0 ? anchor : nil, voxPrompt: voxPrompt))
            }
            if !sections.isEmpty { anchor = nil; pendingPause = 0 }
        }
        for line in input.components(separatedBy: .newlines) {
            let token = line.trimmingCharacters(in: .whitespaces)
            if token.hasPrefix("```") { fence.toggle(); continue }
            if fence { continue }
            if token.isEmpty { try flush(); continue }
            if token.hasPrefix("## ") {
                try flush()
                direction = base
                continue
            }
            guard token.hasPrefix("["), token.hasSuffix("]"),
                  let colon = token.firstIndex(of: ":") else {
                lines.append(line)
                continue
            }
            let key = token[token.index(after: token.startIndex)..<colon].lowercased()
                .trimmingCharacters(in: .whitespaces)
            let value = token[token.index(after: colon)..<token.index(before: token.endIndex)]
                .trimmingCharacters(in: .whitespaces)
            if !["delivery", "подача", "pause", "пауза", "at", "end", "vox"].contains(key) {
                // Markdown editorial comments are excluded by Script.spoken.
                lines.append(line)
                continue
            }
            try flush()
            guard closing == nil else { throw DirectionError.invalidCue(token) }
            switch key {
            case "delivery", "подача":
                direction = ["default", "сброс"].contains(value.lowercased()) ? base : try Direction.parse(value)
            case "vox":
                if ["default", "сброс"].contains(value.lowercased()) {
                    voxPrompt = nil
                } else {
                    guard let validated = try? VoxControls(prompt: value).validated(), !validated.prompt.isEmpty else {
                        throw DirectionError.invalidCue(studioText("[vox: …] (нужно указание длиной от 1 до 320 символов или default)", "[vox: …] (enter 1–320 characters of direction, or default)"))
                    }
                    voxPrompt = validated.prompt
                }
            case "pause", "пауза":
                guard let ms = Double(value), ms.isFinite, (0...5000).contains(ms),
                      pendingPause + ms / 1000 <= 5 else { throw DirectionError.invalidCue(token) }
                pendingPause += ms / 1000
            case "at", "end":
                let fields = value.split(separator: ":", omittingEmptySubsequences: false)
                guard fields.count == 2, let m = Int(fields[0]), let s = Int(fields[1]),
                      (0...30).contains(m), (0...59).contains(s) else { throw DirectionError.invalidCue(token) }
                let seconds = Double(m * 60 + s)
                guard seconds <= 1800, seconds > lastAnchor, anchor == nil else { throw DirectionError.invalidCue(token) }
                lastAnchor = seconds
                if key == "at" { anchor = seconds } else { closing = seconds }
            default: break
            }
        }
        try flush()
        guard anchor == nil, pendingPause == 0 else { throw DirectionError.unusedCue }
        return Self(parts: parts, end: closing)
    }
}
