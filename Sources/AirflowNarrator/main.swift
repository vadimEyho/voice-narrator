import SwiftUI
import AppKit
import AVFoundation
@preconcurrency import Speech
import UniformTypeIdentifiers
import NarrationCore

@main
struct NarratorApp: App {
    @StateObject private var model = NarratorState()
    @AppStorage("opticalStudio.glassTint") private var glassTint = StudioGlassColor.ice
    @AppStorage("opticalStudio.appearance") private var appearance = "graphite"

    private var colorScheme: ColorScheme? {
        switch appearance { case "graphite": .dark; case "silver": .light; default: nil }
    }

    private func showReadme(_ name: String) {
        if let file = Bundle.main.url(forResource: name, withExtension: "md") {
            NSWorkspace.shared.open(file)
        }
    }
    var body: some Scene {
        Window("Voice Narrator", id: "studio") {
            NarratorWindow(model: model).frame(minWidth: 920, minHeight: 590)
        }
        .defaultSize(width: 1080, height: 706)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            CommandGroup(replacing: .help) {
                Button(studioText("Инструкция (русский)", "User Guide (Russian)")) { showReadme("README.ru") }
                Button("User guide (English)") { showReadme("README.en") }
                Button(studioText("CLI для агентов", "Agent CLI Guide")) { showReadme(StudioLocalization.language == "ru" ? "CLI" : "AGENT_CLI") }
                Button(studioText("Как писать сценарий для озвучки", "Writing a Narration Script")) { showReadme("SCENARIO") }
            }
        }
        Window(studioText("Архив", "Archive"), id: "voice-archive") {
            VoiceArchiveWindow(store: .shared)
                .environment(\.studioGlassColor, glassTint)
                .preferredColorScheme(colorScheme)
        }
        .defaultSize(width: 720, height: 525)
        .windowToolbarStyle(.unifiedCompact)
        .defaultLaunchBehavior(.suppressed)
    }
}

struct SavedSound: Codable, Identifiable {
    let name: String
    let settings: SoundSettings
    var id: String { name }
}

@MainActor
final class NarratorState: ObservableObject {
    @Published var text = ""
    @Published var voice: Voice = .voxENMale
    @Published var language: Language = .english
    @Published var speechModel: SpeechModel = .vox
    @Published var showModels = false
    @Published var showDictionary = false
    @Published var glossary = GlossarySettings()
    @Published var hub: [SpeechModel:PublicModelInfo] = [:]
    @Published var modelNotes: [SpeechModel:String] = [:]
    @Published var modelPreparing: SpeechModel?
    @Published var examplePlaying: SpeechModel?
    @Published var exampleMastered = false
    @Published var hubBusy = false
    private var examplePlayer: AVAudioPlayer?
    private var exampleWatch: Task<Void,Never>?
    private var modelWork: Task<Void,Never>?
    let exampleTimings: [String:[String:Double]]
    @Published var sound = SoundPreset.natural.settings
    @Published var soundName = SoundPreset.natural.rawValue
    var soundTitle: String { SoundPreset(rawValue: soundName)?.title ?? soundName }
    @Published var showSound = false
    @Published var savedSounds: [SavedSound] = []
    @Published var speed = 1.0
    @Published var directions = studioText("разговорно", "conversational")
    @Published var voxControls = VoxControls()
    @Published var showDirections = false
    @Published private(set) var savedVoice: VoiceHistoryEntry?
    private var allowedSavedVoices: Set<UUID> = []
    @Published var referenceURL: URL?
    @Published var referenceText = ""
    @Published var consent = false
    @Published var busy = false
    @Published var recognizing = false
    @Published var playing = false
    static let startNote = studioText("Загрузите сценарий или вставьте текст.", "Open a script or paste text.")
    @Published var note = NarratorState.startNote
    @Published private(set) var draftWarning = false
    @Published private(set) var playLevel = 0.0
    @Published private(set) var playTime = 0.0
    @Published private(set) var playDuration = 0.0
    enum Audition: String, CaseIterable, Identifiable {
        case raw, processed
        var id: String { rawValue }
        var title: String { self == .raw ? studioText("Оригинал", "Original") : studioText("Обработка", "Processing") }
    }
    private struct PreviewPair {
        let raw: URL
        let processed: URL
        let envelopes: [Audition: WaveformEnvelope]
        let rate: Int
        let duration: Double
        let sourceText: String
        let processing: String
    }
    @Published private var previewPair: PreviewPair?
    @Published private(set) var audition = Audition.processed
    @Published private(set) var exportFlash = UUID()
    var hasPreview: Bool { previewPair != nil }
    var previewMatchesScript: Bool { previewPair?.sourceText == text }
    var waveform: WaveformEnvelope? { previewPair?.envelopes[audition] }
    var previewFormat: String? {
        previewPair.map { studioText("\($0.rate == 44100 ? "44,1" : String($0.rate / 1000)) кГц · \($0.processing)", "\($0.rate == 44100 ? "44.1" : String($0.rate / 1000)) kHz · \($0.processing)") }
    }
    private let session = StudioSession()
    private static let interruptedRenderKey = "voiceNarrator.renderInterrupted.v1"
    @Published var alertText = ""
    @Published var showAlert = false
    private let engine = Engine()
    private var player: AVAudioPlayer?
    private var rendering: Task<Void, Never>?
    private var playbackWatch: Task<Void, Never>?
    private var speechTask: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("AirflowNarrator-" + UUID().uuidString)
    init() {
        if let location = Bundle.main.url(forResource:"Model timings",withExtension:"json",subdirectory:"Examples"),
           let contents = try? Data(contentsOf:location),
           let data = try? JSONDecoder().decode([String:[String:Double]].self,from:contents) {
            exampleTimings = data
        } else { exampleTimings = [:] }
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        if let recovered = session.load() {
            text = recovered
            if !recovered.isEmpty { note = studioText("Черновик восстановлен с этого Mac.", "Draft restored from this Mac.") }
        }
        if UserDefaults.standard.bool(forKey: Self.interruptedRenderKey) {
            note = studioText("Прошлый синтез прервался. Превью и экспорт можно запустить заново.", "The previous render was interrupted. You can run preview or export again.")
            UserDefaults.standard.removeObject(forKey: Self.interruptedRenderKey)
        }
        if let data = UserDefaults.standard.data(forKey: "localSoundPresetsV1"),
           let known = try? JSONDecoder().decode([SavedSound].self, from: data) {
            savedSounds = known
        }
    }

    func saveDraft() {
        do { try session.save(text); draftWarning = false }
        catch { draftWarning = true }
    }

    func seekPreview(to seconds: Double) {
        guard !busy, let pair = previewPair else { return }
        let time = min(max(0, seconds), max(0, pair.duration - 0.02))
        player?.currentTime = time
        playTime = time
    }

    var voiceTitle: String { savedVoice?.name ?? voice.title }

    func chooseLanguage(_ new: Language) {
        guard new != voice.language else { return }
        if !speechModel.languages.contains(new) { speechModel = .vox }
        setVoice(speechModel.voices(new)[0])
        note = speechModel.label
    }

    private func setVoice(_ selected: Voice) {
        discardPreview()
        stopExample()
        savedVoice = nil
        speechModel = selected.model
        language = selected.language
        voice = selected
    }

    func chooseVoice(_ selected: Voice) {
        guard !busy, !recognizing, selected != voice || savedVoice != nil else { return }
        setVoice(selected)
        note = studioText("Голос: ", "Voice: ") + selected.title
    }

    func chooseModel(_ new: SpeechModel) {
        let lang = new.languages.contains(language) ? language : new.languages[0]
        setVoice(new.voices(lang)[0])
        showModels = false
        note = new.label
    }

    func checkQwen() async {
        for model: SpeechModel in [.qwen,.vox] where modelPreparing != model {
            modelNotes[model] = await QwenRuntime.status(model:model) ? studioText("Веса в локальном кеше", "Weights are cached locally") : studioText("Требуется подготовка", "Setup required")
        }
    }

