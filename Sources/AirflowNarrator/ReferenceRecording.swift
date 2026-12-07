import AppKit
import AVFoundation
import NarrationCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class ReferenceCapture: ObservableObject {
    @Published private(set) var requesting = false
    @Published private(set) var recording = false
    @Published private(set) var playing = false
    @Published private(set) var elapsed = 0.0
    @Published private(set) var peak = 0.0
    @Published private(set) var take: URL?
    @Published var note = ""
    private let scratch: URL
    private var recorder: AVAudioRecorder?
    private var pendingURL: URL?
    private var player: AVAudioPlayer?
    private var watch: Task<Void, Never>?
    private var live = true

    init(scratch: URL) { self.scratch = scratch }

    func start() async {
        guard live, !requesting, !recording else { return }
        requesting = true
        defer { requesting = false }
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .audio)
        default: allowed = false
        }
        guard live else { return }
        guard allowed else {
            note = "Нет доступа к микрофону. Разрешите Voice Narrator доступ в Системных настройках → Конфиденциальность и безопасность → Микрофон."
            return
        }
        stopPlayback()
        let url = scratch.appendingPathComponent("reference-" + UUID().uuidString + ".wav")
        do {
            let input = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false
            ])
            input.isMeteringEnabled = true
            guard input.prepareToRecord(), input.record(forDuration: 11.8) else {
                throw CocoaError(.fileWriteUnknown)
            }
            pendingURL = url
            recorder = input
            elapsed = 0
            peak = 0
            note = ""
            recording = true
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(50))
                    guard !Task.isCancelled, let self else { return }
                    if !self.tick() { return }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            note = "Не удалось начать запись. Проверьте, выбран ли микрофон в настройках звука."
        }
    }

    private func tick() -> Bool {
        guard let recorder, recorder.isRecording else { finish(); return false }
        recorder.updateMeters()
        elapsed = recorder.currentTime
        peak = max(0, min(1, (Double(recorder.averagePower(forChannel: 0)) + 55) / 55))
        return true
    }

    func finish() {
        guard let url = pendingURL else { return }
        watch?.cancel()
        watch = nil
        recorder?.stop()
        recorder = nil
        pendingURL = nil
        recording = false
        peak = 0
        guard let file = try? AVAudioFile(forReading: url),
              file.fileFormat.sampleRate > 0 else {
            try? FileManager.default.removeItem(at: url)
            note = "Запись не сохранилась. Попробуйте ещё раз."
            return
        }
        let length = Double(file.length) / file.fileFormat.sampleRate
        guard (3...12).contains(length) else {
            try? FileManager.default.removeItem(at: url)
            note = "Дубль слишком короткий. Нужны хотя бы 3 секунды; прочитайте фразу целиком."
            return
        }
        if let old = take { try? FileManager.default.removeItem(at: old) }
        take = url
        elapsed = length
        note = "Дубль готов. Прослушайте его и проверьте, что текст совпадает."
    }

    func togglePlayback() {
        if playing { stopPlayback(); return }
        guard let take, !recording else { return }
        do {
            let playback = try AVAudioPlayer(contentsOf: take)
            guard playback.play() else { throw CocoaError(.fileReadUnknown) }
            player = playback
            playing = true
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(100))
                    guard !Task.isCancelled, let self else { return }
                    if self.player?.isPlaying != true { self.stopPlayback(); return }
                }
            }
        } catch { note = "Не удалось воспроизвести запись." }
    }

    private func stopPlayback() {
        player?.stop()
        player = nil
        if playing { watch?.cancel(); watch = nil }
        playing = false
    }

    func reset() {
        stopPlayback()
        if let take { try? FileManager.default.removeItem(at: take) }
        take = nil
        elapsed = 0
        note = ""
    }

    func close() {
        live = false
        watch?.cancel()
        watch = nil
        recorder?.stop()
        recorder = nil
        if let pendingURL { try? FileManager.default.removeItem(at: pendingURL) }
        pendingURL = nil
        recording = false
        reset()
    }

    func save(_ destination: URL) {
        guard let take else { return }
        do {
            try Data(contentsOf: take).write(to: destination, options: .atomic)
            note = "Оригинал сохранён: \(destination.lastPathComponent)."
        } catch { note = "Не удалось сохранить WAV: \(error.localizedDescription)" }
    }
}

