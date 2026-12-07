import Foundation
import Darwin
import AVFoundation

public enum SpeechModel: String, CaseIterable, Identifiable, Sendable {
    case kokoro, supertonic, lux, qwen, vox
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .kokoro: "Kokoro 82M"
        case .supertonic: "Supertonic 3"
        case .lux: "LuxTTS"
        case .qwen: "Qwen3-TTS 1.7B · 8-bit"
        case .vox: "VoxCPM2 · Studio BF16"
        }
    }
    public var label: String {
        switch self {
        case .kokoro: studioText("EN · готовые голоса · быстрый черновик", "EN · built-in voices · quick drafts")
        case .supertonic: studioText("RU · готовые голоса · длинные ролики", "RU · built-in voices · long-form narration")
        case .lux: studioText("EN · свой голос · 48 кГц", "EN · your voice · 48 kHz")
        case .qwen: studioText("RU / EN · свой голос · подробная подача", "RU / EN · your voice · delivery controls")
        case .vox: studioText("RU / EN · дизайн и клонирование · 48 кГц", "RU / EN · voice design and cloning · 48 kHz")
        }
    }
    public var summary: String {
        switch self {
        case .kokoro: studioText("Для длинного английского текста и быстрых дублей. Есть выбор дикторов, собственного референса нет. Быстрее подбирать текст и паузы, чем на большой модели.", "For long English scripts and quick takes. Choose a built-in voice; personal references are not supported. It is faster to iterate on wording and pauses than with larger models.")
        case .supertonic: studioText("Для русской озвучки без референса. Четыре голоса и настраиваемое число шагов. Сложные имена и ударения проверьте на коротком дубле.", "For Russian narration without a reference. Four voices and adjustable steps. Check difficult names and stress in a short take.")
        case .lux: studioText("Для английской речи своим голосом. WAV 48 кГц, короткий референс на 3–5 секунд. На длинном тексте может понадобиться перегенерация отдельных фраз.", "For English narration in your own voice. Exports 48 kHz WAV and uses a 3–5 second reference. Long scripts may need individual lines rendered again.")
        case .qwen: studioText("Для финальной озвучки своим голосом на русском или английском. Локальная 8-битная версия с GPU MLX. Около 3,1 ГБ весов; лучше проверить несколько коротких фраз, прежде чем запускать длинный текст.", "For final narration in your own voice in Russian or English. Local 8-bit MLX version for GPU acceleration. About 3.1 GB of weights. Test a few short lines before a long script.")
        case .vox: studioText("Для финальной дорожки. Полный BF16 без 4/8-битного квантования, 4,96 ГБ весов. Два встроенных тембра или свой референс. По нагрузке тяжелее; сначала оцените короткий дубль.", "For the final voice track. Full BF16 without 4/8-bit quantization, 4.96 GB of weights. Two built-in voices or your own reference. It is more demanding, so start with a short take.")
        }
    }
    public var published: String {
        switch self {
        case .kokoro: studioText("Внешний тест FluidAudio на M5 Pro: 31× real-time у одной ANE-конфигурации; это не замер этой сборки.", "A FluidAudio test on M5 Pro reported 31× real-time for one ANE configuration. This build was not measured in that test.")
        case .supertonic: studioText("В тесте FluidAudio int6 сохранял текст стабильнее int4 на длинных английских фразах. На русский результат автоматически не переносится.", "In FluidAudio testing, int6 was more stable than int4 on long English phrases. This does not establish the same result for Russian.")
        case .lux: studioText("Авторы Core ML-порта сообщают до ~92× real-time на ядре GPU при полном пакете. Это не время ожидания первого результата в приложении.", "The Core ML port reports up to about 92× real-time for GPU processing with the full package. This is not app time to first audio.")
        case .qwen: studioText("Авторы публикуют отдельные RU-бенчмарки. В независимом тесте на RTX 3090 Ti были и точные фразы, и повтор слов референса. Эти результаты не измеряют скорость Apple Silicon.", "The authors publish separate Russian benchmarks. An independent RTX 3090 Ti test found both accurate phrases and occasional reference repetition; it does not measure Apple Silicon performance.")
        case .vox: studioText("OpenBMB публикует результаты Seed-TTS и многоязычных тестов; 48 кГц описывает формат, а не гарантирует естественность. Большая модель не обязательно лучше на каждом голосе.", "OpenBMB publishes Seed-TTS and multilingual results. The 48 kHz format does not guarantee naturalness, and a larger model is not better for every voice.")
        }
    }
    public var repository: String {
        switch self {
        case .kokoro: "FluidInference/kokoro-82m-coreml"
        case .supertonic: "FluidInference/supertonic-3-coreml"
        case .lux: "FluidInference/luxtts-coreml"
        case .qwen: "mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit"
        case .vox: "mlx-community/VoxCPM2-bf16"
        }
    }
    public var license: String {
        switch self {
        case .kokoro, .qwen, .vox: "Apache 2.0"
        case .supertonic: "Open RAIL-M"
        case .lux: studioText("Apache 2.0 · модель", "Apache 2.0 · model")
        }
    }
    public var url: URL { URL(string: "https://huggingface.co/" + repository)! }
    public var source: URL {
        switch self {
        case .kokoro, .supertonic: URL(string: "https://github.com/FluidInference/FluidAudio/blob/main/Documentation/TTS/Benchmarks.md")!
        case .lux: URL(string: "https://github.com/FluidInference/FluidAudio/blob/main/Documentation/TTS/LuxTts.md")!
        case .qwen: URL(string: "https://github.com/QwenLM/Qwen3-TTS#evaluation")!
        case .vox: URL(string: "https://github.com/OpenBMB/VoxCPM#evaluation")!
        }
    }
    public var independent: URL? {
        self == .qwen ? URL(string: "https://github.com/meshoklv/ru-speech-bench/blob/master/docs/engines/qwen3-tts.md") : nil
    }
    public var languages: [Language] {
        switch self {
        case .kokoro, .lux: [.english]
        case .supertonic: [.russian]
        case .qwen,.vox: [.english,.russian]
        }
    }
    public var requiresReference: Bool { self == .qwen || self == .lux }
    public var isMLX: Bool { self == .qwen || self == .vox }
    public func voices(_ lang: Language) -> [Voice] {
        switch self {
        case .kokoro: [.heart,.bella,.adam]
        case .supertonic: [.m1,.m2,.f1,.f2]
        case .lux: [.own]
        case .qwen: [lang == .russian ? .qwenRU : .qwenEN]
        case .vox: lang == .russian ? [.voxRUMale,.voxRUFemale,.voxRUClone] : [.voxENMale,.voxENFemale,.voxENClone]
        }
    }
}

