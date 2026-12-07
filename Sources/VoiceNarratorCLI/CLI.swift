import AVFoundation
import CryptoKit
import Darwin
import Foundation
import MachO
import NarrationCore

private let schemaVersion = 1

private struct Failure: Error {
    let code: String
    let message: String
    let status: Int32
    init(_ code: String, _ message: String, _ status: Int32 = 2) {
        self.code = code
        self.message = message
        self.status = status
    }
}

private struct Options {
    let values: [String: String]
    let flags: Set<String>

    init(_ args: ArraySlice<String>, values keys: Set<String>, flags flagKeys: Set<String> = []) throws {
        var remaining = args.makeIterator()
        var values: [String: String] = [:]
        var flags: Set<String> = []
        while let key = remaining.next() {
            guard values[key] == nil, !flags.contains(key) else {
                throw Failure("invalid_arguments", "Repeated flag: \(key)")
            }
            if keys.contains(key) {
                guard let value = remaining.next(), !value.hasPrefix("--"), !value.isEmpty else {
                    throw Failure("invalid_arguments", "Missing value for \(key)")
                }
                values[key] = value
            } else if flagKeys.contains(key) {
                flags.insert(key)
            } else {
                throw Failure("invalid_arguments", "Unknown flag: \(key)")
            }
        }
        self.values = values
        self.flags = flags
    }

    subscript(_ key: String) -> String? { values[key] }
    func required(_ key: String) throws -> String {
        guard let value = self[key] else { throw Failure("invalid_arguments", "\(key) is required") }
        return value
    }

    func voice() throws -> Voice {
        guard let voice = Voice(rawValue: try required("--voice")) else {
            throw Failure("unknown_voice", "Unknown voice ID. Use the models command.")
        }
        return voice
    }
}

private enum Preset: String, CaseIterable {
    case dry, natural, warm, dark, clear, soft, studio
    var style: SoundPreset {
        switch self {
        case .dry: .dry
        case .natural: .natural
        case .warm: .warm
        case .dark: .dark
        case .clear: .clear
        case .soft: .soft
        case .studio: .studio
        }
    }
}

private let usage = """
voice-narrator help
voice-narrator models
voice-narrator prepare --voice ID [--quiet]
voice-narrator video --job JOB.json [--dry-run] [--quiet]
voice-narrator render --voice ID --input TXT_OR_MARKDOWN_OR_DASH --out FILE.wav
  [--preset dry|natural|warm|dark|clear|soft|studio] [--speed 0.85..1.18]
  [--direction COMMANDS] [--reference AUDIO --transcript-file TXT --voice-consent]
  [--preview] [--force] [--quiet] [--no-dictionary]

Run a command for one JSON object on stdout. '-' reads UTF-8 from stdin.
Use 'models' for IDs. Help and model discovery do not load or download weights.
"""

private func stderr(_ text: String) {
    try? FileHandle.standardError.write(contentsOf: Data((text + "\n").utf8))
}

private func models() -> [[String: Any]] {
    SpeechModel.allCases.map { model in
        ["id": model.id, "title": model.title, "license": model.license,
         "upstream": model.url.absoluteString, "runtime": model.isMLX ? "mlx" : "coreml",
         "voices": model.languages.flatMap { language in
            model.voices(language).map { voice -> [String: Any] in
                var entry: [String: Any] = ["id": voice.id, "title": voice.title,
                    "language": voice.language.id, "reference_required": voice.wantsReference]
                if voice.wantsReference {
                    entry["reference_seconds"] = [voice.referenceRange.lowerBound, voice.referenceRange.upperBound]
                }
                return entry
            }
         }]
    }
}