    func refreshHub() {
        guard !hubBusy else { return }
        hubBusy = true
        Task {
            defer { hubBusy = false }
            for m in SpeechModel.allCases {
                do { hub[m] = try await PublicModelInfo.fetch(m) }
                catch { if modelNotes[m] == nil { modelNotes[m] = studioText("Hugging Face не ответил", "Hugging Face didn't respond") } }
            }
        }
    }

    func prepare(_ model: SpeechModel) {
        guard modelPreparing == nil, !busy else { return }
        stopExample()
        modelPreparing = model
        modelNotes[model] = studioText("Подготовка локальных файлов…", "Preparing local files…")
        let voice = model.voices(model.languages.contains(language) ? language : model.languages[0])[0]
        modelWork = Task {
            defer { self.modelPreparing = nil; self.modelWork = nil }
            do { try await engine.prepare(model,voice:voice); modelNotes[model] = studioText("Проверено: модель готова", "Model checked and ready") }
            catch is CancellationError { modelNotes[model] = studioText("Подготовка остановлена", "Setup stopped") }
            catch { modelNotes[model] = error.localizedDescription }
        }
    }

    func cancelPreparation() { modelWork?.cancel() }

    func stopExample() {
        exampleWatch?.cancel()
        examplePlayer?.stop()
        examplePlayer = nil
        examplePlaying = nil
    }
    func playExample(_ model: SpeechModel, mastered:Bool) {
        if examplePlaying == model && exampleMastered == mastered { stopExample(); return }
        let resumeAt = examplePlaying == model ? (examplePlayer?.currentTime ?? 0) : 0
        stopExample()
        stopPlayback()
        guard let url = Bundle.main.url(forResource:model.rawValue + (mastered ? "-studio" : ""),withExtension:"wav",subdirectory:"Examples") else {
            modelNotes[model] = studioText("Пример не найден в этой сборке", "Demo not found in this build"); return
        }
        do {
            examplePlayer = try AVAudioPlayer(contentsOf:url)
            examplePlayer?.currentTime = resumeAt
            if examplePlayer?.play() == true { examplePlaying = model; exampleMastered = mastered }
            exampleWatch = Task {
                while !Task.isCancelled, examplePlayer?.isPlaying == true { try? await Task.sleep(for:.milliseconds(140)) }
                if !Task.isCancelled { stopExample() }
            }
        } catch { modelNotes[model] = error.localizedDescription }
    }

    func selectSound(_ name: String, _ settings: SoundSettings) {
        stopPlayback()
        sound = settings
        soundName = name
    }
    func saveSound(named untrimmed: String) {
        let name = String(untrimmed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
        guard !name.isEmpty else { return }
        savedSounds.removeAll { $0.name == name }
        savedSounds.append(SavedSound(name: name, settings: sound))
        if let json = try? JSONEncoder().encode(savedSounds) {
            UserDefaults.standard.set(json, forKey: "localSoundPresetsV1")
        }
        soundName = name
    }

    var hasText: Bool { !Script.spoken(text).isEmpty }

    var referenceReadiness: VoiceReadiness {
        VoiceReadiness.evaluate(voice: voice, hasReference: referenceURL != nil,
                                transcript: referenceText, consent: consent)
    }

    var canRender: Bool {
        !busy && !recognizing && modelPreparing == nil && hasText && referenceReadiness == .ready
    }

    var referenceHint: String? {
        switch referenceReadiness {
        case .ready: nil
        case .missingAudio: studioText("Выберите или запишите голосовой референс.", "Choose or record a voice reference.")
        case .missingTranscript: studioText("Введите дословный текст записи.", "Enter the exact recording transcript.")
        case .needsConsent: studioText("Подтвердите использование записи своего голоса.", "Confirm permission to use this recording.")
        }
    }

    func hasApproved(_ entry: VoiceHistoryEntry) -> Bool { allowedSavedVoices.contains(entry.id) }

    func fail(_ message: String) {
        note = message
        alertText = message
        showAlert = true
    }
    func readText(_ url: URL) {
        let authorized = url.startAccessingSecurityScopedResource()
        defer { if authorized { url.stopAccessingSecurityScopedResource() } }
        do {
            text = try String(contentsOf: url, encoding: .utf8)
            note = studioText("Текст загружен: \(url.lastPathComponent).", "Loaded script: \(url.lastPathComponent).")
        } catch { fail(studioText("Не удалось открыть текстовый файл в UTF-8.", "Couldn't read the file as UTF-8.")) }
    }
    @discardableResult
    func useReference(_ url: URL, transcript: String = "", for targetVoice: Voice? = nil) -> Bool {
        let authorized = url.startAccessingSecurityScopedResource()
        defer { if authorized { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try AVAudioFile(forReading: url)
            guard (targetVoice ?? voice).referenceRange.contains(Double(file.length) / file.fileFormat.sampleRate) else { throw NarrationError.badReference }
            let target = scratch.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
            try FileManager.default.copyItem(at: url, to: target)
            if let old = referenceURL { try? FileManager.default.removeItem(at: old) }
            discardPreview()
            savedVoice = nil
            referenceURL = target
            referenceText = transcript
            consent = false
            note = studioText("Референс загружен: \(url.lastPathComponent). Проверьте текст записи.", "Loaded reference: \(url.lastPathComponent). Check the transcript.")
            return true
        } catch { fail(error.localizedDescription); return false }
    }
    func recordHistory(language: Language, voice: Voice, transcript: String) {
        guard let source = referenceURL else { return }
        let name = studioText("Референс · ", "Reference · ") + language.title
        Task { [weak self] in
            do {
                _ = try await VoiceHistoryStore.shared.addRecording(from: source, name: name,
                                                                   transcript: transcript, language: language.rawValue,
                                                                   voiceID: voice.rawValue)
            } catch {
                self?.note = studioText("Референс выбран, но не попал в историю: ", "The reference is selected but wasn't added to history: ") + error.localizedDescription
            }
        }
    }

    @discardableResult
    func useHistoryRecording(_ entry: VoiceHistoryEntry, userApproved: Bool) -> Bool {
        guard !busy, !recognizing, entry.archivedAt == nil, entry.kind == .voiceProfile,
              userApproved || hasApproved(entry) else { return false }
        let transcript = entry.transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !transcript.isEmpty else { fail(studioText("В сохранённом голосе нет текста записи.", "This saved voice has no transcript.")); return false }
        do {
            let url = try VoiceHistoryStore.shared.audioURL(for: entry)
            let language = entry.language.flatMap(Language.init(rawValue:)) ?? voice.language
            let fallback: Voice = language == .english ? .voxENClone : .voxRUClone
            let selected = entry.voiceID.flatMap(Voice.init(rawValue:)).flatMap { $0.wantsReference ? $0 : nil } ?? fallback
            guard useReference(url, transcript: transcript, for: selected) else { return false }
            setVoice(selected)
            consent = true
            savedVoice = entry
            allowedSavedVoices.insert(entry.id)
            note = studioText("Активный голос: ", "Active voice: ") + entry.name
            return true
        } catch { fail(error.localizedDescription); return false }
    }

    func clearReference() {
        discardPreview()
        if let active = savedVoice { allowedSavedVoices.remove(active.id) }
        savedVoice = nil
        if let referenceURL { try? FileManager.default.removeItem(at: referenceURL) }
        referenceURL = nil
        referenceText = ""
        consent = false
        note = studioText("Референс удалён из текущего сеанса.", "Reference removed from this session.")
    }
    func transcribe() {
        guard let ref = referenceURL, !recognizing else { return }
        guard let local = SFSpeechRecognizer(locale: Locale(identifier: language == .russian ? "ru-RU" : "en-US")),
              local.supportsOnDeviceRecognition else {
            fail(studioText("Локальная расшифровка для этого языка недоступна на этом Mac. Введите текст записи вручную.", "On-device transcription for this language is unavailable on this Mac. Enter the transcript manually."))
            return
        }
        recognizer = local
        recognizing = true
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                if status != .authorized {
                    self.recognizing = false
                    self.fail(studioText("Доступ к распознаванию не предоставлен. Введите текст записи вручную.", "Speech recognition access wasn't granted. Enter the transcript manually."))
                    return
                }
                let req = SFSpeechURLRecognitionRequest(url: ref)
                req.requiresOnDeviceRecognition = true
                req.shouldReportPartialResults = false
                self.note = studioText("Расшифровываю запись на Mac…", "Transcribing on this Mac…")
                self.speechTask = self.recognizer?.recognitionTask(with: req) { [weak self] result, error in
                    let finished = result?.isFinal == true
                    let phrase = result?.bestTranscription.formattedString
                    let failure = error?.localizedDescription
                    Task { @MainActor in
                        guard let self, self.recognizing else { return }
                        if finished, let phrase {
                            self.referenceText = phrase
                            self.recognizing = false
                            self.note = studioText("Проверьте расшифровку: она должна дословно совпадать с записью.", "Check the transcript. It must match the recording word for word.")
                        } else if let failure {
                            self.recognizing = false
                            self.fail(studioText("Не удалось расшифровать локально: \(failure)", "On-device transcription failed: \(failure)"))
                        }
                    }
                }
            }
        }
    }