public struct PublicModelInfo: Decodable, Sendable {
    public let sha: String?
    public let downloads: Int?
    public let likes: Int?
    public let lastModified: String?
    public static func fetch(_ model: SpeechModel) async throws -> Self {
        let url = URL(string: "https://huggingface.co/api/models/" + model.repository)!
        var request = URLRequest(url:url)
        request.timeoutInterval = 15
        let (data,response) = try await URLSession.shared.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Self.self,from:data)
    }
}

/// Native VoxCPM2 generation controls, independent of mastering and
/// timeline directives. A blank prompt retains the built-in narration style.
public struct VoxControls: Codable, Equatable, Sendable {
    public static let maxPromptLength = 320
    public static let stepRange = 4...30
    public static let guidanceRange = 1.0...3.0
    public var prompt: String
    public var steps: Int
    public var guidance: Double

    public init(prompt: String = "", steps: Int = 16, guidance: Double = 2) {
        self.prompt = prompt
        self.steps = steps
        self.guidance = guidance
    }

    /// The MLX port serializes native instructions as (instruction)text.
    /// Strip both kinds of parentheses before forwarding; keep the script separate.
    func validated() throws -> Self {
        guard Self.stepRange.contains(steps), guidance.isFinite, Self.guidanceRange.contains(guidance) else {
            throw ModelError.invalidVoxControls
        }
        let cleaned = prompt.filter { !"()（）".contains($0) }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard cleaned.unicodeScalars.count <= Self.maxPromptLength else { throw ModelError.invalidVoxControls }
        return Self(prompt: cleaned, steps: steps, guidance: guidance)
    }
}