private func setupBundledRuntime() {
    guard getenv("VOICE_NARRATOR_QWEN_WORKER") == nil else { return }
    var size: UInt32 = UInt32(PATH_MAX)
    var path = [CChar](repeating: 0, count: Int(size))
    if _NSGetExecutablePath(&path, &size) != 0 {
        path = [CChar](repeating: 0, count: Int(size))
        guard _NSGetExecutablePath(&path, &size) == 0 else { return }
    }
    let executable = String(decoding: path.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
    let bin = URL(fileURLWithPath: executable).resolvingSymlinksInPath().deletingLastPathComponent()
    let bundled = bin.deletingLastPathComponent().appendingPathComponent("Resources/qwen_worker.py")
    let checkout = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent("Resources/qwen_worker.py")
    for candidate in [bundled, checkout] where FileManager.default.isReadableFile(atPath: candidate.path) {
        setenv("VOICE_NARRATOR_QWEN_WORKER", candidate.path, 0)
        return
    }
}

private func inputURL(_ path: String) -> URL {
    URL(fileURLWithPath: path).standardizedFileURL
}

private func ensureRegularInput(_ url: URL) throws {
    guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
        throw Failure("invalid_input", "An input is missing or is not a regular file.", 3)
    }
}

private func readUTF8(_ url: URL?, byteLimit: Int) throws -> String {
    do {
        let handle: FileHandle
        if let url { try ensureRegularInput(url); handle = try FileHandle(forReadingFrom: url) }
        else { handle = FileHandle.standardInput }
        defer { if url != nil { try? handle.close() } }
        var data = Data()
        while data.count <= byteLimit,
              let bytes = try handle.read(upToCount: min(32768, byteLimit + 1 - data.count)),
              !bytes.isEmpty {
            data.append(bytes)
        }
        guard data.count <= byteLimit, let body = String(data: data, encoding: .utf8) else {
            throw Failure("invalid_input", "Input must be UTF-8 and at most \(byteLimit) bytes.", 3)
        }
        if body.hasPrefix("\u{feff}") { return String(body.dropFirst()) }
        return body
    } catch let failure as Failure {
        throw failure
    } catch {
        throw Failure("invalid_input", "Could not read the input.", 3)
    }
}

private func sameFile(_ a: URL, _ b: URL) -> Bool {
    if a.resolvingSymlinksInPath() == b.resolvingSymlinksInPath() { return true }
    var aStat = stat()
    var bStat = stat()
    return Darwin.lstat(a.resolvingSymlinksInPath().path, &aStat) == 0 && Darwin.lstat(b.resolvingSymlinksInPath().path, &bStat) == 0 &&
        aStat.st_dev == bStat.st_dev && aStat.st_ino == bStat.st_ino
}

private func outputAvailable(_ url: URL, allowReplace: Bool) throws {
    var info = stat()
    if Darwin.lstat(url.path, &info) == 0 {
        guard allowReplace else {
            throw Failure("output_exists", "Output already exists. Pass --force to replace a regular file.", 5)
        }
        guard info.st_mode & S_IFMT == S_IFREG else {
            throw Failure("invalid_output", "Refusing to replace anything other than a regular file.", 5)
        }
    } else if errno != ENOENT {
        throw Failure("invalid_output", "Could not inspect the output path.", 5)
    }
}

private func finalize(_ temporary: URL, _ destination: URL, replace: Bool) throws {
    try outputAvailable(destination, allowReplace: replace)
    let result = replace ? Darwin.rename(temporary.path, destination.path)
                         : Darwin.link(temporary.path, destination.path)
    if result != 0 {
        let failure = errno
        if !replace && failure == EEXIST {
            throw Failure("output_exists", "Output appeared during rendering; it was not overwritten.", 5)
        }
        throw Failure("invalid_output", "Could not publish WAV: \(String(cString: strerror(failure))).", 5)
    }
}

