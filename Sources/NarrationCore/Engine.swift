import Foundation
import Darwin
import AVFoundation
import NaturalLanguage
import FluidAudio

public enum Language: String, CaseIterable, Identifiable, Sendable {
    case english = "en", russian = "ru"
    public var id: String { rawValue }
    public var title: String { self == .english ? "English" : studioText("Русский", "Russian") }
}

public enum Voice: String, CaseIterable, Identifiable, Sendable {
    case heart = "af_heart", bella = "af_bella", adam = "am_adam", own = "own"
    case m1 = "M1", m2 = "M2", f1 = "F1", f2 = "F2"
    case qwenEN, qwenRU
    case voxENMale, voxENFemale, voxENClone, voxRUMale, voxRUFemale, voxRUClone
    public var id: String { rawValue }
    public var language: Language {
        self == .qwenRU || [.voxRUMale,.voxRUFemale,.voxRUClone].contains(self) || supertonic != nil ? .russian : .english
    }
    public var wantsReference: Bool { model.requiresReference || [.voxENClone,.voxRUClone].contains(self) }
    public var voiceDesign: String { [.voxENFemale,.voxRUFemale].contains(self) ? "female" : "male" }
    public var model: SpeechModel {
        if rawValue.hasPrefix("vox") { return .vox }
        if self == .own { return .lux }
        if self == .qwenEN || self == .qwenRU { return .qwen }
        return supertonic == nil ? .kokoro : .supertonic
    }
    public var referenceRange: ClosedRange<Double> { model.isMLX ? 3...12 : 3...5 }
    public var supertonic: Supertonic3Voice? {
        switch self { case .m1, .m2, .f1, .f2: Supertonic3Voice(rawValue: rawValue); default: nil }
    }
    public var title: String {
        switch self {
        case .heart: studioText("Heart · женский", "Heart · female")
        case .bella: studioText("Bella · женский", "Bella · female")
        case .adam: studioText("Adam · мужской", "Adam · male")
        case .own: studioText("Мой голос · по записи", "My Voice · reference recording")
        case .m1: studioText("M1 · мужской", "M1 · male")
        case .m2: studioText("M2 · мужской", "M2 · male")
        case .f1: studioText("F1 · женский", "F1 · female")
        case .f2: studioText("F2 · женский", "F2 · female")
        case .qwenEN,.qwenRU: studioText("Мой голос · Qwen", "My Voice · Qwen")
        case .voxENMale,.voxRUMale: studioText("Studio · мужской", "Studio · male")
        case .voxENFemale,.voxRUFemale: studioText("Studio · женский", "Studio · female")
        case .voxENClone,.voxRUClone: studioText("Мой голос · VoxCPM2", "My Voice · VoxCPM2")
        }
    }
}

