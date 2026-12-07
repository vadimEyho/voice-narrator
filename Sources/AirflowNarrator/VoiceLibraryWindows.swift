import NarrationCore
import AppKit
import AVFoundation
import SwiftUI

struct VoiceLibraryWindow: View {
    @ObservedObject var store: VoiceHistoryStore
    var embedded = false
    var activeVoiceID: UUID? = nil
    let onUseReference: (VoiceHistoryEntry) -> Void

    var body: some View {
        HistoryWindowContent(store: store, archived: false, embedded: embedded, activeVoiceID: activeVoiceID,
                             onUseReference: onUseReference)
    }
}

struct VoiceArchiveWindow: View {
    @ObservedObject var store: VoiceHistoryStore

    var body: some View {
        HistoryWindowContent(store: store, archived: true)
    }
}

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all, profiles, recordings, exports
    var id: Self { self }

    var title: String {
        switch self {
        case .all: studioText("Все", "All")
        case .profiles: studioText("Голоса", "Voices")
        case .recordings: studioText("Записи", "Recordings")
        case .exports: studioText("Экспорт", "Exports")
        }
    }

    func matches(_ entry: VoiceHistoryEntry) -> Bool {
        switch self {
        case .all: true
        case .profiles: entry.kind == .voiceProfile
        case .recordings: entry.kind == .recording
        case .exports: entry.kind == .export
        }
    }
}

@MainActor
private final class HistoryPlayer: ObservableObject {
    @Published private(set) var playing: UUID?
    private var audio: AVAudioPlayer?
    private var access: URL?
    private var observer: Task<Void, Never>?

    func toggle(id: UUID, url: URL) throws {
        if playing == id { stop(); return }
        stop()
        if url.startAccessingSecurityScopedResource() { access = url }
        do {
            let next = try AVAudioPlayer(contentsOf: url)
            guard next.play() else { throw CocoaError(.fileReadUnknown) }
            audio = next
        } catch {
            stop()
            throw error
        }
        playing = id
        observer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(130))
                guard !Task.isCancelled, let self else { return }
                if self.audio?.isPlaying != true { self.stop(); return }
            }
        }
    }

    func stop() {
        observer?.cancel()
        observer = nil
        audio?.stop()
        audio = nil
        access?.stopAccessingSecurityScopedResource()
        access = nil
        playing = nil
    }
}

private struct HistoryNameRequest: Identifiable {
    let entry: VoiceHistoryEntry
    let savingProfile: Bool
    var id: UUID { entry.id }

    var title: String { savingProfile ? studioText("Сохранить голос", "Save Voice") : studioText("Переименовать", "Rename") }
    var explanation: String {
        savingProfile ? studioText("Профиль сохранит выбранный дубль как голосовой референс.", "This profile saves the selected take as a voice reference.") :
            studioText("Имя меняется только в библиотеке. Сам аудиофайл не переименовывается.", "Only the library name changes. The audio file isn't renamed.")
    }
    var icon: String { savingProfile ? "person.crop.circle.badge.plus" : "pencil" }
}

private struct HistoryWindowContent: View {
    @ObservedObject var store: VoiceHistoryStore
    let archived: Bool
    var embedded = false
    var activeVoiceID: UUID? = nil
    var onUseReference: ((VoiceHistoryEntry) -> Void)?
    @StateObject private var player = HistoryPlayer()
    @State private var filter = HistoryFilter.all
    @State private var query = ""
    @State private var message = ""
    @State private var showingError = false
    @State private var nameRequest: HistoryNameRequest?
    @Environment(\.openWindow) private var openWindow

