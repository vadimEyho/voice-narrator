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
                Button("Инструкция (русский)") { showReadme("README") }
                Button("User guide (English)") { showReadme("README.en") }
                Button("CLI для агентов") { showReadme("CLI") }
                Button("Как писать сценарий для озвучки") { showReadme("SCENARIO") }
            }
        }
        Window("Архив", id: "voice-archive") {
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
    @Published var showSound = false
    @Published var savedSounds: [SavedSound] = []
    @Published var speed = 1.0
    @Published var directions = "разговорно"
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
    static let startNote = "Загрузите сценарий или вставьте текст."
    @Published var note = NarratorState.startNote
    @Published private(set) var draftWarning = false
    @Published private(set) var playLevel = 0.0
    @Published private(set) var playTime = 0.0
    @Published private(set) var playDuration = 0.0
    enum Audition: String, CaseIterable, Identifiable {
        case raw, processed
        var id: String { rawValue }
        var title: String { self == .raw ? "Оригинал" : "Обработка" }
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
        previewPair.map { "\($0.rate == 44100 ? "44,1" : String($0.rate / 1000)) кГц · \($0.processing)" }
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
            if !recovered.isEmpty { note = "Черновик восстановлен с этого Mac." }
        }
        if UserDefaults.standard.bool(forKey: Self.interruptedRenderKey) {
            note = "Прошлый синтез прервался. Превью и экспорт можно запустить заново."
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
        note = "Голос: " + selected.title
    }

    func chooseModel(_ new: SpeechModel) {
        let lang = new.languages.contains(language) ? language : new.languages[0]
        setVoice(new.voices(lang)[0])
        showModels = false
        note = new.label
    }

    func checkQwen() async {
        for model: SpeechModel in [.qwen,.vox] where modelPreparing != model {
            modelNotes[model] = await QwenRuntime.status(model:model) ? "Веса в локальном кеше" : "Требуется подготовка"
        }
    }

    func refreshHub() {
        guard !hubBusy else { return }
        hubBusy = true
        Task {
            defer { hubBusy = false }
            for m in SpeechModel.allCases {
                do { hub[m] = try await PublicModelInfo.fetch(m) }
                catch { if modelNotes[m] == nil { modelNotes[m] = "Hugging Face не ответил" } }
            }
        }
    }

    func prepare(_ model: SpeechModel) {
        guard modelPreparing == nil, !busy else { return }
        stopExample()
        modelPreparing = model
        modelNotes[model] = "Подготовка локальных файлов…"
        let voice = model.voices(model.languages.contains(language) ? language : model.languages[0])[0]
        modelWork = Task {
            defer { self.modelPreparing = nil; self.modelWork = nil }
            do { try await engine.prepare(model,voice:voice); modelNotes[model] = "Проверено: модель готова" }
            catch is CancellationError { modelNotes[model] = "Подготовка остановлена" }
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
            modelNotes[model] = "Пример не найден в этой сборке"; return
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
        case .missingAudio: "Выберите или запишите голосовой референс."
        case .missingTranscript: "Введите дословный текст записи."
        case .needsConsent: "Подтвердите использование записи своего голоса."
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
            note = "Текст загружен: \(url.lastPathComponent)."
        } catch { fail("Не удалось открыть текстовый файл в UTF-8.") }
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
            note = "Референс загружен: \(url.lastPathComponent). Проверьте текст записи."
            return true
        } catch { fail(error.localizedDescription); return false }
    }
    func recordHistory(language: Language, voice: Voice, transcript: String) {
        guard let source = referenceURL else { return }
        let name = "Референс · " + language.title
        Task { [weak self] in
            do {
                _ = try await VoiceHistoryStore.shared.addRecording(from: source, name: name,
                                                                   transcript: transcript, language: language.rawValue,
                                                                   voiceID: voice.rawValue)
            } catch {
                self?.note = "Референс выбран, но не попал в историю: " + error.localizedDescription
            }
        }
    }

    @discardableResult
    func useHistoryRecording(_ entry: VoiceHistoryEntry, userApproved: Bool) -> Bool {
        guard !busy, !recognizing, entry.archivedAt == nil, entry.kind == .voiceProfile,
              userApproved || hasApproved(entry) else { return false }
        let transcript = entry.transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !transcript.isEmpty else { fail("В сохранённом голосе нет текста записи."); return false }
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
            note = "Активный голос: " + entry.name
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
        note = "Референс удалён из текущего сеанса."
    }
    func transcribe() {
        guard let ref = referenceURL, !recognizing else { return }
        guard let local = SFSpeechRecognizer(locale: Locale(identifier: language == .russian ? "ru-RU" : "en-US")),
              local.supportsOnDeviceRecognition else {
            fail("Локальная расшифровка для этого языка недоступна на этом Mac. Введите текст записи вручную.")
            return
        }
        recognizer = local
        recognizing = true
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            Task { @MainActor in
                guard let self else { return }
                if status != .authorized {
                    self.recognizing = false
                    self.fail("Доступ к распознаванию не предоставлен. Введите текст записи вручную.")
                    return
                }
                let req = SFSpeechURLRecognitionRequest(url: ref)
                req.requiresOnDeviceRecognition = true
                req.shouldReportPartialResults = false
                self.note = "Расшифровываю запись на Mac…"
                self.speechTask = self.recognizer?.recognitionTask(with: req) { [weak self] result, error in
                    let finished = result?.isFinal == true
                    let phrase = result?.bestTranscription.formattedString
                    let failure = error?.localizedDescription
                    Task { @MainActor in
                        guard let self, self.recognizing else { return }
                        if finished, let phrase {
                            self.referenceText = phrase
                            self.recognizing = false
                            self.note = "Проверьте расшифровку: она должна дословно совпадать с записью."
                        } else if let failure {
                            self.recognizing = false
                            self.fail("Не удалось расшифровать локально: \(failure)")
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
        note = "Останавливаю синтез…"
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
        let presetTitle = soundName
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
                let label = "\(Int(track.duration / 60)):\(String(format: "%02d", Int(track.duration) % 60)) · \(rate) кГц"
                if let destination {
                    let access = destination.startAccessingSecurityScopedResource()
                    defer { if access { destination.stopAccessingSecurityScopedResource() } }
                    try Data(contentsOf: output, options: .mappedIfSafe).write(to: destination, options: .atomic)
                    exportFlash = UUID()
                    note = "Сохранено: \(destination.lastPathComponent) · \(label)"
                    do {
                        _ = try VoiceHistoryStore.shared.addExport(at: destination, name: destination.lastPathComponent,
                                                                  duration: track.duration, language: use.language.rawValue,
                                                                  voiceID: use.rawValue)
                    } catch { note += " · Не добавлено в историю." }
                } else {
                    note = "Подготавливаю два варианта одного дубля…"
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
                    note = "Превью первого фрагмента готово."
                }
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: output)
                note = "Остановлено. Файл не изменён."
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
                Button(action: openScript) { Label("Открыть текст…", systemImage: "folder") }
                    .keyboardShortcut("o")
                    .help("Открыть сценарий из TXT или Markdown (⌘O)")
                    .disabled(locked)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button { showVideoWorkspace = true } label: {
                    Label("Озвучка для видео", systemImage: "film")
                }.help("Подготовить локальную задачу для Alia").disabled(locked)
                Button(action: openRecording) {
                    Label("Записать референс…", systemImage: "mic")
                }.help("Записать голос для Vox").disabled(locked)
                Menu {
                    Picker("Тема", selection: $appearance) {
                        Text("Графит").tag("graphite")
                        Text("Серебро").tag("silver")
                        Text("Как в системе").tag("system")
                    }
                    Divider()
                    Picker("Оттенок стекла", selection: $glassTint) {
                        ForEach(StudioGlassColor.allCases) { color in
                            Text(color.title).tag(color)
                        }
                    }
                } label: { Label("Оформление", systemImage: "circle.lefthalf.filled") }
                .help("Оформление студии")
            }
        }
        .toolbarRole(.editor)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .task(id: model.exportFlash) {
            guard model.note.hasPrefix("Сохранено:"), !reduceMotion else { return }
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
                model.note = "Референс выбран для VoxCPM2. Можно сгенерировать озвучку."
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
                StudioSheetHeader(title: "Пометки в сценарии", subtitle: "Паузы, подача и таймкоды", icon: "text.badge.plus")
                Text("Задайте общую подачу в поле сверху. Команды через запятую: разговорно, спокойно, энергично, медленнее, быстрее, тише, акцент, вопросительно, короткие паузы, длинные паузы.")
                Text("Отдельной строкой в сценарии:")
                Text("[delivery: calm]    подача дальше по тексту\n[pause: 700]        пауза перед следующей фразой, мс\n[at: 02:45]         точное начало следующего блока\n[end: 15:00]        итоговая длина WAV").monospaced()
                Text("Для Vox: [vox: Calm, reflective, with a quiet ending] задаёт подачу следующих фрагментов; [vox: default] возвращает общий стиль. Служебные строки не читаются вслух.")
                    .foregroundStyle(.secondary)
                Button("Открыть руководство со сценарием", systemImage: "book") {
                    if let file = Bundle.main.url(forResource: "SCENARIO", withExtension: "md") { NSWorkspace.shared.open(file) }
                }
                HStack {
                    Spacer()
                    Button("Готово") { model.showDirections = false }
                        .keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }.padding(StudioGrid.sheet).frame(width: 560).studioSheet()
        }
        .alert("Использовать сохранённый голос?", isPresented: Binding(
            get: { pendingVoice != nil },
            set: { if !$0 { pendingVoice = nil } }),
            presenting: pendingVoice) { entry in
                Button("Использовать мой голос") {
                    pendingVoice = nil
                    if model.useHistoryRecording(entry, userApproved: true) { selectPage(.script) }
                }
                Button("Отмена", role: .cancel) { pendingVoice = nil }
            } message: { entry in
                Text("«\(entry.name)» станет активным голосом. Подтверди, что это твой голос и его можно использовать для озвучки. Запись останется на этом Mac.")
            }
        .alert("Voice Narrator", isPresented: $model.showAlert) { Button("ОК", role: .cancel) {} } message: { Text(model.alertText) }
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
            case .script: "Главная"
            case .voice: "Референс голоса"
            case .models: "Библиотека моделей"
            case .processing: "Обработка"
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
                Label("Архив", systemImage: "archivebox")
            }.buttonStyle(StudioRailStyle()).help("Архив голосов, записей и WAV")
        }
        .padding(.horizontal, 10).padding(.vertical, 13)
        .frame(width: 177)
        .frame(maxHeight: .infinity)
        .modifier(StudioOpticalPanel(corner: 19, topOpacity: 0.11, bottomOpacity: 0.025))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Навигация")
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
                Section("Сохранённые голоса") {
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
            Button("Управление голосами…", systemImage: "slider.horizontal.3") { selectPage(.voice) }
        } label: {
            Label(model.voiceTitle, systemImage: model.savedVoice == nil ? "waveform" : "person.crop.circle.fill")
                .lineLimit(1)
        }
        .fixedSize(horizontal: false, vertical: true)
        .help("Выбрать встроенный или сохранённый голос")
        .accessibilityLabel("Активный голос: " + model.voiceTitle)
    }

    private var voiceWorkspace: some View {
        VStack(alignment: .leading, spacing: StudioGrid.group) {
            StudioSheetHeader(title: "Референс голоса", subtitle: "Новая запись или сохранённый голос для клонирования",
                              icon: "waveform.badge.mic")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label(model.speechModel.title, systemImage: "waveform").font(.headline)
                    Spacer(minLength: 4)
                    Picker("Язык", selection: $model.language) {
                        ForEach(Language.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 143)
                    .onChange(of: model.language) { _, value in model.chooseLanguage(value) }
                    Picker("Голос", selection: Binding(get: { model.voice }, set: model.chooseVoice)) {
                        ForEach(model.speechModel.voices(model.language)) { Text($0.title).tag($0) }
                    }.frame(maxWidth: 250)
                }
                HStack(spacing: 8) {
                    Button(action: openRecording) { Label("Записать референс…", systemImage: "mic") }
                        .buttonStyle(.glassProminent)
                    Button { referencePicker = true; importFile = true } label: {
                        Label("Импорт аудио…", systemImage: "arrow.down.doc")
                    }
                    Spacer()
                    if model.referenceURL != nil {
                        Button("Расшифровать") { model.transcribe() }
                        Button("Отвязать", role: .destructive) { model.clearReference() }
                            .help("Убрать из текущего дубля, сохранённый файл в истории не удаляется")
                    }
                }
                if model.referenceURL != nil && model.voice.wantsReference {
                    TextField("Дословный текст записи", text: $model.referenceText, axis: .vertical)
                        .lineLimit(1...3)
                    if let saved = model.savedVoice, model.consent {
                        Label("Активен: " + saved.name, systemImage: "checkmark.circle.fill")
                            .font(.callout)
                    } else {
                        Toggle("Это мой голос, разрешаю использовать его для озвучки", isOn: $model.consent).font(.callout)
                    }
                } else {
                    Text("Для Vox подходит 3–12 секунд чистой речи. Для английского с твоим акцентом запиши фразу на английском.")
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
                    Label("Студия озвучки · на этом Mac", systemImage: "lock")
                        .font(.caption2).foregroundStyle(.secondary)
                    Text("Сценарий").font(.system(size: 34, weight: .semibold)).tracking(-1.1)
                }
                Spacer()
                Menu {
                    Button("Пауза 0,7 с", systemImage: "pause") { insert("[pause: 700]") }
                    Button("Спокойная подача", systemImage: "waveform.path") { insert("[delivery: calm]") }
                    Button("Акцент", systemImage: "exclamationmark") { insert("[delivery: emphasis]") }
                    if model.speechModel == .vox {
                        Button("Интонация Vox", systemImage: "waveform") { insert("[vox: Warm, conversational, with dry humor]") }
                        Button("Вернуть общий стиль Vox", systemImage: "arrow.uturn.backward") { insert("[vox: default]") }
                    }
                    Button("Начало по таймкоду", systemImage: "clock") { insert("[at: 00:00]") }
                    Button("Вернуть общую подачу", systemImage: "arrow.uturn.backward") { insert("[delivery: default]") }
                    Divider()
                    Button("Справка по пометкам", systemImage: "questionmark.circle") { model.showDirections = true }
                } label: { Label("Пометка", systemImage: "text.badge.plus") }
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
                    Label(model.soundName, systemImage: "slider.horizontal.3")
                }.buttonStyle(.plain).foregroundStyle(.secondary)
            }
            .padding(.horizontal, StudioGrid.pane).padding(.bottom, 14)

            ZStack(alignment: .topLeading) {
                if model.text.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Начните писать…").font(.title3.weight(.medium))
                        Text("Вставьте текст или откройте TXT или Markdown.").font(.callout)
                    }
                    .foregroundStyle(.tertiary).padding(.leading, 5).padding(.top, 5)
                    .allowsHitTesting(false).accessibilityHidden(true)
                }
                TextEditor(text: $model.text, selection: $scriptSelection)
                    .font(.system(size: 17))
                    .lineSpacing(5)
                    .scrollContentBackground(.hidden)
                    .focused($editing)
                    .accessibilityLabel("Текст озвучки")
            }
            .padding(.horizontal, StudioGrid.pane - 3)
            .frame(maxHeight: .infinity)

            HStack {
                Label("\(wordCount.formatted())", systemImage: "text.word.spacing")
                    .help("Количество произносимых слов").accessibilityLabel("Слов в сценарии: \(wordCount)")
                Spacer()
                Text("WAV · для монтажа")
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
                    Label(model.busy ? "Синтез речи" : model.recognizing ? "Расшифровка" : "VOICE NARRATOR",
                          systemImage: "waveform")
                        .font(.caption.weight(.semibold)).lineLimit(1)
                    Text(model.draftWarning ? "Черновик не сохранился"
                         : model.busy || model.recognizing ? model.note
                         : model.previewFormat ?? "Локальное превью")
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
                    Text(model.previewMatchesScript ? "Один дубль · две версии" : "Из предыдущей версии сценария")
                        .font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Picker("Версия дубля", selection: Binding(get: { model.audition }, set: model.chooseAudition)) {
                        ForEach(NarratorState.Audition.allCases) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                     .help("Оригинал и обработка одного дубля")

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
        let label = model.playing ? "Пауза" : "Воспроизвести"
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
            Label(model.busy ? "Отменить" : "Сгенерировать", systemImage: model.busy ? "xmark" : "sparkles")
        }
        .keyboardShortcut("g", modifiers: [.command, .shift])
        .controlSize(.large)
        .disabled(!model.busy && !model.canRender)
    }

    private var exportButton: some View {
        studioAction(prominent: false, glass: true) { model.export() } label: {
            Label("Экспорт WAV…", systemImage: "square.and.arrow.up")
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
            StudioSheetHeader(title: "Обработка", subtitle: "Пресеты, мастеринг и указания движку",
                              icon: "slider.horizontal.3")
            ScrollView {
                VStack(alignment: .leading, spacing: StudioGrid.group) {
                    if model.speechModel == .vox { voxPanel }
                    processingPanel
                    cleanPanel
                }.padding(.trailing, 5)
            }
            HStack(spacing: 10) {
                TextField("Название своего пресета", text: $name)
                    .frame(maxWidth: 250)
                Button("Сохранить пресет") { model.saveSound(named: name); name = "" }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer(minLength: 0)
                if !embedded {
                    Button("Готово") { model.showSound = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }
        }
        .onChange(of: model.sound) { _, value in
            if !SoundPreset.allCases.contains(where: { $0.rawValue == model.soundName && $0.settings == value })
               && !model.savedSounds.contains(where: { $0.name == model.soundName && $0.settings == value }) {
                model.soundName = "Пользовательский"
            }
        }
        .padding(StudioGrid.sheet)
        .frame(width: embedded ? nil : 660, height: embedded ? nil : 560)
        .frame(maxWidth: embedded ? .infinity : nil, maxHeight: embedded ? .infinity : nil, alignment: .topLeading)
        .studioSheet()
        .disabled(model.busy || model.recognizing)
    }

    private var voxPanel: some View {
        pane("Подача VoxCPM2", icon: "waveform") {
            HStack(spacing: 9) {
                TextField("Напр.: Warm documentary voice, curious with dry humor", text: $model.voxControls.prompt)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Указание VoxCPM2")
                Menu("Примеры") {
                    Button("Живой девлог") { model.voxControls.prompt = "Conversational documentary voice, curious and brisk, with subtle dry humor." }
                    Button("«Друг рассказывает»") { model.voxControls.prompt = "Natural, friendly and unforced, as if speaking to one friend." }
                    Button("Спокойная документалистика") { model.voxControls.prompt = "Measured documentary delivery, controlled emotion, with clear consonants." }
                    Button("Мягкое вступление") { model.voxControls.prompt = "Quiet and warm opening, with gentle pauses and clean diction." }
                    Divider()
                    Button("Сбросить Vox") { model.voxControls = VoxControls() }
                }.fixedSize()
            }
            HStack(spacing: 12) {
                Stepper("Шаги синтеза: \(model.voxControls.steps)", value: $model.voxControls.steps, in: VoxControls.stepRange)
                    .fixedSize()
                knob("Сила следования", value: $model.voxControls.guidance,
                     in: VoxControls.guidanceRange, step: 0.1, labelWidth: 116)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Промпт описывает подачу. Для твоего акцента лучше использовать собственную запись на английском.")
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
        pane("Мастеринг", icon: "slider.horizontal.3") {
            HStack {
                Menu {
                    ForEach(SoundPreset.allCases) { preset in
                        Button(preset.rawValue) { model.selectSound(preset.rawValue, preset.settings) }
                    }
                    if !model.savedSounds.isEmpty { Divider() }
                    ForEach(model.savedSounds) { preset in
                        Button(preset.name) { model.selectSound(preset.name, preset.settings) }
                    }
                } label: { Label(model.soundName, systemImage: "speaker.wave.2") }
                Spacer()
            }
            knob("Тепло", value: $model.sound.warmth, in: -4...4, step: 0.1, unit: " дБ")
            knob("Чёткость", value: $model.sound.clarity, in: -4...4, step: 0.1, unit: " дБ")
            knob("Приглушение резких «с»", value: $model.sound.deEss, in: 0...1, step: 0.05)
            knob("Выравнивание динамики", value: $model.sound.compression, in: 0...1, step: 0.05)
            knob("Запас до перегруза", value: $model.sound.outputHeadroom, in: 1...8, step: 0.1, unit: " дБ")
            Toggle("Студийный мастер · громкость и лимитер", isOn: Binding(
                get: { model.sound.masterLUFS != nil }, set: { model.sound.masterLUFS = $0 ? -16 : nil }))
            if model.sound.masterLUFS != nil {
                knob("Громкость", value: Binding(get:{model.sound.masterLUFS ?? -16}, set:{model.sound.masterLUFS = $0}),
                     in: -24 ... -14, step: 0.5, unit: " LUFS")
            }
            Toggle("Убрать низкочастотный гул", isOn: $model.sound.lowCut)
            Toggle("Подрезать лишнюю тишину между фрагментами", isOn: $model.sound.trim)
            if model.speechModel == .supertonic {
                knob("Шаги синтеза · русский", value: $model.sound.detail, in: 6...18, step: 1)
            }
            HStack {
                TextField("Указания к сценарию", text: $model.directions)
                Button("Словари", systemImage: "character.book.closed") { model.showDictionary = true }
            }
        }
    }

    private enum Cleaner: String, CaseIterable, Identifiable {
        case off, rnnoise, deepFilter
        var id: Self { self }
        var label: String {
            switch self { case .off: "Выключено"; case .rnnoise: "RNNoise"; case .deepFilter: "DeepFilterNet" }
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
        pane("Модели шумоподавления", icon: "waveform.path") {
            Picker("Движок", selection: Binding(get: { cleaner }, set: selectCleaner)) {
                Text(Cleaner.off.label).tag(Cleaner.off)
                Text(Cleaner.rnnoise.label).tag(Cleaner.rnnoise).disabled(!RNNoiseEnhancement.available)
                Text(Cleaner.deepFilter.label).tag(Cleaner.deepFilter).disabled(!deepFilterReady)
            }.pickerStyle(.menu)
            if cleaner != .off {
                knob("Интенсивность", value: Binding(
                    get: { model.sound.deepFilterStrength ?? model.sound.rnnoiseStrength ?? 0.6 },
                    set: { value in
                        if cleaner == .deepFilter { model.sound.deepFilterStrength = value }
                        else if cleaner == .rnnoise { model.sound.rnnoiseStrength = value }
                    }), in: 0.05...1, step: 0.05)
            }
            Text("RNNoise уже в приложении и работает быстро. DeepFilterNet обрабатывает дорожку целиком и лучше подходит для сложного фонового шума. На чистом синтезе оба лучше оставить выключенными.")
                .font(.caption).foregroundStyle(.secondary)
            if !deepFilterReady {
                Button(installingDeepFilter ? "Устанавливаю DeepFilterNet…" : "Установить DeepFilterNet · 28 МБ") {
                    installingDeepFilter = true
                    deepFilterNote = ""
                    Task {
                        defer { installingDeepFilter = false }
                        do {
                            try await DeepFilterEnhancement.install()
                            deepFilterReady = DeepFilterEnhancement.available
                            deepFilterNote = deepFilterReady ? "DeepFilterNet установлен. Выберите его в списке." : "Модель не найдена."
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
                StudioSheetHeader(title: "Библиотека голосов", subtitle: "Модели и примеры до и после обработки", icon: "square.stack.3d.up")
                Spacer()
                Button(model.hubBusy ? "Проверяю…" : "Данные каталога", systemImage: "arrow.clockwise") { model.refreshHub() }
                    .disabled(model.hubBusy)
                if !embedded {
                    Button("Готово") { model.showModels = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
                }
            }
            Text("Выберите модель по языку, голосу и скорости. Аудио A/B — один и тот же дубль до и после обработки. Текст и записи не отправляются на Hugging Face.")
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
                    Label(model.examplePlaying == m && !model.exampleMastered ? "Стоп" : "Оригинал",
                          systemImage:model.examplePlaying == m && !model.exampleMastered ? "stop.fill" : "play.fill")
                }.accessibilityIdentifier("example-raw-" + m.id)
                Button {
                    model.playExample(m,mastered:true)
                } label: {
                    Label(model.examplePlaying == m && model.exampleMastered ? "Стоп" : "Студия",
                          systemImage:model.examplePlaying == m && model.exampleMastered ? "stop.fill" : "waveform")
                }.accessibilityIdentifier("example-studio-" + m.id)
                Button(model.speechModel == m ? "Выбрана" : "Выбрать") { model.chooseModel(m) }
                    .disabled(model.speechModel == m || model.modelPreparing != nil)
            }
            Text(m.label).font(.subheadline.bold())
            Text(m.summary).font(.callout)
            if let b = model.exampleTimings[m.id], let gen = b["render_s"], let duration = b["audio_s"] {
                Text(String(format:"Mac M4 · %.1f с на %.1f с речи · первый дубль из кеша",gen,duration))
                    .font(.callout.monospacedDigit())
                if let warm = b["repeat_s"] {
                    Text(String(format:"Повтор в том же сеансе: %.1f с",warm))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text(m.published).font(.caption).foregroundStyle(.secondary)
            if let extra = model.hub[m], let downloads = extra.downloads {
                Text("Hugging Face: \(downloads.formatted()) скачиваний за месяц; это не оценка качества.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            HStack {
                Link("Веса",destination:m.url)
                Link("Тесты",destination:m.source)
                if let source = m.independent { Link("Независимый обзор",destination:source) }
                Spacer()
                if model.modelPreparing == m {
                    ProgressView().controlSize(.small)
                    Button("Остановить") { model.cancelPreparation() }
                } else {
                    Button("Подготовить") { model.prepare(m) }.disabled(model.modelPreparing != nil)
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
                StudioSheetHeader(title: "Словари", subtitle: model.speechModel.title + " · " + model.language.title,
                                  icon: "character.book.closed")
                Spacer()
                Button("Готово") { model.showDictionary = false }.keyboardShortcut(.defaultAction).buttonStyle(.glassProminent)
            }
            HStack {
                Toggle("Сокращения",isOn:$model.glossary.abbreviations)
                Toggle("Сленг",isOn:$model.glossary.slang)
                Toggle("Ударения",isOn:$model.glossary.stress)
            }
            Text("Правила встроены. Они не меняют исходный сценарий, а только текст, который получает модель.")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Picker("Категория",selection:$category) {
                    ForEach(DictionaryKind.allCases) { Text($0.rawValue).tag($0) }
                }.fixedSize()
                TextField("Найти слово или правило",text:$query)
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
                Text("Можно поставить ударение прямо в тексте: замо́к или за́мок. Результат всё равно зависит от модели.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.padding(StudioGrid.sheet).frame(width: 660, height: 490).studioSheet()
    }
}