private func render(_ opts: Options, engine: Engine) async throws -> [String: Any] {
    let voice = try opts.voice()
    let input = try opts.required("--input")
    let source = input == "-" ? nil : inputURL(input)
    let output = inputURL(try opts.required("--out"))
    let replace = opts.flags.contains("--force")
    let preview = opts.flags.contains("--preview")
    let quiet = opts.flags.contains("--quiet")
    guard output.pathExtension.lowercased() == "wav" else {
        throw Failure("invalid_output", "--out must point to a .wav file.", 5)
    }
    guard let speed = Float(opts["--speed"] ?? "1"), speed.isFinite, (0.85...1.18).contains(speed) else {
        throw Failure("invalid_arguments", "--speed must be 0.85 through 1.18.")
    }
    guard let preset = Preset(rawValue: opts["--preset"] ?? "studio") else {
        throw Failure("invalid_arguments", "Unknown --preset. See help.")
    }
    let text = try readUTF8(source, byteLimit: 256_000)
    var inputFiles = [source].compactMap { $0 }
    let direction = opts["--direction"] ?? ""
    let reference: Reference?
    let anyReferenceFlag = opts["--reference"] != nil || opts["--transcript-file"] != nil ||
        opts.flags.contains("--voice-consent")
    if voice.wantsReference {
        guard let audio = opts["--reference"], let transcript = opts["--transcript-file"],
              opts.flags.contains("--voice-consent") else {
            throw Failure("reference_required", "This voice requires --reference, --transcript-file and --voice-consent.")
        }
        let audioPath = inputURL(audio)
        let transcriptPath = inputURL(transcript)
        try ensureRegularInput(audioPath)
        let exactText = try readUTF8(transcriptPath, byteLimit: 16_384)
        guard !exactText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure("invalid_input", "The reference transcript is empty.", 3)
        }
        reference = Reference(url: audioPath, transcript: exactText)
        inputFiles += [audioPath, transcriptPath]
    } else {
        guard !anyReferenceFlag else {
            throw Failure("invalid_arguments", "This voice does not accept a reference.")
        }
        reference = nil
    }
    guard !inputFiles.contains(where: { sameFile($0, output) }) else {
        throw Failure("invalid_output", "Output must not replace an input.", 5)
    }
    try outputAvailable(output, allowReplace: replace)

    let workspace = output.deletingLastPathComponent().appendingPathComponent(".voice-narrator-" + UUID().uuidString)
    do {
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    } catch {
        throw Failure("invalid_output", "Parent directory must exist and be writable.", 5)
    }
    defer { try? FileManager.default.removeItem(at: workspace) }
    let temporary = workspace.appendingPathComponent("staged.wav")
    let glossary = !opts.flags.contains("--no-dictionary")
    let result = try await engine.render(text: text, voice: voice, speed: speed, reference: reference,
                                         instruction: direction, preview: preview, sound: preset.style.settings,
                                         glossary: .init(abbreviations: glossary, slang: glossary, stress: glossary),
                                         to: temporary) { update in
        if !quiet { stderr(update) }
    }
    try Task.checkCancellation()
    guard result.duration.isFinite, result.duration > 0, result.peakDB.isFinite, result.sampleRate > 0 else {
        throw Failure("render_failed", "The audio engine did not produce a valid track.", 4)
    }
    try finalize(temporary, output, replace: replace)
    return ["ok": true, "command": "render", "output": output.path, "model": voice.model.id, "voice": voice.id,
            "duration_seconds": result.duration, "sample_rate_hz": result.sampleRate,
            "peak_dbfs": result.peakDB, "preview": preview, "preset": preset.rawValue]
}

private struct VideoJob: Decodable {
    struct ReferenceInput: Decodable {
        let audio: String
        let transcript: String
        let consent: Bool
    }
    let schema_version: Int
    let job_id: String
    let input: String
    let output: String
    let voice: String
    let preset: String?
    let speed: Float?
    let direction: String?
    let preview: Bool?
    let no_dictionary: Bool?
    let reference: ReferenceInput?
    let vox_controls: VoxControls?
    let rnnoise_strength: Double?
    let mastering_override: SoundSettings?
    let deep_filter_strength: Double?

    private static let keys: Set<String> = [
        "schema_version", "job_id", "input", "output", "voice", "preset", "speed",
        "direction", "preview", "no_dictionary", "reference", "vox_controls", "rnnoise_strength", "deep_filter_strength", "mastering_override"
    ]
    private static let referenceKeys: Set<String> = ["audio", "transcript", "consent"]