struct ReferenceRecordingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioGlassColor) private var glassTint
    @Environment(\.colorScheme) private var theme
    @StateObject private var capture: ReferenceCapture
    @State private var language: Language
    @State private var transcript: String
    @State private var consent = false
    let apply: (URL, Language, String) -> Bool

    init(initialLanguage: Language, scratch: URL, apply: @escaping (URL, Language, String) -> Bool) {
        _capture = StateObject(wrappedValue: ReferenceCapture(scratch: scratch))
        _language = State(initialValue: initialLanguage)
        _transcript = State(initialValue: Self.prompt(initialLanguage))
        self.apply = apply
    }

    private static func prompt(_ language: Language) -> String {
        if language == .english {
            "I thought the flight would be smooth. Then the ocean grew a corner. So naturally, I blamed the airplane."
        } else {
            "Я думал, полёт будет гладким. Потом у океана появился угол. Так что я, конечно, обвинил самолёт."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 19) {
            NarratorDialogTitle(icon: "mic.fill", title: "Голосовой референс",
                                detail: "VoxCPM2 · запись только на этом Mac")
            readPanel
            capturePanel
            Divider().opacity(0.7)
            Toggle("Это мой голос, и я разрешаю использовать его для озвучки", isOn: $consent)
                .font(.callout)
            HStack(spacing: 10) {
                Button("Закрыть") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer(minLength: 10)
                Button("Сохранить WAV…", systemImage: "square.and.arrow.up") { save() }
                    .disabled(!ready)
                Button("Использовать в Vox") {
                    guard let take = capture.take else { return }
                    if apply(take, language, transcript.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        dismiss()
                    } else { capture.note = "Не удалось применить дубль. Можно сохранить оригинал WAV." }
                }
                .modifier(RecordButtonStyle(tint: glassTint.accent(for: theme)))
                .keyboardShortcut(.defaultAction)
                .disabled(!ready || !consent || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(StudioGrid.sheet)
        .frame(width: 638)
        .studioSheet()
        .onDisappear { capture.close() }
    }

    private var readPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 16) {
                Label("Прочитай вслух", systemImage: "text.alignleft")
                    .font(.headline)
                Spacer(minLength: 10)
                Picker("Язык записи", selection: $language) {
                    ForEach(Language.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .accessibilityLabel("Язык записи")
                .pickerStyle(.segmented)
                .frame(width: 166)
                .disabled(capture.recording || capture.requesting)
                .onChange(of: language) { _, selected in
                    capture.reset()
                    transcript = Self.prompt(selected)
                    consent = false
                }
            }
            let readingSurface = RoundedRectangle(cornerRadius: 13, style: .continuous)
            TextEditor(text: $transcript)
                .font(.system(size: 23, design: .serif))
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 110)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.76), in: readingSurface)
                .overlay { readingSurface.strokeBorder(.primary.opacity(0.09)).allowsHitTesting(false) }
                .accessibilityLabel("Текст для чтения и дословная расшифровка")
                .disabled(capture.recording || capture.requesting)
            Text(language == .english
                 ? "Читай по-английски своим обычным голосом. Не сглаживай и не усиливай акцент. Если сказал иначе, поправь текст после записи."
                 : "Говори естественно, без музыки и фонового шума. Если сказал иначе, поправь текст после записи.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .modifier(NarratorDialogPanel())
    }

    private var capturePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    if capture.recording { capture.finish() }
                    else { Task { await capture.start() } }
                } label: {
                    Label(capture.recording ? "Остановить" : (capture.take == nil ? "Начать запись" : "Перезаписать"),
                          systemImage: capture.recording ? "stop.fill" : "mic.fill")
                        .fixedSize()
                }
                .modifier(RecordButtonStyle(tint: capture.recording ? .red : glassTint.accent(for: theme)))
                .disabled(capture.requesting || transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    capture.togglePlayback()
                } label: {
                    Label(capture.playing ? "Стоп" : "Прослушать", systemImage: capture.playing ? "stop.fill" : "play.fill")
                        .fixedSize()
                }
                .disabled(capture.take == nil || capture.recording || capture.requesting)
                Spacer(minLength: 8)
                if capture.requesting {
                    ProgressView().controlSize(.small).accessibilityLabel("Ожидание доступа к микрофону")
                }
                HStack(spacing: 4) {
                    Image(systemName: capture.recording ? "record.circle" : "timer")
                        .foregroundStyle(capture.recording ? Color.red : Color.secondary)
                        .accessibilityHidden(true)
                    Text(capture.elapsed, format: .number.precision(.fractionLength(1)))
                        .monospacedDigit()
                    Text("с").foregroundStyle(.secondary)
                }
                .font(.callout.weight(.medium))
                .accessibilityElement(children: .combine)
            }
            .controlSize(.large)
            ProgressView(value: capture.recording ? capture.peak : 0)
                .tint(glassTint.accent(for: theme))
                .accessibilityLabel("Уровень микрофона")
                .accessibilityHidden(!capture.recording)
            Text(capture.note.isEmpty ? "Цель: 7–10 секунд. Запись остановится автоматически примерно через 12 секунд." : capture.note)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .modifier(NarratorDialogPanel())
    }

    private var ready: Bool { capture.take != nil && !capture.recording && !capture.requesting }

    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "Voice Narrator — Reference \(language == .english ? "EN" : "RU").wav"
        if panel.runModal() == .OK, let url = panel.url { capture.save(url) }
    }
}

private struct RecordButtonStyle: ViewModifier {
    let tint: Color
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonStyle(.glassProminent).tint(tint)
        } else {
            content.buttonStyle(.borderedProminent).tint(tint)
        }
    }
}