    private var visibleEntries: [VoiceHistoryEntry] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.entries.filter { item in
            (item.archivedAt != nil) == archived && filter.matches(item) &&
                (term.isEmpty || item.name.localizedStandardContains(term))
        }
        .sorted { (archived ? $0.archivedAt ?? $0.createdAt : $0.createdAt) >
            (archived ? $1.archivedAt ?? $1.createdAt : $1.createdAt) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !embedded { header }
            HStack(spacing: 12) {
                Picker(studioText("Показать", "Show"), selection: $filter) {
                    ForEach(HistoryFilter.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .accessibilityLabel(studioText("Фильтр истории", "History filter"))
                .pickerStyle(.segmented)
                .frame(maxWidth: 350)
                Spacer(minLength: 10)
                TextField(studioText("Поиск по названию", "Search by name"), text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 152, idealWidth: 192, maxWidth: 230)
            }
            if let issue = store.issue {
                Label(issue, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if visibleEntries.isEmpty {
                    ContentUnavailableView(
                        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? (archived ? studioText("Архив пуст", "Archive is empty") : studioText("Пока нет записей", "No recordings yet"))
                            : studioText("Ничего не найдено", "No results"),
                        systemImage: archived ? "archivebox" : "waveform",
                        description: Text(emptyDescription)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(visibleEntries) { entry in
                                row(entry)
                                Divider().opacity(0.65)
                            }
                        }
                    }
                    .defaultScrollAnchor(.top)
                }
            }
            .background(.regularMaterial.opacity(0.37), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.primary.opacity(0.09))
                    .allowsHitTesting(false)
            }
            HStack {
                Label(archived ? studioText("Архив не удаляет файлы", "Archiving doesn't delete files") : studioText("Хранится на этом Mac", "Stored on this Mac"),
                      systemImage: archived ? "archivebox" : "lock")
                Spacer()
                Text(studioText("Показано: \(visibleEntries.count)", "Showing: \(visibleEntries.count)"))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(embedded ? 0 : 22)
        .frame(minWidth: embedded ? nil : 640, minHeight: embedded ? 160 : 420)
        .studioSheet()
        .onDisappear { player.stop() }
        .alert(studioText("Файл или история недоступны", "File or history unavailable"), isPresented: $showingError) {
            Button(studioText("ОК", "OK"), role: .cancel) {}
        } message: { Text(message) }
        .sheet(item: $nameRequest) { request in
            HistoryNameSheet(request: request) { name in
                do {
                    if request.savingProfile {
                        _ = try store.addVoiceProfile(from: request.entry, name: name)
                    } else {
                        try store.rename(request.entry.id, to: name)
                    }
                    return nil
                } catch { return error.localizedDescription }
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            StudioSheetHeader(title: archived ? studioText("Архив", "Archive") : studioText("Голоса и записи", "Voices & Recordings"),
                              subtitle: archived ? studioText("Скрытые записи, профили и экспорт", "Archived recordings, profiles, and exports") : studioText("Сохранённые голоса, записи, экспорт", "Saved voices, recordings, and exports"),
                              icon: archived ? "archivebox" : "waveform.badge.mic")
            Spacer(minLength: 10)
            if !archived {
                Button(studioText("Архив", "Archive"), systemImage: "archivebox") { openWindow(id: "voice-archive") }
                    .controlSize(.large)
            }
        }
    }

    private var emptyDescription: String {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return studioText("Попробуйте другое название или снимите фильтр.", "Try a different name or clear the filter.")
        }
        if archived { return studioText("Перемещённые сюда элементы можно восстановить в библиотеку.", "Items moved here can be restored to the library.") }
        switch filter {
        case .all: return studioText("Сохранённые записи, голосовые профили и экспорт появятся здесь.", "Saved recordings, voice profiles, and exports appear here.")
        case .profiles: return studioText("Выберите запись и нажмите «Сохранить как голос».", "Select a recording and choose Save as Voice.")
        case .recordings: return studioText("Сохраните дубль в окне записи.", "Save a take from the recording window.")
        case .exports: return studioText("Экспортируйте WAV из основного окна.", "Export a WAV from the main window.")
        }
    }

    private func row(_ entry: VoiceHistoryEntry) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon(for: entry))
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(StudioPalette.accent)
                .frame(width: 34, height: 34)
                .background(StudioPalette.accent.opacity(0.10), in: .rect(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.body.weight(.medium)).lineLimit(1).help(entry.name)
                HStack(spacing: 5) {
                    Text(typeTitle(for: entry))
                    Text("·")
                    Text(archived ? entry.archivedAt ?? entry.createdAt : entry.createdAt,
                         format: .dateTime.day().month(.abbreviated).year())
                    if let lang = entry.language, lang == "en" || lang == "ru" {
                        Text("·")
                        Text(lang.uppercased())
                    }
                    if let duration = entry.duration, duration.isFinite, duration >= 0 {
                        Text("·")
                        Text(lengthLabel(duration)).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 12)
            if player.playing == entry.id {
                Button {
                    player.stop()
                } label: { Label(studioText("Остановить", "Stop"), systemImage: "stop.fill").labelStyle(.iconOnly) }
                .help(studioText("Остановить прослушивание", "Stop listening"))
                .accessibilityLabel(studioText("Остановить \(entry.name)", "Stop \(entry.name)"))
            } else {
                Button {
                    play(entry)
                } label: { Label(studioText("Прослушать", "Listen"), systemImage: "play.fill").labelStyle(.iconOnly) }
                .help(studioText("Прослушать запись", "Listen to the recording"))
                .accessibilityLabel(studioText("Прослушать \(entry.name)", "Listen to \(entry.name)"))
            }
            if archived {
                Button(studioText("Восстановить", "Restore")) { setArchive(false, entry) }
            } else {
                if entry.kind == .voiceProfile, let onUseReference {
                    if activeVoiceID == entry.id {
                        Label(studioText("Выбран", "Selected"), systemImage: "checkmark.circle.fill").font(.caption.weight(.medium))
                    } else {
                        Button(studioText("Выбрать голос", "Select Voice")) { player.stop(); onUseReference(entry) }
                            .buttonStyle(.glass)
                            .help(studioText("Выбрать этот голос и вернуться к сценарию", "Use this voice and return to the script"))
                    }
                }
                Menu {
                    Button(studioText("Показать файл в Finder", "Show in Finder"), systemImage: "folder") { reveal(entry) }
                    Button(studioText("Переименовать", "Rename"), systemImage: "pencil") {
                        nameRequest = HistoryNameRequest(entry: entry, savingProfile: false)
                    }
                    if entry.kind == .recording,
                       let transcript = entry.transcript,
                       !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(studioText("Сохранить как голос", "Save as Voice"), systemImage: "person.crop.circle.badge.plus") {
                            nameRequest = HistoryNameRequest(entry: entry, savingProfile: true)
                        }
                    }
                    Divider()
                    Button(studioText("Переместить в архив", "Move to Archive"), systemImage: "archivebox") { setArchive(true, entry) }
                } label: {
                    Label(studioText("Действия", "Actions"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel(studioText("Действия для \(entry.name)", "Actions for \(entry.name)"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .contextMenu {
            Button(studioText("Показать файл в Finder", "Show in Finder"), systemImage: "folder") { reveal(entry) }
            if archived {
                Button(studioText("Восстановить", "Restore"), systemImage: "arrow.uturn.backward") { setArchive(false, entry) }
            } else {
                Button(studioText("Переместить в архив", "Move to Archive"), systemImage: "archivebox") { setArchive(true, entry) }
            }
        }
    }

    private func icon(for entry: VoiceHistoryEntry) -> String {
        switch entry.kind {
        case .recording: "mic.fill"
        case .export: "speaker.wave.2"
        case .voiceProfile: "person.wave.2"
        }
    }

    private func typeTitle(for entry: VoiceHistoryEntry) -> String {
        switch entry.kind {
        case .recording: studioText("Запись", "Recording")
        case .export: studioText("Экспорт", "Exports")
        case .voiceProfile: studioText("Голос", "Voice")
        }
    }

    private func lengthLabel(_ duration: Double) -> String {
        let seconds = Int(min(duration, 359_999).rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func play(_ entry: VoiceHistoryEntry) {
        do { try player.toggle(id: entry.id, url: store.audioURL(for: entry)) }
        catch { present(error) }
    }

    private func reveal(_ entry: VoiceHistoryEntry) {
        do {
            let url = try store.audioURL(for: entry)
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch { present(error) }
    }

    private func setArchive(_ archive: Bool, _ entry: VoiceHistoryEntry) {
        do {
            try store.setArchived(entry.id, archive)
            if player.playing == entry.id { player.stop() }
        } catch { present(error) }
    }

    private func present(_ error: Error) {
        message = error.localizedDescription
        showingError = true
    }
}

private struct HistoryNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool
    let request: HistoryNameRequest
    let apply: (String) -> String?
    @State private var name: String
    @State private var issue: String?

    init(request: HistoryNameRequest, apply: @escaping (String) -> String?) {
        self.request = request
        self.apply = apply
        _name = State(initialValue: request.entry.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StudioSheetHeader(title: request.title, subtitle: request.explanation, icon: request.icon)
            TextField(studioText("Название", "Name"), text: $name)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
            if let issue {
                Text(issue).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button(studioText("Отмена", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(studioText("Сохранить", "Save")) {
                    issue = apply(name.trimmingCharacters(in: .whitespacesAndNewlines))
                    if issue == nil { dismiss() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 475)
        .studioSheet()
        .defaultFocus($nameFocused, true)
    }
}