    static func read(from path: URL) throws -> Self {
        let text = try readUTF8(path, byteLimit: 65_536)
        let data = Data(text.utf8)
        guard let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw Failure("invalid_job", "Expected a JSON object in --job.", 3)
        }
        guard Set(fields.keys).isSubset(of: keys),
              (fields["reference"] as? [String: Any]).map({ Set($0.keys).isSubset(of: referenceKeys) }) != false else {
            throw Failure("invalid_job", "Unknown field in the job or reference.", 3)
        }
        guard let job = try? JSONDecoder().decode(Self.self, from: data),
              job.schema_version == 1,
              job.job_id.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$"#, options: .regularExpression) != nil else {
            throw Failure("invalid_job", "Expected schema_version: 1 and a job_id with 1–96 ASCII letters, digits, dot, underscore or hyphen.", 3)
        }
        guard job.direction?.utf8.count ?? 0 <= 512,
              [job.input, job.output, job.reference?.audio, job.reference?.transcript].compactMap({ $0 }).allSatisfy({
                  !$0.isEmpty && $0 != "-" && !$0.contains("://") && !$0.utf8.contains(0)
              }) else {
            throw Failure("invalid_job", "Use local file paths, and limit direction to 512 UTF-8 bytes.", 3)
        }
        return job
    }

    func path(_ file: String, beside manifest: URL) -> URL {
        URL(fileURLWithPath: file, relativeTo: manifest.deletingLastPathComponent()).standardizedFileURL
    }
}

/// Internal provenance travels with the staged inode, so the public WAV and
/// its retry marker become visible atomically. No transcript or reference
/// samples are embedded in the final file; only hashes and track statistics.
private struct VideoReceipt: Codable {
    static let attribute = "studio.eikhols.voice-narrator.video-v1"
    let format: Int
    let fingerprint: String
    let contentSHA256: String
    let duration: Double
    let peakDB: Double
    let sampleRate: Int

    func stamp(_ wav: URL) throws {
        let encoded = try JSONEncoder().encode(self)
        let result = encoded.withUnsafeBytes { bytes in
            Darwin.setxattr(wav.path, Self.attribute, bytes.baseAddress, bytes.count, 0, XATTR_NOFOLLOW)
        }
        guard result == 0 else {
            throw Failure("invalid_output", "Could not stamp the WAV. Use a local volume with extended attributes.", 5)
        }
    }

    static func read(_ wav: URL) -> Self? {
        var bytes = Data(count: 2_048)
        let count = bytes.withUnsafeMutableBytes { raw in
            Darwin.getxattr(wav.path, attribute, raw.baseAddress, raw.count, 0, XATTR_NOFOLLOW)
        }
        guard count > 0 else { return nil }
        return try? JSONDecoder().decode(Self.self, from: bytes.prefix(count))
    }
}

private struct VideoIdentity: Encodable {
    let contract: Int
    let jobID: String
    let inputSHA256: String
    let voice: String
    let audioSettings: SoundSettings
    let speed: Float
    let direction: String
    let preview: Bool
    let dictionary: Bool
    let referenceSHA256: String?
    let transcriptSHA256: String?
    let voxControls: VoxControls?
}