public struct Reference: Sendable {
    public let url: URL
    public let transcript: String
    public init(url: URL, transcript: String) {
        self.url = url
        self.transcript = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum NarrationError: LocalizedError {
    case empty, tooLong, noReference, badReference, noAudio, invalidOutput, engineBusy, audioLimit, voxCuesRequireVox
    public var errorDescription: String? {
        switch self {
        case .empty: studioText("Введите текст для озвучки.", "Enter text to narrate.")
        case .tooLong: studioText("Текст слишком длинный. Разделите его на части до 25 000 знаков.", "The script is too long. Split it into parts of up to 25,000 characters.")
        case .noReference: studioText("Выберите запись своего голоса и введите её точную английскую расшифровку.", "Select a recording of your voice and enter its exact transcript.")
        case .badReference: studioText("Проверьте длину референса для выбранной модели. Один голос, без музыки и длинных пауз.", "Check the reference duration for the selected model. Use one voice with no music or long pauses.")
        case .noAudio: studioText("Движок не вернул слышимую речь.", "The engine didn't return audible speech.")
        case .invalidOutput: studioText("Не удалось записать дорожку WAV.", "Couldn't write the WAV track.")
        case .engineBusy: studioText("Движок уже занят. Дождитесь окончания подготовки или синтеза.", "The engine is busy. Wait for setup or synthesis to finish.")
        case .audioLimit: studioText("Дорожка длиннее 30 минут. Разделите сценарий на части.", "The audio exceeds 30 minutes. Split the script into parts.")
        case .voxCuesRequireVox: studioText("Режиссёрские метки [vox: …] доступны для VoxCPM2. Выберите голос Vox или уберите эти метки.", "The [vox: …] direction tags require VoxCPM2. Choose a Vox voice or remove those tags.")
        }
    }
}

public struct Section: Sendable {
    public let text: String
    public let paragraphEnd: Bool
}

public enum Script {
    /// Markdown from the devlog includes invisible-to-the-narrator chapter headers and cues.
    public static func spoken(_ raw: String) -> String {
        var lines: [String] = []
        var fence = false
        for line in raw.components(separatedBy: .newlines) {
            let item = line.trimmingCharacters(in: .whitespaces)
            if item.hasPrefix("```") { fence.toggle(); continue }
            if fence || item.hasPrefix("#") || item.hasPrefix(">") || item == "---" { continue }
            if item.hasPrefix("[") && item.hasSuffix("]") { continue }
            lines.append(line)
        }
        let text = lines.joined(separator: "\n")
        return text
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keep adjacent sentences together without feeding an entire chapter to the model.
    public static func sections(_ raw: String, limit: Int = 290, language: Language = .english) -> [Section] {
        let cleaned = spoken(raw)
        let paragraphs = cleaned.replacingOccurrences(of: #"\n[ \t]*\n+"#, with: "\n\n", options: .regularExpression)
            .components(separatedBy: "\n\n").map {
                $0.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }.filter { !$0.isEmpty }
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.setLanguage(language == .russian ? .russian : .english)
        var sections: [Section] = []
        for paragraph in paragraphs {
            tokenizer.string = paragraph
            var chunks = [String]()
            var current = ""
            tokenizer.enumerateTokens(in: paragraph.startIndex..<paragraph.endIndex) { range, _ in
                let sentence = String(paragraph[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                if sentence.isEmpty { return true }
                let joined = current.isEmpty ? sentence : current + " " + sentence
                if joined.count > limit && !current.isEmpty {
                    chunks.append(current)
                    current = sentence
                } else {
                    current = joined
                }
                return true
            }
            if !current.isEmpty { chunks.append(current) }
            if chunks.isEmpty { chunks = [paragraph] }
            sections += chunks.enumerated().map { Section(text: $0.element, paragraphEnd: $0.offset == chunks.count - 1) }
        }
        return sections
    }

    public static func preview(_ raw: String) -> String {
        sections(raw, limit: 210).first?.text ?? ""
    }
}

public struct Render: Sendable {
    public let url: URL
    public let duration: Double
    public let peakDB: Double
    public let sampleRate: Int
}

public actor Engine {
    private let standard = KokoroAneManager(version: .v3, vocoderPrecision: .float32)
    private let clone = LuxTtsManager()
    private let russian = Supertonic3Manager()
    private var standardReady = false
    private var active = false
    public init() {}

    public func prepare(_ model: SpeechModel, voice: Voice) async throws {
        guard !active else { throw NarrationError.engineBusy }
        active = true
        defer { active = false }
        try Task.checkCancellation()
        switch model {
        case .qwen,.vox: try await QwenRuntime.prepare(model:model)
        case .lux: try await clone.initialize()
        case .supertonic:
            try await russian.initialize()
            _ = try await Supertonic3ResourceDownloader.loadVoiceStyle(voice.supertonic ?? .m1)
        case .kokoro:
            if !standardReady {
                try await standard.initialize(preloadVoices: [voice.model == .kokoro ? voice.rawValue : Voice.heart.rawValue])
                standardReady = true
            }
        }
    }

    public func render(text raw: String, voice: Voice, speed: Float = 1,
                       reference: Reference? = nil, instruction: String = "", preview: Bool = false,
                       sound: SoundSettings = SoundSettings(), glossary: GlossarySettings = GlossarySettings(),
                       vox: VoxControls = .init(), to url: URL, progress: @Sendable (String) async -> Void = { _ in }) async throws -> Render {
        guard !active else { throw NarrationError.engineBusy }
        active = true
        defer { active = false }
        try Task.checkCancellation()
        guard Script.spoken(raw).count <= 25_000 else { throw NarrationError.tooLong }
        let plan = try DirectedScript.parse(raw, global: instruction, language: voice.language)
        guard !plan.parts.isEmpty else { throw NarrationError.empty }
        if voice.model != .vox && plan.parts.contains(where: { $0.voxPrompt != nil }) {
            throw NarrationError.voxCuesRequireVox
        }
        let parts = preview ? Array(plan.parts.prefix(1)) : plan.parts
        let pronounced = parts.map {
            $0.direction.punctuate(Lexicon.apply($0.section.text,model:voice.model,language:voice.language,settings:glossary))
        }
        if voice.wantsReference {
            guard let reference, !reference.transcript.isEmpty else { throw NarrationError.noReference }
            let source = try AVAudioFile(forReading: reference.url)
            let seconds = Double(source.length) / source.fileFormat.sampleRate
            guard voice.referenceRange.contains(seconds) else { throw NarrationError.badReference }
        }
        let sampleRate = voice.model == .supertonic ? 44_100 : (voice == .own || voice.model == .vox ? 48_000 : 24_000)
        await progress(studioText("Подготовка модели. При первом запуске скачиваются только её файлы…", "Preparing the model. The first run downloads model files only…"))
        var qwenAudio: [[Float]] = []
        var ruStyle: Supertonic3VoiceStyle?
        if voice.model.isMLX {
            let style = parts.map { part in
                part.direction.speed > 1.04 ? "energetic" : (part.direction.gain > 1.08 ? "emphasis" :
                    (part.direction.speed < 0.96 ? "calm" : "conversational"))
            }
            qwenAudio = try await QwenRuntime.render(chunks: pronounced, language: voice.language,
                reference: voice.wantsReference ? reference : nil, model:voice.model,
                voice:voice.voiceDesign, styles:style, vox:vox, voxPrompts:parts.map(\.voxPrompt), progress:progress)
        } else if let voice = voice.supertonic {
            try await russian.initialize()
            ruStyle = try await Supertonic3ResourceDownloader.loadVoiceStyle(voice)
        } else if voice == .own {
            try await clone.initialize()
        } else if !standardReady {
            try await standard.initialize(preloadVoices: [voice.rawValue])
            standardReady = true
        }
        if voice.model == .kokoro {
            await standard.setEnglishCustomLexicon(glossary.stress ? Lexicon.kokoroIPA : [:])
        }
        try Task.checkCancellation()
        let maxSamples = 30 * 60 * sampleRate
        // Keep inference on one lane (the model managers can carry mutable GPU
        // state). A bounded group prepares independent segments while the next
        // one synthesizes; only this actor assembles them, in script order.
        let width = min(3, max(1, ProcessInfo.processInfo.activeProcessorCount - 1))
        var samples = try await withThrowingTaskGroup(of: (Int, [Float]).self, returning: [Float].self) { group in
            var samples = [Float]()
            func appendSilence(_ count: Int) throws {
                guard count <= maxSamples - samples.count else { throw NarrationError.audioLimit }
                samples.append(contentsOf: repeatElement(0, count: count))
            }
            func pad(to time: Double) throws {
                let to = Int((time * Double(sampleRate)).rounded())
                guard samples.count <= to else {
                    throw DirectionError.lateAnchor(time, Double(samples.count - to) / Double(sampleRate))
                }
                try appendSilence(to - samples.count)
            }
            var ready: [Int: [Float]] = [:]
            var next = 0
            func assembleReady() throws {
                while let line = ready.removeValue(forKey: next) {
                    let part = parts[next]
                    if !preview, let t = part.startAt { try pad(to: t) }
                    try appendSilence(Int((part.pauseBefore * Double(sampleRate)).rounded()))
                    guard line.count <= maxSamples - samples.count else { throw NarrationError.audioLimit }
                    samples.append(contentsOf: line.lazy.map { $0 * part.direction.gain })
                    if next + 1 < parts.count && parts[next + 1].startAt == nil {
                        let interval = part.section.paragraphEnd ? part.direction.gap : part.direction.gap / 3.25
                        try appendSilence(Int(Double(sampleRate) * interval))
                    }
                    next += 1
                }
            }
            for (i, part) in parts.enumerated() {
                try Task.checkCancellation()
                // Bound the entire reorder window, not only running children.
                // A slow early chunk cannot cause later PCM to accumulate.
                while i - next >= width {
                    guard let (index, line) = try await group.next() else { throw NarrationError.noAudio }
                    ready[index] = line
                    try assembleReady()
                }
                await progress(studioText("Озвучиваю фрагмент \(i + 1) из \(parts.count)…", "Rendering passage \(i + 1) of \(parts.count)…"))
                let tempo = min(1.28, max(0.74, part.direction.speed * speed))
                let line: [Float]
                if voice.model.isMLX {
                    guard qwenAudio.indices.contains(i) else { throw NarrationError.noAudio }
                    line = qwenAudio[i]
                    qwenAudio[i] = [] // transfer ownership out of the MLX batch
                } else if let ruStyle {
                    line = try await russian.synthesize(text: pronounced[i], language: "ru", style: ruStyle,
                        totalSteps: min(18, max(6, Int(sound.detail))), speed: tempo).samples
                } else if voice == .own, let reference {
                    line = try await clone.synthesize(text: pronounced[i], promptAudio: reference.url,
                        promptText: reference.transcript, speed: tempo, seed: UInt64(1031 + i)).samples
                } else {
                    await standard.setPunctuationPauses([",": .milliseconds(Int((part.direction.gap * 370).rounded()))])
                    line = try await standard.synthesizeDetailed(text: pronounced[i], voice: voice.rawValue, speed: tempo).samples
                }
                let needsTempo = voice.model.isMLX
                group.addTask {
                    try Task.checkCancellation()
                    var audio = try needsTempo ? QwenRuntime.changeTempo(line, speed: tempo, sampleRate: sampleRate) : line
                    guard !audio.isEmpty, audio.allSatisfy(\.isFinite) else { throw NarrationError.noAudio }
                    if let strength = sound.rnnoiseStrength, strength != 0 {
                        audio = try RNNoiseEnhancement.process(audio, sampleRate: sampleRate, strength: strength)
                    }
                    SoundProcess.apply(&audio, rate: sampleRate, settings: sound)
                    if sound.trim { audio = Self.framed(audio, sampleRate: sampleRate) }
                    try Task.checkCancellation()
                    return (i, audio)
                }
            }
            while let (index, line) = try await group.next() {
                ready[index] = line
                try assembleReady()
            }
            if !preview, let end = plan.end { try pad(to: end) }
            return samples
        }
        try Task.checkCancellation()
        if let strength = sound.deepFilterStrength, strength != 0 {
            await progress(studioText("Обрабатываю голос в DeepFilterNet…", "Processing audio with DeepFilterNet…"))
            samples = try await DeepFilterEnhancement.process(samples, sampleRate: sampleRate, strength: strength)
        }
        await progress(studioText("Готовлю WAV для монтажа…", "Preparing the WAV for editing…"))
        try Task.checkCancellation()
        if let target = sound.masterLUFS {
            VoiceMaster.apply(&samples,rate:sampleRate,target:target,headroom:sound.outputHeadroom)
        }
        return try Self.write(samples, sampleRate: sampleRate, headroom: sound.outputHeadroom,
                              keepLevel: sound.masterLUFS != nil, to: url)
    }


    public static func masterPreview(from input: URL, to output: URL, settings: SoundSettings) async throws -> Render {
        guard let strength = settings.deepFilterStrength, strength != 0 else {
            return try masterSample(from: input, to: output, settings: settings)
        }
        let source = try AVAudioFile(forReading: input)
        let rate = Int(source.processingFormat.sampleRate)
        let raw = try readMono(source, limit: 4_800_000)
        var cleaned = try await DeepFilterEnhancement.process(raw, sampleRate: rate, strength: strength)
        SoundProcess.apply(&cleaned, rate: rate, settings: settings)
        if let target = settings.masterLUFS {
            VoiceMaster.apply(&cleaned, rate: rate, target: target, headroom: settings.outputHeadroom)
        }
        try Task.checkCancellation()
        return try write(cleaned, sampleRate: rate, headroom: settings.outputHeadroom,
                         keepLevel: settings.masterLUFS != nil, to: output)
    }

    public static func masterSample(from input:URL,to output:URL,settings:SoundSettings) throws -> Render {
        let f=try AVAudioFile(forReading:input)
        let rate=Int(f.processingFormat.sampleRate)
        var samples=try readMono(f,limit:4_800_000)
        if let strength = settings.rnnoiseStrength, strength != 0 {
            samples = try RNNoiseEnhancement.process(samples, sampleRate: rate, strength: strength)
        }
        SoundProcess.apply(&samples,rate:rate,settings:settings)
        if let target=settings.masterLUFS {
            VoiceMaster.apply(&samples,rate:rate,target:target,headroom:settings.outputHeadroom)
        }
        return try write(samples,sampleRate:rate,headroom:settings.outputHeadroom,keepLevel:settings.masterLUFS != nil,to:output)
    }
    static func readMono(_ f:AVAudioFile,limit:Int) throws -> [Float] {
        let expected=Int(f.length)
        guard expected>0, expected<=limit,
              let b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:16_384) else { throw NarrationError.noAudio }
        var result=[Float](); result.reserveCapacity(expected)
        while result.count<expected {
            try Task.checkCancellation()
            let count=min(16384,expected-result.count)
            try f.read(into:b,frameCount:AVAudioFrameCount(count))
            guard b.frameLength>0, let x=b.floatChannelData?[0] else { throw NarrationError.noAudio }
            result.append(contentsOf:UnsafeBufferPointer(start:x,count:Int(b.frameLength)))
        }
        guard result.count==expected else { throw NarrationError.noAudio }
        return result
    }

    private static func framed(_ input: [Float], sampleRate: Int) -> [Float] {
        let edge = sampleRate / 32
        let peak = input.reduce(Float(0)) { max($0, abs($1)) }
        let threshold = max(Float(0.00015), peak * 0.0015)
        guard let start = input.firstIndex(where: { abs($0) > threshold }),
              let end = input.lastIndex(where: { abs($0) > threshold }) else { return input }
        let a = max(0, start - edge), b = min(input.count, end + edge + 1)
        var line = Array(input[a..<b])
        let fade = min(sampleRate / 240, line.count / 2)
        for i in 0..<fade {
            let g = Float(i) / Float(fade)
            line[i] *= g
            line[line.count - 1 - i] *= g
        }
        return line
    }

    private static func write(_ source: [Float], sampleRate: Int, headroom: Double, keepLevel:Bool=false, to url: URL) throws -> Render {
        let peak = source.reduce(0 as Float) { max($0, abs($1)) }
        guard peak > 0.001 else { throw NarrationError.noAudio }
        let active = source.reduce(into: (n: 0, power: 0.0)) { state, x in
            if abs(x) > peak * 0.012 {
                state.n += 1
                state.power += Double(x) * Double(x)
            }
        }
        let rms = sqrt(active.power / Double(max(1, active.n)))
        // Conservative voice stem: RMS target ~-20 dBFS with a -3 dBFS peak cap.
        // This is neither LUFS certification nor loudness processing of a final video mix.
        let gain = Float(min(10.0, keepLevel ? 1 : 0.10 / max(0.00001, rms), pow(10, -min(9, max(1, headroom)) / 20) / Double(peak)))
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                         channels: 1, interleaved: false) else { throw NarrationError.invalidOutput }
        // Write on the destination volume, seal the WAV, then publish with
        // rename. Cancellation or an I/O failure leaves an older export intact.
        let staging = url.deletingLastPathComponent().appendingPathComponent(".narrator-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let pending = staging.appendingPathComponent("audio.wav")
        let destination = try AVAudioFile(forWriting: pending, settings: format.settings,
                                          commonFormat: .pcmFormatFloat32, interleaved: false)
        for start in stride(from: 0, to: source.count, by: 16_384) {
            try Task.checkCancellation()
            let count = min(16_384, source.count - start)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
                  let dst = buffer.floatChannelData?[0] else { throw NarrationError.invalidOutput }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { dst[i] = source[start + i] * gain }
            try destination.write(from: buffer)
        }
        destination.close()
        try Task.checkCancellation()
        let moved = pending.withUnsafeFileSystemRepresentation { src in
            url.withUnsafeFileSystemRepresentation { dst in
                guard let src, let dst else { return false }
                return Darwin.rename(src, dst) == 0
            }
        }
        guard moved else { throw NarrationError.invalidOutput }
        return Render(url: url, duration: Double(source.count) / Double(sampleRate),
                      peakDB: 20 * log10(Double(peak * gain)), sampleRate: sampleRate)
    }
}