    func stopPlayback() {
        playbackWatch?.cancel()
        playbackWatch = nil
        player?.stop()
        player = nil
        playing = false
        playLevel = 0
        playTime = 0
    }

    private func discardPreview() {
        stopPlayback()
        if let previous = previewPair {
            try? FileManager.default.removeItem(at: previous.raw)
            try? FileManager.default.removeItem(at: previous.processed)
        }
        previewPair = nil
        playDuration = 0
    }

    private func pausePlayback() {
        playbackWatch?.cancel()
        playbackWatch = nil
        player?.pause()
        playing = false
        playLevel = 0
    }

    private func monitorPlayback() {
        playbackWatch?.cancel()
        playbackWatch = Task { [weak self] in
            while !Task.isCancelled, let self, let active = self.player, active.isPlaying {
                active.updateMeters()
                self.playTime = active.currentTime
                self.playLevel = max(0, min(1, (Double(active.averagePower(forChannel: 0)) + 48) / 48))
                try? await Task.sleep(for: .milliseconds(85))
            }
            guard !Task.isCancelled, let self else { return }
            self.player?.currentTime = 0
            self.playing = false
            self.playLevel = 0
            self.playTime = 0
        }
    }

    private func useAudition(_ take: Audition, pair: PreviewPair, at seconds: Double, autoplay: Bool) throws {
        let next = try AVAudioPlayer(contentsOf: take == .raw ? pair.raw : pair.processed)
        next.isMeteringEnabled = true
        next.prepareToPlay()
        next.currentTime = min(max(0, seconds), max(0, next.duration - 0.02))
        playbackWatch?.cancel()
        player?.stop()
        player = next
        audition = take
        playTime = next.currentTime
        playDuration = next.duration
        playing = autoplay && next.play()
        playLevel = 0
        if playing { monitorPlayback() }
    }

    func chooseAudition(_ take: Audition) {
        guard !busy, take != audition, let pair = previewPair else { return }
        do { try useAudition(take, pair: pair, at: playTime, autoplay: playing) }
        catch { fail(error.localizedDescription) }
    }

    func cancel() {
        rendering?.cancel()
        note = studioText("Останавливаю синтез…", "Stopping synthesis…")
    }

    func preview() {
        if playing { pausePlayback(); return }
        guard !busy, !recognizing else { return }
        stopExample()
        if let pair = previewPair {
            do {
                if let player {
                    playing = player.play()
                    if playing { monitorPlayback() }
                } else {
                    try useAudition(audition, pair: pair, at: playTime, autoplay: true)
                }
            } catch { fail(error.localizedDescription) }
        }
    }

    func regeneratePreview() {
        run(text: text, destination: nil)
    }

    func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "Voiceover.wav"
        panel.canCreateDirectories = true
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.run(text: self?.text ?? "", destination: url)
        }
    }
    private func run(text: String, destination: URL?) {
        guard canRender else { return }
        stopPlayback()
        saveDraft()
        busy = true
        UserDefaults.standard.set(true, forKey: Self.interruptedRenderKey)
        let use = voice
        let tempo = Float(speed)
        let delivery = directions
        let vox = voxControls
        let effects = sound
        let presetTitle = soundTitle
        var dry = SoundPreset.dry.settings
        dry.detail = effects.detail
        let synthSound = destination == nil ? dry : effects
        let rules = glossary
        let ref = referenceURL.map { Reference(url: $0, transcript: referenceText) }
        let output = scratch.appendingPathComponent(UUID().uuidString + ".wav")
        let studio = scratch.appendingPathComponent(UUID().uuidString + ".wav")
        rendering = Task {
            var retainPair = false
            defer {
                if !retainPair {
                    try? FileManager.default.removeItem(at: output)
                    try? FileManager.default.removeItem(at: studio)
                }
            }
            defer {
                UserDefaults.standard.removeObject(forKey: Self.interruptedRenderKey)
                busy = false
                rendering = nil
            }
            do {
                let track = try await engine.render(text: text, voice: use, speed: tempo, reference: ref, instruction: delivery, preview: destination == nil, sound: synthSound, glossary: rules, vox: vox, to: output) { [weak self] message in
                    await MainActor.run { if self?.rendering?.isCancelled == false { self?.note = message } }
                }
                try Task.checkCancellation()
                let rate = track.sampleRate == 44100 ? "44,1" : String(track.sampleRate / 1000)
                let label = studioText("\(Int(track.duration / 60)):\(String(format: "%02d", Int(track.duration) % 60)) · \(rate) кГц", "\(Int(track.duration / 60)):\(String(format: "%02d", Int(track.duration) % 60)) · \(rate) kHz")
                if let destination {
                    let access = destination.startAccessingSecurityScopedResource()
                    defer { if access { destination.stopAccessingSecurityScopedResource() } }
                    try Data(contentsOf: output, options: .mappedIfSafe).write(to: destination, options: .atomic)
                    exportFlash = UUID()
                    note = studioText("Сохранено: \(destination.lastPathComponent) · \(label)", "Saved: \(destination.lastPathComponent) · \(label)")
                    do {
                        _ = try VoiceHistoryStore.shared.addExport(at: destination, name: destination.lastPathComponent,
                                                                  duration: track.duration, language: use.language.rawValue,
                                                                  voiceID: use.rawValue)
                    } catch { note += studioText(" · Не добавлено в историю.", " · Not added to history.") }
                } else {
                    note = studioText("Подготавливаю два варианта одного дубля…", "Preparing two versions of the same take…")
                    var previewEffects = effects
                    // A/B must keep the same timeline; trimming is applied only on full export.
                    previewEffects.trim = false
                    let recipe = previewEffects
                    let task = Task.detached(priority: .userInitiated) {
                        try await Engine.masterPreview(from: output, to: studio, settings: recipe)
                    }
                    let mastered = try await withTaskCancellationHandler {
                        try await task.value
                    } onCancel: { task.cancel() }
                    try Task.checkCancellation()
                    guard mastered.sampleRate == track.sampleRate,
                          abs(mastered.duration - track.duration) < 0.0001 else { throw NarrationError.invalidOutput }
                    async let rawShape = WaveformEnvelope.read(from: output)
                    async let studioShape = WaveformEnvelope.read(from: studio)
                    let shapes = try await [Audition.raw: rawShape, .processed: studioShape]
                    try Task.checkCancellation()
                    let pair = PreviewPair(raw: output, processed: studio, envelopes: shapes, rate: track.sampleRate,
                                           duration: track.duration, sourceText: text, processing: presetTitle)
                    let old = previewPair
                    try useAudition(.processed, pair: pair, at: 0, autoplay: false)
                    previewPair = pair
                    retainPair = true
                    if let old {
                        try? FileManager.default.removeItem(at: old.raw)
                        try? FileManager.default.removeItem(at: old.processed)
                    }
                    note = studioText("Превью первого фрагмента готово.", "First-passage preview is ready.")
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: output)
                note = studioText("Остановлено. Файл не изменён.", "Stopped. The file was not changed.")
            } catch {
                try? FileManager.default.removeItem(at: output)
                fail(error.localizedDescription)
            }
        }
    }
}


enum StudioAppearance {
    static let accent = StudioPalette.accent
}