private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func digestFile(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hasher = SHA256()
    while let chunk = try file.read(upToCount: 1 << 20), !chunk.isEmpty {
        try Task.checkCancellation()
        hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
}

private func videoJob(_ path: URL, dryRun: Bool, quiet: Bool) async throws -> [String: Any] {
    let job = try VideoJob.read(from: path)
    guard let voice = Voice(rawValue: job.voice) else {
        throw Failure("unknown_voice", "Unknown voice ID. Use the models command.")
    }
    guard voice.model.isMLX else {
        throw Failure("video_requires_mlx", "Video jobs use cached Vox/Qwen only. Use render for other models.")
    }
    let source = job.path(job.input, beside: path)
    let target = job.path(job.output, beside: path)
    let parent = target.deletingLastPathComponent()
    let preview = job.preview ?? false
    let dictionary = !(job.no_dictionary ?? false)
    let presetName = job.preset ?? "studio"
    let direction = job.direction ?? ""
    let speed = job.speed ?? 1
    guard speed.isFinite, (0.85...1.18).contains(speed), let preset = Preset(rawValue: presetName) else {
        throw Failure("invalid_job", "Use a known preset and speed from 0.85 through 1.18.", 3)
    }
    guard target.pathExtension.lowercased() == "wav",
          (try? parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {
        throw Failure("invalid_output", "Output must be a .wav in an existing folder.", 5)
    }
    if let controls = job.vox_controls {
        guard voice.model == .vox, VoxControls.stepRange.contains(controls.steps),
              VoxControls.guidanceRange.contains(controls.guidance),
              controls.prompt.unicodeScalars.count <= VoxControls.maxPromptLength else {
            throw Failure("invalid_job", "Vox controls require a Vox voice and valid prompt, steps and guidance.", 3)
        }
    }
    var effects = job.mastering_override ?? preset.style.settings
    if job.mastering_override != nil {
        guard (-4.0...4.0).contains(effects.warmth), (-4.0...4.0).contains(effects.clarity),
              (0.0...1.0).contains(effects.deEss), (0.0...1.0).contains(effects.compression),
              (1.0...8.0).contains(effects.outputHeadroom), (6.0...18.0).contains(effects.detail),
              effects.masterLUFS.map({ (-24.0 ... -14.0).contains($0) }) != false else {
            throw Failure("invalid_job", "Mastering override values must be within the studio controls' bounds.", 3)
        }
    }
    effects.rnnoiseStrength = job.rnnoise_strength ?? effects.rnnoiseStrength
    effects.deepFilterStrength = job.deep_filter_strength ?? effects.deepFilterStrength
    let strengths = [effects.rnnoiseStrength, effects.deepFilterStrength].compactMap { $0 }
    guard strengths.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
          strengths.filter({ $0 > 0 }).count <= 1 else {
        throw Failure("invalid_job", "Choose one denoiser and a strength from zero to one.", 3)
    }
    let text = try readUTF8(source, byteLimit: 256_000)
    guard Script.spoken(text).count <= 25_000 else { throw NarrationError.tooLong }
    let plan = try DirectedScript.parse(text, global: direction, language: voice.language)
    guard !plan.parts.isEmpty else { throw NarrationError.empty }

    var inputFiles = [source, path]
    var referenceData: Data?
    var referenceTranscript: String?
    var referenceSuffix = ""
    if voice.wantsReference {
        guard let reference = job.reference, reference.consent else {
            throw Failure("reference_required", "This voice requires reference audio, transcript and consent: true.")
        }
        let audio = job.path(reference.audio, beside: path)
        let transcript = job.path(reference.transcript, beside: path)
        try ensureRegularInput(audio)
        let limit = 16_777_216
        let handle = try FileHandle(forReadingFrom: audio)
        defer { try? handle.close() }
        var content = Data()
        while content.count <= limit,
              let bytes = try handle.read(upToCount: min(32768, limit + 1 - content.count)),
              !bytes.isEmpty {
            content.append(bytes)
        }
        guard !content.isEmpty, content.count <= limit,
              let decoded = try? AVAudioFile(forReading: audio),
              decoded.fileFormat.sampleRate > 0,
              voice.referenceRange.contains(Double(decoded.length) / decoded.fileFormat.sampleRate) else {
            throw Failure("invalid_reference", "Reference must be a readable audio file (3–12 seconds, up to 16 MiB).", 3)
        }
        let words = try readUTF8(transcript, byteLimit: 16_384)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw NarrationError.badReference }
        referenceData = content
        referenceTranscript = words
        referenceSuffix = audio.pathExtension
        inputFiles += [audio, transcript]
    } else if job.reference != nil {
        throw Failure("invalid_job", "The chosen voice does not accept a reference.", 3)
    }
    guard !inputFiles.contains(where: { sameFile($0, target) }) else {
        throw Failure("invalid_output", "Output must not replace the job manifest or an input.", 5)
    }
    let info = VideoIdentity(contract: 1, jobID: job.job_id, inputSHA256: digest(Data(text.utf8)),
                             voice: voice.id, audioSettings: effects, speed: speed, direction: direction,
                             preview: preview, dictionary: dictionary, referenceSHA256: referenceData.map(digest),
                             transcriptSHA256: referenceTranscript.map { digest(Data($0.utf8)) },
                             voxControls: job.vox_controls)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let fingerprint = digest(try encoder.encode(info))
    try Task.checkCancellation()

    func manifest(_ receipt: VideoReceipt?, reused: Bool) -> [String: Any] {
        var reply: [String: Any] = ["ok": true, "command": "video", "job_id": job.job_id,
            "output": target.path, "model": voice.model.id, "voice": voice.id, "preview": preview,
            "preset": presetName, "dry_run": dryRun, "reused": reused, "job_fingerprint": fingerprint]
        if let receipt {
            reply["sha256"] = receipt.contentSHA256
            reply["duration_seconds"] = receipt.duration
            reply["peak_dbfs"] = receipt.peakDB
            reply["sample_rate_hz"] = receipt.sampleRate
        } else {
            reply["sections"] = preview ? 1 : plan.parts.count
        }
        return reply
    }

    func existing() throws -> VideoReceipt? {
        var entry = stat()
        guard Darwin.lstat(target.path, &entry) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure("invalid_output", "Could not inspect the output.", 5)
        }
        // Short-circuit unfamiliar output before doing any full-file IO.
        guard entry.st_mode & S_IFMT == S_IFREG,
              let saved = VideoReceipt.read(target), saved.format == 1,
              saved.fingerprint == fingerprint, saved.duration.isFinite, saved.duration > 0,
              saved.peakDB.isFinite, saved.sampleRate > 0 else {
            throw Failure("output_exists", "This output belongs to another job or has no valid receipt; no overwrite.", 5)
        }
        guard try digestFile(target) == saved.contentSHA256 else {
            throw Failure("output_changed", "This output no longer matches its receipt; no overwrite.", 5)
        }
        return saved
    }

    if let receipt = try existing() { return manifest(receipt, reused: true) }
    guard Darwin.access(parent.path, W_OK) == 0 else {
        throw Failure("invalid_output", "Output folder is not writable.", 5)
    }
    if dryRun { return manifest(nil, reused: false) }

    let workspace = parent.appendingPathComponent(".voice-narrator-" + UUID().uuidString)
    do {
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    } catch {
        throw Failure("invalid_output", "Could not create private staging beside the target.", 5)
    }
    defer { try? FileManager.default.removeItem(at: workspace) }
    let reference: Reference?
    if let audio = referenceData, let transcript = referenceTranscript {
        var snapshot = workspace.appendingPathComponent("reference")
        if !referenceSuffix.isEmpty { snapshot.appendPathExtension(referenceSuffix) }
        try audio.write(to: snapshot, options: [.atomic])
        reference = Reference(url: snapshot, transcript: transcript)
    } else { reference = nil }
    let staged = workspace.appendingPathComponent("staged.wav")
    let track = try await Engine().render(
        text: text, voice: voice, speed: speed, reference: reference, instruction: direction,
        preview: preview, sound: effects,
        glossary: .init(abbreviations: dictionary, slang: dictionary, stress: dictionary), vox: job.vox_controls ?? .init(), to: staged
    ) { update in
        if !quiet { stderr(update) }
    }
    try Task.checkCancellation()
    guard track.duration.isFinite, track.duration > 0, track.peakDB.isFinite, track.sampleRate > 0 else {
        throw Failure("render_failed", "The audio engine did not produce a valid track.", 4)
    }
    let receipt = VideoReceipt(format: 1, fingerprint: fingerprint, contentSHA256: try digestFile(staged),
                               duration: track.duration, peakDB: track.peakDB, sampleRate: track.sampleRate)
    try receipt.stamp(staged)
    try Task.checkCancellation()
    do { try finalize(staged, target, replace: false) }
    catch let conflict as Failure where conflict.code == "output_exists" {
        if let winner = try existing() { return manifest(winner, reused: true) }
        throw conflict
    }
    return manifest(receipt, reused: false)
}