public enum ModelError: LocalizedError {
    case workerMissing, runtimeMissing, notReady, worker(String), timedOut, invalidVoxControls
    public var errorDescription: String? {
        switch self {
        case .workerMissing: studioText("Не найден локальный модуль Qwen.", "The local Qwen worker is missing.")
        case .runtimeMissing: studioText("Не установлен локальный MLX. Откройте «Модели» и нажмите «Подготовить».", "Local MLX is not installed. Open Model Library and choose Prepare.")
        case .notReady: studioText("Сначала подготовьте модель в каталоге.", "Prepare this model in the library first.")
        case .worker(let s): "MLX: \(s)"
        case .timedOut: studioText("Локальный MLX не отвечает. Повторите запуск или разделите сценарий.", "Local MLX isn't responding. Retry or split the script into shorter parts.")
        case .invalidVoxControls: studioText("VoxCPM2: подсказка до 320 символов, 4–30 шагов, сила подсказки 1,0–3,0.", "VoxCPM2: up to 320 characters of direction, 4–30 steps, and guidance from 1.0 to 3.0.")
        }
    }
}

public enum QwenRuntime {
    static var home: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceNarrator/MLXBackend",isDirectory:true)
    }
    static var interpreter: URL { home.appendingPathComponent("venv/bin/python") }
    public static var installed: Bool {
        FileManager.default.isExecutableFile(atPath:interpreter.path) &&
        FileManager.default.fileExists(atPath:home.appendingPathComponent("venv/lib/python3.12/site-packages/mlx_audio/__init__.py").path)
    }

    private static func script() throws -> URL {
        if let url = Bundle.main.url(forResource:"qwen_worker",withExtension:"py") { return url }
        if let path = ProcessInfo.processInfo.environment["VOICE_NARRATOR_QWEN_WORKER"],
           FileManager.default.fileExists(atPath:path) { return URL(fileURLWithPath:path) }
        throw ModelError.workerMissing
    }

    private struct Result: Decodable { let ready: Bool? }
    private struct Progress: Decodable { let completed: Int; let total: Int }
    private struct Payload: Encodable {
        let chunks: [String]; let language: String; let reference: String?; let transcript: String?
        let voice: String; let styles: [String]; let vox: VoxControls?; let voxPrompts: [String?]?
    }

    private static func run(executable: URL, args: [String], folder: URL, input: Data? = nil,
                            idleTimeout: Duration, hardTimeout: Duration? = nil,
                            progress: @Sendable (String) async -> Void = { _ in }) async throws {
        let log = folder.appendingPathComponent(UUID().uuidString + ".log")
        FileManager.default.createFile(atPath:log.path,contents:nil)
        let handle = try FileHandle(forWritingTo:log)
        defer { try? handle.close() }
        var inputFile: FileHandle?
        if let input {
            let file = folder.appendingPathComponent("request.json")
            try input.write(to:file,options:.atomic)
            inputFile = try FileHandle(forReadingFrom:file)
        }
        defer {
            try? inputFile?.close()
            if input != nil { try? FileManager.default.removeItem(at:folder.appendingPathComponent("request.json")) }
        }
        let proc = Process()
        proc.executableURL = executable
        proc.arguments = args
        proc.standardInput = inputFile ?? FileHandle.nullDevice
        proc.standardOutput = handle
        proc.standardError = handle
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey:"HF_TOKEN")
        env.removeValue(forKey:"HUGGING_FACE_HUB_TOKEN")
        env["HF_HUB_DISABLE_TELEMETRY"] = "1"
        env["HF_HUB_DISABLE_IMPLICIT_TOKEN"] = "1"
        env["PYTHONUNBUFFERED"] = "1"
        proc.environment = env
        try Task.checkCancellation()
        try proc.run()
        let clock = ContinuousClock()
        let start = clock.now
        var lastSignal = start
        var last = 0
        do {
            while proc.isRunning {
                try await Task.sleep(for: .milliseconds(260))
                if input != nil,
                   let data = try? Data(contentsOf:folder.appendingPathComponent("progress.json")),
                   let value = try? JSONDecoder().decode(Progress.self,from:data),
                   value.completed > last, value.completed <= value.total {
                    last = value.completed
                    lastSignal = clock.now
                    await progress(studioText("MLX: фрагмент \(value.completed) из \(value.total)", "MLX: passage \(value.completed) of \(value.total)"))
                }
                let now = clock.now
                if proc.isRunning &&
                    (now - lastSignal >= idleTimeout || now - start >= (hardTimeout ?? idleTimeout)) {
                    throw ModelError.timedOut
                }
            }
            try Task.checkCancellation()
        } catch {
            // Some native workers cannot service SIGTERM while blocked in GPU
            // code. Give them a short grace period, then reap without an
            // unbounded synchronous wait; detached sleep also works on cancel.
            if proc.isRunning {
                proc.terminate()
                await Task.detached { try? await Task.sleep(for: .seconds(1)) }.value
                if proc.isRunning { _ = Darwin.kill(proc.processIdentifier, SIGKILL) }
                for _ in 0..<4 where proc.isRunning {
                    await Task.detached { try? await Task.sleep(for: .milliseconds(100)) }.value
                }
            }
            throw error
        }
        if proc.terminationStatus != 0 {
            let tail: String
            if let reader = try? FileHandle(forReadingFrom:log) {
                defer { try? reader.close() }
                let end = (try? reader.seekToEnd()) ?? 0
                try? reader.seek(toOffset: end > 4096 ? end - 4096 : 0)
                let bytes = (try? reader.read(upToCount:4096)) ?? Data()
                tail = String(decoding: bytes, as: UTF8.self).split(separator:"\n").last.map(String.init) ?? studioText("не удалось запустить локальный движок", "could not start the local engine")
            } else {
                tail = studioText("не удалось запустить локальный движок", "could not start the local engine")
            }
            // Tracebacks may include raw text or local reference paths. Render
            // errors are intentionally generic; setup logs contain no script.
            throw ModelError.worker(input == nil ? String(tail.prefix(240)) : studioText("Синтез прерван локальным процессом. Попробуйте короткий фрагмент.", "The local process stopped synthesis. Try a shorter passage."))
        }
    }

    private static func acquireLane() throws -> Int32 {
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true)
        let lockURL = home.appendingPathComponent("engine.lock")
        let fd = lockURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 as Int32 }
            return Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        }
        guard fd >= 0 else { throw ModelError.worker(studioText("Не удалось открыть блокировку MLX.", "Couldn't open the MLX lock.")) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            _ = Darwin.close(fd)
            if busy { throw NarrationError.engineBusy }
            throw ModelError.worker(studioText("Не удалось заблокировать MLX.", "Couldn't acquire the MLX lock."))
        }
        return fd
    }

    private static func workspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("VoiceNarrator-mlx-" + UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return dir
    }
    public static func prepare(model: SpeechModel = .qwen) async throws {
        let lane = try acquireLane()
        defer { _ = Darwin.close(lane) }
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at:dir) }
        if !installed {
            let candidates = ["/opt/homebrew/bin/uv","/usr/local/bin/uv"]
            guard let uv = candidates.first(where:{FileManager.default.isExecutableFile(atPath:$0)}) else {
                throw ModelError.runtimeMissing
            }
            try FileManager.default.createDirectory(at:home,withIntermediateDirectories:true)
            try await run(executable:URL(fileURLWithPath:uv),args:["venv","--python","3.12",home.appendingPathComponent("venv").path],folder:dir,idleTimeout:.seconds(300))
            try await run(executable:URL(fileURLWithPath:uv),args:["pip","install","--python",interpreter.path,"mlx-audio==0.6.9"],folder:dir,idleTimeout:.seconds(900))
        }
        try await run(executable:interpreter,args:[try script().path,"download",dir.path,model.rawValue],folder:dir,idleTimeout:.seconds(1800))
    }
    public static func status(model: SpeechModel = .qwen) async -> Bool {
        guard installed, let worker = try? script(), let dir = try? workspace() else { return false }
        defer { try? FileManager.default.removeItem(at:dir) }
        guard (try? await run(executable:interpreter,args:[worker.path,"status",dir.path,model.rawValue],folder:dir,idleTimeout:.seconds(30))) != nil,
              let data = try? Data(contentsOf:dir.appendingPathComponent("result.json")),
              let r = try? JSONDecoder().decode(Result.self,from:data) else { return false }
        return r.ready == true
    }

    public static func render(chunks: [String], language: Language, reference: Reference?, model: SpeechModel = .qwen,
                       voice: String = "male", styles: [String] = [], vox: VoxControls = .init(),
                       voxPrompts: [String?] = [], progress: @Sendable (String) async -> Void) async throws -> [[Float]] {
        let voxPayload = model == .vox ? try vox.validated() : nil
        guard installed else { throw ModelError.runtimeMissing }
        let lane = try acquireLane()
        defer { _ = Darwin.close(lane) }
        let ready = await status(model:model)
        try Task.checkCancellation()
        guard ready else { throw ModelError.notReady }
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at:dir) }
        let request = try JSONEncoder().encode(Payload(chunks:chunks,language:language == .russian ? "russian" : "english",
                                                       reference:reference?.url.path,transcript:reference?.transcript,
                                                       voice:voice,styles:styles,vox:voxPayload,
                                                       voxPrompts:model == .vox && !voxPrompts.isEmpty ? voxPrompts : nil))
        try await run(executable:interpreter,args:[try script().path,"render",dir.path,model.rawValue],folder:dir,input:request,idleTimeout:.seconds(300),
                      hardTimeout:.seconds(5400),progress:progress)
        var total = 0
        return try chunks.indices.map { i in
            try Task.checkCancellation()
            let file = try AVAudioFile(forReading:dir.appendingPathComponent(String(format:"%04d.wav",i)))
            guard file.processingFormat.sampleRate == (model == .vox ? 48000 : 24000) else { throw NarrationError.noAudio }
            total += Int(file.length)
            guard total <= Int(file.processingFormat.sampleRate) * 30 * 60 else { throw NarrationError.audioLimit }
            return try Engine.readMono(file,limit:1_920_000)
        }
    }

    public static func changeTempo(_ samples: [Float], speed: Float, sampleRate: Int = 24_000) throws -> [Float] {
        try Task.checkCancellation()
        guard speed.isFinite, speed > 0, (8_000...192_000).contains(sampleRate) else { throw NarrationError.invalidOutput }
        guard abs(speed-1) > 0.008, !samples.isEmpty else { return samples }
        let engine = AVAudioEngine(), node = AVAudioPlayerNode(), pitch = AVAudioUnitTimePitch()
        let rate = Double(sampleRate)
        let pad: Int = 4096
        let format = AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)!
        let totalIn = samples.count+pad*2
        let input = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(totalIn))!
        input.frameLength = AVAudioFrameCount(totalIn)
        let dst = input.floatChannelData![0]
        for j in 0..<totalIn { dst[j] = j>=pad && j<pad+samples.count ? samples[j-pad] : 0 }
        engine.attach(node); engine.attach(pitch)
        engine.connect(node,to:pitch,format:format); engine.connect(pitch,to:engine.mainMixerNode,format:format)
        pitch.rate = speed
        try engine.enableManualRenderingMode(.offline,format:format,maximumFrameCount:4096)
        try engine.start()
        defer { node.stop(); engine.stop() }
        node.scheduleBuffer(input,completionHandler:nil)
        node.play()
        let buffer = AVAudioPCMBuffer(pcmFormat:engine.manualRenderingFormat,frameCapacity:4096)!
        let target = Int((Double(totalIn)/Double(speed)).rounded()) + 2048
        var output = [Float]()
        var retries = 0
        while output.count < target {
            try Task.checkCancellation()
            let n = AVAudioFrameCount(min(4096,target-output.count))
            switch try engine.renderOffline(n,to:buffer) {
            case .success:
                guard buffer.frameLength > 0, let src = buffer.floatChannelData?[0] else { throw NarrationError.noAudio }
                output.append(contentsOf:UnsafeBufferPointer(start:src,count:Int(buffer.frameLength)))
                retries = 0
            case .cannotDoInCurrentContext,.insufficientDataFromInputNode:
                retries += 1
                if retries > 24 { throw NarrationError.invalidOutput }
            case .error: throw NarrationError.invalidOutput
            @unknown default: throw NarrationError.invalidOutput
            }
        }
        return output
    }
}