struct NarratorWindow: View {
    @ObservedObject var model: NarratorState
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var history = VoiceHistoryStore.shared
    @State private var pendingVoice: VoiceHistoryEntry?
    @State private var importFile = false
    @State private var referencePicker = false
    @State private var showRecording = false
    @State private var showVideoWorkspace = false
    @State private var scriptSelection: TextSelection?

    private func insert(_ marker: String) {
        if let scriptSelection, case .selection(let range) = scriptSelection.indices,
           range.lowerBound >= model.text.startIndex, range.lowerBound <= model.text.endIndex {
            let at = range.lowerBound == model.text.endIndex ? range.lowerBound
                : model.text.lineRange(for: range.lowerBound..<range.lowerBound).lowerBound
            let prefix = at == model.text.endIndex && !model.text.isEmpty && !model.text.hasSuffix("\n") ? "\n\n" : ""
            model.text.insert(contentsOf: prefix + marker + "\n", at: at)
            self.scriptSelection = nil
        } else {
            model.text += (model.text.isEmpty ? "" : "\n\n") + marker + "\n"
        }
    }
    @State private var page: Page = .script
    @State private var didExport = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var theme
    @AppStorage("opticalStudio.appearance") private var appearance = "graphite"
    @AppStorage("opticalStudio.glassTint") private var glassTint = StudioGlassColor.ice
    @FocusState private var editing: Bool
    @State private var wordCount = 0