private func run(arguments: [String]) async throws -> [String: Any] {
    let command = arguments.first ?? "help"
    let args = arguments.dropFirst()
    if command == "help" || command == "--help" || command == "-h" {
        _ = try Options(args, values: [])
        return ["ok": true, "command": "help", "usage": usage]
    }
    if command == "models" {
        _ = try Options(args, values: [])
        return ["ok": true, "command": "models", "models": models(), "presets": Preset.allCases.map(\.rawValue)]
    }
    if command == "prepare" {
        let opts = try Options(args, values: ["--voice"], flags: ["--quiet"])
        let voice = try opts.voice()
        if !opts.flags.contains("--quiet") { stderr("Preparing \(voice.model.id) locally; missing model weights may be downloaded.") }
        try await Engine().prepare(voice.model, voice: voice)
        return ["ok": true, "command": "prepare", "model": voice.model.id, "voice": voice.id]
    }
    if command == "video" {
        let opts = try Options(args, values: ["--job"], flags: ["--dry-run", "--quiet"])
        return try await videoJob(inputURL(try opts.required("--job")),
                                  dryRun: opts.flags.contains("--dry-run"), quiet: opts.flags.contains("--quiet"))
    }
    if command == "render" {
        let opts = try Options(args,
            values: ["--voice", "--input", "--out", "--preset", "--speed", "--direction", "--reference", "--transcript-file"],
            flags: ["--preview", "--force", "--quiet", "--voice-consent", "--no-dictionary"])
        return try await render(opts, engine: Engine())
    }
    throw Failure("invalid_arguments", "Unknown command. Run voice-narrator help.")
}