    private var locked: Bool { model.busy || model.recognizing }
    private var chosenScheme: ColorScheme? {
        switch appearance { case "graphite": .dark; case "silver": .light; default: nil }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                sidebar
                workspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.padding(.horizontal, StudioGrid.margin).padding(.top, 8)
            if page == .script {
                transport.padding(.horizontal, StudioGrid.margin).padding(.vertical, 12)
            } else {
                Spacer(minLength: 14)
            }
        }
        .background { StudioAtmosphere(level: model.playLevel, busy: model.busy).ignoresSafeArea(.container) }
        .overlay { StudioWindowEdge().ignoresSafeArea(.container) }
        .tint(glassTint.accent(for: theme))
        .preferredColorScheme(chosenScheme)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: openScript) { Label(studioText("Открыть текст…", "Open Script…"), systemImage: "folder") }
                    .keyboardShortcut("o")
                    .help(studioText("Открыть сценарий из TXT или Markdown (⌘O)", "Open a TXT or Markdown script (⌘O)"))
                    .disabled(locked)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showVideoWorkspace = true } label: {
                    Label(studioText("Озвучка для видео", "Video Narration"), systemImage: "film")
                }.help(studioText("Подготовить локальную задачу для Alia", "Prepare a local job for Alia")).disabled(locked)
                Button(action: openRecording) {
                    Label(studioText("Записать референс…", "Record Reference…"), systemImage: "mic")
                }.help(studioText("Записать голос для Vox", "Record a voice reference for Vox")).disabled(locked)
                Menu {
                    Picker(studioText("Тема", "Theme"), selection: $appearance) {
                        Text(studioText("Графит", "Graphite")).tag("graphite")
                        Text(studioText("Серебро", "Silver")).tag("silver")
                        Text(studioText("Как в системе", "System")).tag("system")
                    }
                    Divider()
                    Picker(studioText("Оттенок стекла", "Glass Tint"), selection: $glassTint) {
                        ForEach(StudioGlassColor.allCases) { color in
                            Text(color.title).tag(color)
                        }
                    }
                } label: { Label(studioText("Оформление", "Appearance"), systemImage: "circle.lefthalf.filled") }
                .help(studioText("Оформление студии", "Studio appearance"))
            }
        }
        .toolbarRole(.editor)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task(id: model.exportFlash) {
            guard model.note.hasPrefix(studioText("Сохранено:", "Saved:")), !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.18)) { didExport = true }
            try? await Task.sleep(for: .milliseconds(300))
            withAnimation(.easeInOut(duration: 0.42)) { didExport = false }
        }
        .onChange(of: model.text, initial: true) { _, value in
            wordCount = Script.spoken(value).split(whereSeparator: \.isWhitespace).count
        }
        .task(id: model.text) {
            do {
                try await Task.sleep(for: .milliseconds(350))
                model.saveDraft()
            } catch {}
        }
        .fileImporter(isPresented: $importFile,
                      allowedContentTypes: referencePicker ? [.audio] :
                        [.plainText, UTType(filenameExtension: "md") ?? .plainText]) { result in
            switch result {
            case .success(let url):
                if referencePicker {
                    let target = model.voice.wantsReference ? model.voice : (model.language == .english ? .voxENClone : .voxRUClone)
                    if model.useReference(url, for: target) {
                        model.chooseModel(target.model)
                        model.voice = target
                    }
                } else {
                    scriptSelection = nil
                    model.readText(url)
                    selectPage(.script)
                }
            case .failure(let error):
                model.fail(error.localizedDescription)
            }
        }
        .sheet(isPresented: $model.showModels, onDismiss: { model.stopExample() }) {
            ModelWindow(model:model)
        }
        .sheet(isPresented: $showRecording) {
            ReferenceRecordingView(initialLanguage: model.language, scratch: model.scratch) { url, language, transcript in
                let clone: Voice = language == .english ? .voxENClone : .voxRUClone
                guard model.useReference(url, transcript: transcript, for: clone) else { return false }
                model.language = language
                model.chooseModel(.vox)
                model.voice = clone
                model.consent = true
                model.note = studioText("Референс выбран для VoxCPM2. Можно сгенерировать озвучку.", "Reference selected for VoxCPM2. Ready to generate.")
                model.recordHistory(language: language, voice: clone, transcript: transcript)
                return true
            }
        }
        .sheet(isPresented: $showVideoWorkspace) { VideoWorkspace(model: model) }
        .sheet(isPresented: $model.showDictionary) { DictionaryWindow(model:model) }
        .sheet(isPresented: $model.showSound) {
            SoundWindow(model: model)
        }
        .sheet(isPresented: $model.showDirections) {
            VStack(alignment: .leading, spacing: 14) {
                StudioSheetHeader(title: studioText("Пометки в сценарии", "Script Directions"), subtitle: studioText("Паузы, подача и таймкоды", "Pauses, delivery, and timecodes"), icon: "text.badge.plus")
                Text(studioText("Задайте общую подачу в поле сверху. Команды через запятую: разговорно, спокойно, энергично, медленнее, быстрее, тише, акцент, вопросительно, короткие паузы, длинные паузы.", "Set overall delivery in the field above. Separate cues with commas: conversational, calm, energetic, slower, faster, softer, emphasis, question, short pauses, long pauses."))
                Text(studioText("Отдельной строкой в сценарии:", "Place each cue on its own line:"))
                Text(studioText("[delivery: calm]    подача дальше по тексту\n[pause: 700]        пауза перед следующей фразой, мс\n[at: 02:45]         точное начало следующего блока\n[end: 15:00]        итоговая длина WAV", "[delivery: calm]    delivery for the following text\n[pause: 700]        pause before the next phrase, in ms\n[at: 02:45]         exact start of the next passage\n[end: 15:00]        final WAV duration")).monospaced()
                Text(studioText("Для Vox: [vox: Calm, reflective, with a quiet ending] задаёт подачу следующих фрагментов; [vox: default] возвращает общий стиль. Служебные строки не читаются вслух.", "For Vox, [vox: Calm, reflective, with a quiet ending] directs the next passages. [vox: default] restores the overall style. Direction lines are not spoken."))
                    .foregroundStyle(.secondary)
                Button(studioText("Открыть руководство со сценарием", "Open the Script Guide"), systemImage: "book") {
                    if let file = Bundle.main.url(forResource: "SCENARIO", withExtension: "md") { NSWorkspace.shared.open(file) }
                }
                HStack {
                    Spacer()
                    Button(studioText("Готово", "Done")) { model.showDirections = false }
                        .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }.padding(StudioGrid.sheet).frame(width: 560).studioSheet()
        }
        .alert(studioText("Использовать сохранённый голос?", "Use Saved Voice?"), isPresented: Binding(
            get: { pendingVoice != nil },
            set: { if !$0 { pendingVoice = nil } }),
            presenting: pendingVoice) { entry in
                Button(studioText("Использовать мой голос", "Use My Voice")) {
                    pendingVoice = nil
                    if model.useHistoryRecording(entry, userApproved: true) { selectPage(.script) }
                }
                Button(studioText("Отмена", "Cancel"), role: .cancel) { pendingVoice = nil }
            } message: { entry in
                Text(studioText("«\(entry.name)» станет активным голосом. Подтверди, что это твой голос и его можно использовать для озвучки. Запись останется на этом Mac.", "“\(entry.name)” will become the active voice. Confirm that it's your voice and you consent to using it for narration. The recording stays on this Mac."))
            }
        .alert("Voice Narrator", isPresented: $model.showAlert) { Button(studioText("ОК", "OK"), role: .cancel) {} } message: { Text(model.alertText) }
        .environment(\.studioGlassColor, glassTint)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.saveDraft()
            try? FileManager.default.removeItem(at: model.scratch)
        }
    }
    private func openScript() { referencePicker = false; importFile = true }

    private func openRecording() {
        model.stopPlayback()
        model.stopExample()
        showRecording = true
    }

    private enum Page: CaseIterable, Identifiable {
        case script, voice, models, processing
        var id: Self { self }

        var label: String {
            switch self {
            case .script: studioText("Главная", "Home")
            case .voice: studioText("Референс голоса", "Voice Reference")
            case .models: studioText("Библиотека моделей", "Model Library")
            case .processing: studioText("Обработка", "Processing")
            }
        }

        var icon: String {
            switch self {
            case .script: "doc.text"
            case .voice: "waveform.badge.mic"
            case .models: "square.stack.3d.up"
            case .processing: "slider.horizontal.3"
            }
        }
    }

    private func selectPage(_ selection: Page) {
        if selection != .models { model.stopExample() }
        page = selection
        if selection == .script { editing = true }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Page.allCases) { item in
                Button { selectPage(item) } label: { Label(item.label, systemImage: item.icon) }
                    .buttonStyle(StudioRailStyle(selected: page == item))
                    .accessibilityAddTraits(page == item ? .isSelected : [])
            }
            Spacer()
            Button { openWindow(id: "voice-archive") } label: {
                Label(studioText("Архив", "Archive"), systemImage: "archivebox")
            }.buttonStyle(StudioRailStyle()).help(studioText("Архив голосов, записей и WAV", "Archive of voices, recordings, and WAV files"))
        }
        .padding(.horizontal, 10).padding(.vertical, 13)
        .frame(width: 177)
        .frame(maxHeight: .infinity)
        .modifier(StudioOpticalPanel(corner: 19, topOpacity: 0.11, bottomOpacity: 0.025))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(studioText("Навигация", "Navigation"))
    }

    @ViewBuilder
    private var workspace: some View {
        switch page {
        case .script:
            editorial
        case .voice:
            voiceWorkspace
        case .models:
            ModelWindow(model: model, embedded: true)
        case .processing:
            SoundWindow(model: model, embedded: true)
        }
    }

    private func selectSavedVoice(_ entry: VoiceHistoryEntry) {
        if model.hasApproved(entry) {
            if model.useHistoryRecording(entry, userApproved: false) { selectPage(.script) }
        } else {
            pendingVoice = entry
        }
    }

    private var voiceChoiceMenu: some View {
        Menu {
            let profiles = history.entries.filter { $0.kind == .voiceProfile && $0.archivedAt == nil }
            if !profiles.isEmpty {
                Section(studioText("Сохранённые голоса", "Saved Voices")) {
                    ForEach(profiles) { entry in
                        Button {
                            selectSavedVoice(entry)
                        } label: {
                            Label(entry.name, systemImage: model.savedVoice?.id == entry.id
                                  ? "checkmark.circle.fill" : "person.crop.circle")
                        }
                    }
                }
                Divider()
            }
            Section(model.speechModel.title) {
                ForEach(model.speechModel.voices(model.language).filter { !$0.wantsReference }) { voice in
                    Button { model.chooseVoice(voice) } label: {
                        Label(voice.title, systemImage: model.savedVoice == nil && model.voice == voice ? "checkmark" : "waveform")
                    }
                }
            }
            Button(studioText("Управление голосами…", "Manage Voices…"), systemImage: "slider.horizontal.3") { selectPage(.voice) }
        } label: {
            Label(model.voiceTitle, systemImage: model.savedVoice == nil ? "waveform" : "person.crop.circle.fill")
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .help(studioText("Выбрать встроенный или сохранённый голос", "Choose a built-in or saved voice"))
        .accessibilityLabel(studioText("Активный голос: ", "Active voice: ") + model.voiceTitle)
    }

    private var voiceWorkspace: some View {
        VStack(alignment: .leading, spacing: StudioGrid.group) {
            StudioSheetHeader(title: studioText("Референс голоса", "Voice Reference"), subtitle: studioText("Новая запись или сохранённый голос для клонирования", "Record a new reference or use a saved voice"),
                              icon: "waveform.badge.mic")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label(model.speechModel.title, systemImage: "waveform").font(.headline)
                    Spacer(minLength: 4)
                    Picker(studioText("Язык", "Language"), selection: $model.language) {
                        ForEach(Language.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 143)
                    .onChange(of: model.language) { _, value in model.chooseLanguage(value) }
                    Picker(studioText("Голос", "Voice"), selection: Binding(get: { model.voice }, set: model.chooseVoice)) {
                        ForEach(model.speechModel.voices(model.language)) { Text($0.title).tag($0) }
                    }.frame(maxWidth: 250)
                }
                HStack(spacing: 8) {
                    Button(action: openRecording) { Label(studioText("Записать референс…", "Record Reference…"), systemImage: "mic") }
                        .buttonStyle(.glassProminent)
                    Button { referencePicker = true; importFile = true } label: {
                        Label(studioText("Импорт аудио…", "Import Audio…"), systemImage: "arrow.down.doc")
                    }
                    Spacer()
                    if model.referenceURL != nil {
                        Button(studioText("Расшифровать", "Transcribe")) { model.transcribe() }
                        Button(studioText("Отвязать", "Detach"), role: .destructive) { model.clearReference() }
                            .help(studioText("Убрать из текущего дубля, сохранённый файл в истории не удаляется", "Remove from this take without deleting the saved file"))
                    }
                }
                if model.referenceURL != nil && model.voice.wantsReference {
                    TextField(studioText("Дословный текст записи", "Exact recording transcript"), text: $model.referenceText, axis: .vertical)
                        .lineLimit(1...3)
                    if let saved = model.savedVoice, model.consent {
                        Label(studioText("Активен: ", "Active: ") + saved.name, systemImage: "checkmark.circle.fill")
                            .font(.callout)
                    } else {
                        Toggle(studioText("Это мой голос, разрешаю использовать его для озвучки", "This is my voice, and I consent to using it for narration"), isOn: $model.consent).font(.callout)
                    }
                } else {
                    Text(studioText("Для Vox подходит 3–12 секунд чистой речи. Для английского с твоим акцентом запиши фразу на английском.", "Vox works with 3–12 seconds of clean speech. For English narration with your accent, record a line in English."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(StudioGrid.group)
            .modifier(StudioOpticalPanel(corner: 17, topOpacity: 0.14, bottomOpacity: 0.05))
            .disabled(locked)

            VoiceLibraryWindow(store: history, embedded: true, activeVoiceID: model.savedVoice?.id,
                               onUseReference: selectSavedVoice)
                .disabled(locked)
        }
        .padding(StudioGrid.pane)
        .modifier(StudioOpticalPanel(corner: 20, topOpacity: 0.13, bottomOpacity: 0.04))
    }

    private var editorial: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    Label(studioText("Студия озвучки · на этом Mac", "Voice-over studio · on this Mac"), systemImage: "lock")
                        .font(.caption2).foregroundStyle(.secondary)
                    Text(studioText("Сценарий", "Script")).font(.system(size: 34, weight: .semibold)).tracking(-1.1)
                }
                Spacer()
                Menu {
                    Button(studioText("Пауза 0,7 с", "0.7 s Pause"), systemImage: "pause") { insert("[pause: 700]") }
                    Button(studioText("Спокойная подача", "Calm Delivery"), systemImage: "waveform.path") { insert("[delivery: calm]") }
                    Button(studioText("Акцент", "Emphasis"), systemImage: "exclamationmark") { insert("[delivery: emphasis]") }
                    if model.speechModel == .vox {
                        Button(studioText("Интонация Vox", "Vox Voice Direction"), systemImage: "waveform") { insert("[vox: Warm, conversational, with dry humor]") }
                        Button(studioText("Вернуть общий стиль Vox", "Restore Overall Vox Style"), systemImage: "arrow.uturn.backward") { insert("[vox: default]") }
                    }
                    Button(studioText("Начало по таймкоду", "Start at Timecode"), systemImage: "clock") { insert("[at: 00:00]") }
                    Button(studioText("Вернуть общую подачу", "Restore Overall Delivery"), systemImage: "arrow.uturn.backward") { insert("[delivery: default]") }
                    Divider()
                    Button(studioText("Справка по пометкам", "Direction Help"), systemImage: "questionmark.circle") { model.showDirections = true }
                } label: { Label(studioText("Пометка", "Direction"), systemImage: "text.badge.plus") }
                .fixedSize()
            }
            .padding(.horizontal, StudioGrid.pane).padding(.top, StudioGrid.pane).padding(.bottom, 18)

            HStack(spacing: 10) {
                voiceChoiceMenu.disabled(locked)
                if let hint = model.referenceHint {
                    Button { selectPage(.voice) } label: {
                        Label(hint, systemImage: "info.circle").font(.caption)
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                } else {
                    Text(model.speechModel.title).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { selectPage(.processing) } label: {
                    Label(model.soundTitle, systemImage: "slider.horizontal.3")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.horizontal, StudioGrid.pane).padding(.bottom, 14)

            ZStack(alignment: .topLeading) {
                if model.text.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(studioText("Начните писать…", "Start writing…")).font(.title3.weight(.medium))
                        Text(studioText("Вставьте текст или откройте TXT или Markdown.", "Paste text or open a TXT or Markdown file.")).font(.callout)
                    }
                    .foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 5)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextEditor(text: $model.text, selection: $scriptSelection)
                    .font(.system(size: 17))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .focused($editing)
                    .accessibilityLabel(studioText("Текст озвучки", "Narration script"))
            }
            .padding(.horizontal, StudioGrid.pane - 3)
            .frame(maxHeight: .infinity)

            HStack {
                Label("\(wordCount.formatted())", systemImage: "text.word.spacing")
                    .help(studioText("Количество произносимых слов", "Spoken word count")).accessibilityLabel(studioText("Слов в сценарии: \(wordCount)", "Words in script: \(wordCount)"))
                Spacer()
                Text(studioText("WAV · для монтажа", "WAV · for editing"))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .padding(.horizontal, StudioGrid.pane).padding(.vertical, 12)
        }
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(theme == .dark ? StudioPalette.steel.opacity(0.26) : StudioPalette.silver.opacity(0.45))
        }
        .modifier(StudioOpticalPanel(corner: 20, topOpacity: 0.145, bottomOpacity: 0.035))
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    private var transport: some View {
        VStack(spacing: 7) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Label(model.busy ? studioText("Синтез речи", "Synthesizing") : model.recognizing ? studioText("Расшифровка", "Transcribing") : "VOICE NARRATOR",
                          systemImage: "waveform")
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Text(model.draftWarning ? studioText("Черновик не сохранился", "Draft not saved")
                         : model.busy || model.recognizing ? model.note
                         : model.previewFormat ?? studioText("Локальное превью", "Local preview"))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(minWidth: 140, idealWidth: 169, maxWidth: 214, alignment: .leading)
                StudioWaveformView(envelope: model.waveform, position: model.playTime, duration: model.playDuration) {
                    model.seekPreview(to: $0)
                }
                .frame(minWidth: 110, maxWidth: .infinity).frame(height: 45).disabled(locked)
                if #available(macOS 26, *) {
                    GlassEffectContainer(spacing: 10) { transportActions(glass: true) }
                } else {
                    transportActions(glass: false)
                }
                generateButton
                exportButton
            }
            if model.hasPreview && !locked {
                HStack(spacing: 9) {
                    Text(model.previewMatchesScript ? studioText("Один дубль · две версии", "One take · two versions") : studioText("Из предыдущей версии сценария", "From an earlier script revision"))
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Picker(studioText("Версия дубля", "Take Version"), selection: Binding(get: { model.audition }, set: model.chooseAudition)) {
                        ForEach(NarratorState.Audition.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                     .help(studioText("Оригинал и обработка одного дубля", "Compare original and processed audio from the same take"))

                }.transition(.opacity)
            }
        }
        .padding(.horizontal, 19).padding(.vertical, 10)
        .modifier(OpticalTransportSurface())
        .overlay {
            RoundedRectangle(cornerRadius: 24).strokeBorder(glassTint.glaze.opacity(didExport ? 0.92 : 0.24), lineWidth: 0.9)
                .allowsHitTesting(false)
        }
    }

    private func transportActions(glass: Bool) -> some View {
        let icon = model.playing ? "pause.fill" : "play.fill"
        let label = model.playing ? studioText("Пауза", "Pause") : studioText("Воспроизвести", "Play")
        return studioAction(prominent: false, glass: glass) {
            model.preview()
        } label: {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .frame(width: 29, height: 29)
                .accessibilityLabel(label)
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(label)
        .controlSize(.large)
        .keyboardShortcut("p", modifiers: [.command, .shift])
        .help(label + " · ⇧⌘P")
        .disabled(model.busy || model.recognizing || !model.hasPreview)
    }

    private var generateButton: some View {
        studioAction(prominent: !model.busy, glass: true) {
            if model.busy { model.cancel() } else { model.regeneratePreview() }
        } label: {
            Label(model.busy ? studioText("Отменить", "Cancel") : studioText("Сгенерировать", "Generate"), systemImage: model.busy ? "xmark" : "sparkles")
        }
        .keyboardShortcut("g", modifiers: [.command, .shift])
        .controlSize(.large)
        .disabled(!model.busy && !model.canRender)
    }

    private var exportButton: some View {
        studioAction(prominent: false, glass: true) { model.export() } label: {
            Label(studioText("Экспорт WAV…", "Export WAV…"), systemImage: "square.and.arrow.up")
        }
        .keyboardShortcut("e", modifiers: [.command, .shift])
        .controlSize(.large)
        .disabled(!model.canRender)
    }

    @ViewBuilder
    private func studioAction<L: View>(prominent: Bool, glass: Bool, action: @escaping () -> Void,
                                        @ViewBuilder label: () -> L) -> some View {
        if #available(macOS 26, *), glass {
            if prominent {
                Button(action: action, label: label).buttonStyle(.glassProminent).tint(glassTint.accent(for: theme))
            } else {
                Button(action: action, label: label).buttonStyle(.glass)
            }
        } else if prominent {
            Button(action: action, label: label).buttonStyle(.borderedProminent).tint(glassTint.accent(for: theme))
        } else {
            Button(action: action, label: label).buttonStyle(.bordered)
        }
    }

}