private struct CommandResult: Sendable {
    let output: Data
    let exitCode: Int32
}

private func execute() async -> CommandResult {
    var record: [String: Any]
    let code: Int32
    do {
        try Task.checkCancellation()
        record = try await run(arguments: Array(CommandLine.arguments.dropFirst()))
        code = 0
    } catch {
        let failure: Failure
        switch error {
        case let typed as Failure: failure = typed
        case is CancellationError: failure = Failure("cancelled", "Cancelled.", 130)
        case is DirectionError: failure = Failure("invalid_script", error.localizedDescription, 3)
        case NarrationError.engineBusy: failure = Failure("engine_busy", error.localizedDescription, 4)
        case NarrationError.empty, NarrationError.tooLong, NarrationError.audioLimit:
            failure = Failure("invalid_script", error.localizedDescription, 3)
        case NarrationError.badReference, NarrationError.noReference:
            failure = Failure("invalid_reference", error.localizedDescription, 3)
        case NarrationError.invalidOutput: failure = Failure("invalid_output", error.localizedDescription, 5)
        case ModelError.notReady: failure = Failure("model_not_prepared", error.localizedDescription, 4)
        case ModelError.timedOut: failure = Failure("model_timeout", error.localizedDescription, 4)
        case is ModelError: failure = Failure("model_failed", error.localizedDescription, 4)
        default: failure = Failure("render_failed", error.localizedDescription, 4)
        }
        record = ["ok": false, "error": ["code": failure.code, "message": failure.message]]
        stderr(failure.message)
        code = failure.status
    }
    record["schema_version"] = schemaVersion
    do {
        var json = try JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes])
        json.append(0x0A)
        return CommandResult(output: json, exitCode: code)
    } catch {
        return CommandResult(output: Data(#"{"schema_version":1,"ok":false,"error":{"code":"internal_error","message":"Could not encode JSON response."}}"#.utf8) + Data([0x0A]), exitCode: 1)
    }
}

@main
private struct VoiceNarratorCommand {
    static func main() async {
        setupBundledRuntime()
        // Reserve stdout for the one protocol envelope. Model libraries may emit
        // progress text via Swift print or C stdio; route both to stderr.
        let fd = Darwin.dup(STDOUT_FILENO)
        guard fd >= 0 else { stderr("Could not reserve stdout."); exit(1) }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        guard Darwin.dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else {
            stderr("Could not isolate stdout.")
            exit(1)
        }
        let protocolOut = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        // SIGINT requests cancellation and permits staging cleanup. A second
        // shutdown mechanism (e.g. timeout followed by SIGKILL) remains useful
        // when a renderer is stuck outside cooperative Swift code.
        // Leave SIGTERM at its default so children may still be terminated.
        Darwin.signal(SIGINT, SIG_IGN)
        let interrupt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        let task = Task { await execute() }
        interrupt.setEventHandler(handler: { @Sendable in task.cancel() })
        interrupt.resume()
        let result = await task.value
        interrupt.cancel()
        do { try protocolOut.write(contentsOf: result.output) }
        catch {
            stderr("Could not write JSON response.")
            exit(1)
        }
        exit(result.exitCode)
    }
}