struct SoundWindow: View {
    @ObservedObject var model: NarratorState
    var embedded = false
    @State private var name = ""
    @State private var installingDeepFilter = false
    @State private var deepFilterReady = DeepFilterEnhancement.available
    @State private var deepFilterNote = ""
    var body: some View {
        VStack(alignment: .leading, spacing: StudioGrid.group) {
            StudioSheetHeader(title: studioText("Обработка", "Processing"), subtitle: studioText("Пресеты, мастеринг и указания движку", "Presets, mastering, and engine controls"),
                              icon: "slider.horizontal.3")
            ScrollView {
                VStack(alignment: .leading, spacing: StudioGrid.group) {
                    if model.speechModel == .vox { voxPanel }
                    processingPanel
                    cleanPanel
                }.padding(.trailing, 5)
            }
            HStack(spacing: 10) {
                TextField(studioText("Название своего пресета", "Custom preset name"), text: $name)
                    .frame(maxWidth: 250)
                Button(studioText("Сохранить пресет", "Save Preset")) { model.saveSound(named: name); name = "" }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer(minLength: 0)
                if !embedded {
                    Button(studioText("Готово", "Done")) { model.showSound = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }
        }
        .onChange(of: model.sound) { _, value in
            if !SoundPreset.allCases.contains(where: { $0.rawValue == model.soundName && $0.settings == value })
               && !model.savedSounds.contains(where: { $0.name == model.soundName && $0.settings == value }) {
                model.soundName = studioText("Пользовательский", "Custom")
            }
        }
        .padding(StudioGrid.sheet)
        .frame(width: embedded ? nil : 660, height: embedded ? nil : 560)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
        .studioSheet()
        .disabled(model.busy || model.recognizing)
    }

    private var voxPanel: some View {
        pane(studioText("Подача VoxCPM2", "VoxCPM2 Delivery"), icon: "waveform") {
            HStack(spacing: 9) {
                TextField(studioText("Напр.: Warm documentary voice, curious with dry humor", "e.g. Warm documentary voice, curious with dry humor"), text: $model.voxControls.prompt)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(studioText("Указание VoxCPM2", "VoxCPM2 direction"))
                Menu(studioText("Примеры", "Examples")) {
                    Button(studioText("Живой девлог", "Lively Devlog")) { model.voxControls.prompt = "Conversational documentary voice, curious and brisk, with subtle dry humor." }
                    Button(studioText("«Друг рассказывает»", "Like Telling a Friend")) { model.voxControls.prompt = "Natural, friendly and unforced, as if speaking to one friend." }
                    Button(studioText("Спокойная документалистика", "Calm Documentary")) { model.voxControls.prompt = "Measured documentary delivery, controlled emotion, with clear consonants." }
                    Button(studioText("Мягкое вступление", "Soft Opening")) { model.voxControls.prompt = "Quiet and warm opening, with gentle pauses and clean diction." }
                    Divider()
                    Button(studioText("Сбросить Vox", "Reset Vox")) { model.voxControls = VoxControls() }
                }.fixedSize()
            }
            HStack(spacing: 12) {
                Stepper(studioText("Шаги синтеза: \(model.voxControls.steps)", "Synthesis steps: \(model.voxControls.steps)"), value: $model.voxControls.steps, in: VoxControls.stepRange)
                    .fixedSize()
                knob(studioText("Сила следования", "Guidance"), value: $model.voxControls.guidance,
                     in: VoxControls.guidanceRange, step: 0.1, labelWidth: 116)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(studioText("Промпт описывает подачу. Для твоего акцента лучше использовать собственную запись на английском.", "The prompt describes delivery. To keep your accent, use your own English reference recording."))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text("\(model.voxControls.prompt.unicodeScalars.count) / \(VoxControls.maxPromptLength)")
                    .monospacedDigit()
                    .foregroundStyle(model.voxControls.prompt.unicodeScalars.count > VoxControls.maxPromptLength
                                     ? Color.red : Color.secondary)
                    .fixedSize()
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    private var processingPanel: some View {
        pane(studioText("Мастеринг", "Mastering"), icon: "slider.horizontal.3") {
            HStack {
                Menu {
                    ForEach(SoundPreset.allCases) { preset in
                        Button(preset.title) { model.selectSound(preset.rawValue, preset.settings) }
                    }
                    if !model.savedSounds.isEmpty { Divider() }
                    ForEach(model.savedSounds) { preset in
                        Button(preset.name) { model.selectSound(preset.name, preset.settings) }
                    }
                } label: { Label(model.soundTitle, systemImage: "speaker.wave.2") }
                Spacer()
            }
            knob(studioText("Тепло", "Warmth"), value: $model.sound.warmth, in: -4...4, step: 0.1, unit: studioText(" дБ", " dB"))
            knob(studioText("Чёткость", "Clarity"), value: $model.sound.clarity, in: -4...4, step: 0.1, unit: studioText(" дБ", " dB"))
            knob(studioText("Приглушение резких «с»", "De-essing"), value: $model.sound.deEss, in: 0...1, step: 0.05)
            knob(studioText("Выравнивание динамики", "Dynamics Compression"), value: $model.sound.compression, in: 0...1, step: 0.05)
            knob(studioText("Запас до перегруза", "Headroom"), value: $model.sound.outputHeadroom, in: 1...8, step: 0.1, unit: studioText(" дБ", " dB"))
            Toggle(studioText("Студийный мастер · громкость и лимитер", "Studio Master · Loudness and Limiter"), isOn: Binding(
                get: { model.sound.masterLUFS != nil }, set: { model.sound.masterLUFS = $0 ? -16 : nil }))
            if model.sound.masterLUFS != nil {
                knob(studioText("Громкость", "Loudness"), value: Binding(get:{model.sound.masterLUFS ?? -16}, set:{model.sound.masterLUFS = $0}),
                     in: -24 ... -14, step: 0.5, unit: " LUFS")
            }
            Toggle(studioText("Убрать низкочастотный гул", "Remove Low-frequency Rumble"), isOn: $model.sound.lowCut)
            Toggle(studioText("Подрезать лишнюю тишину между фрагментами", "Trim Extra Silence Between Passages"), isOn: $model.sound.trim)
            if model.speechModel == .supertonic {
                knob(studioText("Шаги синтеза · русский", "Synthesis Steps · Russian"), value: $model.sound.detail, in: 6...18, step: 1)
            }
            HStack {
                TextField(studioText("Указания к сценарию", "Script direction"), text: $model.directions)
                Button(studioText("Словари", "Dictionaries"), systemImage: "character.book.closed") { model.showDictionary = true }
            }
        }
    }

    private enum Cleaner: String, CaseIterable, Identifiable {
        case off, rnnoise, deepFilter
        var id: Self { self }
        var label: String {
            switch self { case .off: studioText("Выключено", "Off"); case .rnnoise: "RNNoise"; case .deepFilter: "DeepFilterNet" }
        }
    }

    private var cleaner: Cleaner {
        if model.sound.deepFilterStrength != nil { return .deepFilter }
        if model.sound.rnnoiseStrength != nil { return .rnnoise }
        return .off
    }

    private func selectCleaner(_ selected: Cleaner) {
        model.sound.rnnoiseStrength = selected == .rnnoise ? 0.6 : nil
        model.sound.deepFilterStrength = selected == .deepFilter ? 0.7 : nil
    }

    private var cleanPanel: some View {
        pane(studioText("Модели шумоподавления", "Noise Reduction Models"), icon: "waveform.path") {
            Picker(studioText("Движок", "Engine"), selection: Binding(get: { cleaner }, set: selectCleaner)) {
                Text(Cleaner.off.label).tag(Cleaner.off)
                Text(Cleaner.rnnoise.label).tag(Cleaner.rnnoise).disabled(!RNNoiseEnhancement.available)
                Text(Cleaner.deepFilter.label).tag(Cleaner.deepFilter).disabled(!deepFilterReady)
            }.pickerStyle(.menu)
            if cleaner != .off {
                knob(studioText("Интенсивность", "Strength"), value: Binding(
                    get: { model.sound.deepFilterStrength ?? model.sound.rnnoiseStrength ?? 0.6 },
                    set: { value in
                        if cleaner == .deepFilter { model.sound.deepFilterStrength = value }
                        else if cleaner == .rnnoise { model.sound.rnnoiseStrength = value }
                    }), in: 0.05...1, step: 0.05)
            }
            Text(studioText("RNNoise уже в приложении и работает быстро. DeepFilterNet обрабатывает дорожку целиком и лучше подходит для сложного фонового шума. На чистом синтезе оба лучше оставить выключенными.", "RNNoise is bundled and quick. DeepFilterNet processes the entire track and is better suited to complex background noise. Leave both off for clean synthesis."))
                .font(.caption).foregroundStyle(.secondary)
            if !deepFilterReady {
                Button(installingDeepFilter ? studioText("Устанавливаю DeepFilterNet…", "Installing DeepFilterNet…") : studioText("Установить DeepFilterNet · 28 МБ", "Install DeepFilterNet · 28 MB")) {
                    installingDeepFilter = true
                    deepFilterNote = ""
                    Task {
                        defer { installingDeepFilter = false }
                        do {
                            try await DeepFilterEnhancement.install()
                            deepFilterReady = DeepFilterEnhancement.available
                            deepFilterNote = deepFilterReady ? studioText("DeepFilterNet установлен. Выберите его в списке.", "DeepFilterNet installed. Select it from the list.") : studioText("Модель не найдена.", "Model not found.")
                        } catch { deepFilterNote = error.localizedDescription }
                    }
                }.disabled(installingDeepFilter)
            }
            if !deepFilterNote.isEmpty { Text(deepFilterNote).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func pane<Content: View>(_ title: String, icon: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.headline)
            content()
        }
        .padding(StudioGrid.group).frame(maxWidth: .infinity, alignment: .leading)
        .modifier(StudioOpticalPanel(corner: 17, topOpacity: 0.15, bottomOpacity: 0.05))
    }

    private func knob(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double,
                      unit: String = "", labelWidth: CGFloat = 172) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.callout).frame(width: labelWidth, alignment: .leading)
            Slider(value: value, in: range, step: step).accessibilityLabel(title)
            Text(String(format: step >= 1 ? "%.0f" : "%.2f", value.wrappedValue) + unit)
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 67, alignment: .trailing)
        }
    }
}


struct ModelWindow: View {
    @ObservedObject var model: NarratorState
    var embedded = false
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                StudioSheetHeader(title: studioText("Библиотека голосов", "Voice Library"), subtitle: studioText("Модели и примеры до и после обработки", "Models and Original/Studio demos"), icon: "square.stack.3d.up")
                Spacer()
                Button(model.hubBusy ? studioText("Проверяю…", "Checking…") : studioText("Данные каталога", "Catalog Details"), systemImage: "arrow.clockwise") { model.refreshHub() }
                    .disabled(model.hubBusy)
                if !embedded {
                    Button(studioText("Готово", "Done")) { model.showModels = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }
            Text(studioText("Выберите модель по языку, голосу и скорости. Аудио A/B — один и тот же дубль до и после обработки. Текст и записи не отправляются на Hugging Face.", "Choose a model by language, voice, and speed. A/B audio compares the same take before and after processing. Scripts and recordings are not sent to Hugging Face."))
                .font(.callout).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach([SpeechModel.vox] + SpeechModel.allCases.filter { $0 != .vox }) { entry in
                        card(entry)
                        Divider().padding(.horizontal, 12)
                    }
                }.padding(.trailing, 8)
            }
        }
        .padding(StudioGrid.sheet)
        .frame(width: embedded ? nil : 750, height: embedded ? nil : 600)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
        .studioSheet()
        .disabled(embedded && (model.busy || model.recognizing))
        .task { await model.checkQwen() }
        .onDisappear { model.stopExample() }
    }

    private func card(_ m: SpeechModel) -> some View {
        VStack(alignment:.leading,spacing:7) {
            HStack {
                Text(m.title).font(.headline)
                Text(m.license).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button {
                    model.playExample(m,mastered:false)
                } label: {
                    Label(model.examplePlaying == m && !model.exampleMastered ? studioText("Стоп", "Stop") : studioText("Оригинал", "Original"),
                          systemImage:model.examplePlaying == m && !model.exampleMastered ? "stop.fill" : "play.fill")
                }.accessibilityIdentifier("example-raw-" + m.id)
                Button {
                    model.playExample(m,mastered:true)
                } label: {
                    Label(model.examplePlaying == m && model.exampleMastered ? studioText("Стоп", "Stop") : studioText("Студия", "Studio"),
                          systemImage:model.examplePlaying == m && model.exampleMastered ? "stop.fill" : "waveform")
                }.accessibilityIdentifier("example-studio-" + m.id)
                Button(model.speechModel == m ? studioText("Выбрана", "Selected") : studioText("Выбрать", "Select")) { model.chooseModel(m) }
                    .disabled(model.speechModel == m || model.modelPreparing != nil)
            }
            Text(m.label).font(.subheadline.bold())
            Text(m.summary).font(.callout)
            if let b = model.exampleTimings[m.id], let gen = b["render_s"], let duration = b["audio_s"] {
                Text(String(format:studioText("Mac M4 · %.1f с на %.1f с речи · первый дубль из кеша", "Mac M4 · %.1f s for %.1f s of speech · first cached take"),gen,duration))
                    .font(.callout.monospacedDigit())
                if let warm = b["repeat_s"] {
                    Text(String(format:studioText("Повтор в том же сеансе: %.1f с", "Repeat in the same session: %.1f s"),warm))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(m.published).font(.caption).foregroundStyle(.secondary)
            if let extra = model.hub[m], let downloads = extra.downloads {
                Text(studioText("Hugging Face: \(downloads.formatted()) скачиваний за месяц; это не оценка качества.", "Hugging Face: \(downloads.formatted()) monthly downloads, not a quality score."))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Link(studioText("Веса", "Weights"),destination:m.url)
                Link(studioText("Тесты", "Benchmarks"),destination:m.source)
                if let source = m.independent { Link(studioText("Независимый обзор", "Independent Review"),destination:source) }
                Spacer()
                if model.modelPreparing == m {
                    ProgressView().controlSize(.small)
                    Button(studioText("Остановить", "Stop")) { model.cancelPreparation() }
                } else {
                    Button(studioText("Подготовить", "Prepare")) { model.prepare(m) }.disabled(model.modelPreparing != nil)
                }
            }.font(.callout)
            if let note = model.modelNotes[m] { Text(note).font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal, 12).padding(.vertical, 16)
         .frame(maxWidth: .infinity, alignment: .leading)
         .background(model.speechModel == m ? StudioAppearance.accent.opacity(0.09) : .clear,
                     in: RoundedRectangle(cornerRadius: 10))
    }
}


struct DictionaryWindow: View {
    @ObservedObject var model: NarratorState
    @State private var category: DictionaryKind = .abbreviations
    @State private var query = ""
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                StudioSheetHeader(title: studioText("Словари", "Dictionaries"), subtitle: model.speechModel.title + " · " + model.language.title,
                                  icon: "character.book.closed")
                Spacer()
                Button(studioText("Готово", "Done")) { model.showDictionary = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
            }
            HStack {
                Toggle(studioText("Сокращения", "Abbreviations"),isOn:$model.glossary.abbreviations)
                Toggle(studioText("Сленг", "Slang"),isOn:$model.glossary.slang)
                Toggle(studioText("Ударения", "Word Stress"),isOn:$model.glossary.stress)
            }
            Text(studioText("Правила встроены. Они не меняют исходный сценарий, а только текст, который получает модель.", "Built-in rules apply only to text sent to the model. The script itself stays unchanged."))
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Picker(studioText("Категория", "Category"),selection:$category) {
                    ForEach(DictionaryKind.allCases) { Text($0.title).tag($0) }
                }.fixedSize()
                TextField(studioText("Найти слово или правило", "Find a word or rule"),text:$query)
            }
            let entries = Lexicon.entries(for:model.speechModel,language:model.language).filter {
                $0.kind == category && (query.isEmpty || $0.written.localizedCaseInsensitiveContains(query)
                                               || $0.spoken.localizedCaseInsensitiveContains(query))
            }
            ScrollView {
                LazyVStack(alignment:.leading,spacing:8) {
                    ForEach(entries) { rule in
                        HStack(alignment:.firstTextBaseline) {
                            Text(rule.written).fontWeight(.semibold).frame(width:145,alignment:.leading)
                            Text(rule.spoken).textSelection(.enabled)
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        Divider()
                    }
                }
            }
            if category == .stress, model.language == .russian {
                Text(studioText("Можно поставить ударение прямо в тексте: замо́к или за́мок. Результат всё равно зависит от модели.", "You can mark stress directly in Russian, for example замо́к or за́мок. Results depend on the model."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(StudioGrid.sheet).frame(width: 660, height: 490).studioSheet()
    }
}
