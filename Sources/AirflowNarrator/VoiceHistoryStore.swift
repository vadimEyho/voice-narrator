#if SWIFT_PACKAGE
import NarrationCore
#endif
import AVFoundation
import Combine
import Darwin
import Foundation

struct VoiceHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case recording, export, voiceProfile
    }

    let id: UUID
    let kind: Kind
    fileprivate(set) var name: String
    let createdAt: Date
    let duration: Double?
    fileprivate(set) var transcript: String?
    fileprivate(set) var archivedAt: Date?
    let language: String?
    let voiceID: String?
    let relatedRecordingID: UUID?

    fileprivate let managedFile: String?
    fileprivate let externalPath: String?
    fileprivate let bookmark: Data?
}

enum VoiceHistoryError: LocalizedError {
    case unavailable, damagedIndex, missingEntry, missingAudio, invalidName, invalidRecording, missingTranscript, busy, capacity

    var errorDescription: String? {
        switch self {
        case .unavailable: studioText("Не удалось открыть хранилище истории.", "Couldn't open the history store.")
        case .damagedIndex: studioText("История не загружается. Исходные данные оставлены без изменений.", "Couldn't load history. The original data was left unchanged.")
        case .missingEntry: studioText("Запись не найдена в истории.", "This entry wasn't found in history.")
        case .missingAudio: studioText("Файл недоступен. Возможно, он был перемещён или удалён.", "The file is unavailable. It may have been moved or deleted.")
        case .invalidName: studioText("Введите название.", "Enter a name.")
        case .invalidRecording: studioText("Нужен существующий аудиофайл.", "Select an existing audio file.")
        case .missingTranscript: studioText("Добавьте текст записи для голосового профиля.", "Add the recording transcript to save a voice profile.")
        case .busy: studioText("История обновляется в другом окне или экземпляре. Попробуйте ещё раз.", "Another window or instance is updating history. Try again.")
        case .capacity: studioText("История достигла предельного размера. Данные не были изменены.", "The history store is full. Nothing was changed.")
        }
    }
}

/// Stores only explicit library operations. Managed audio is private and
/// external exports are references, not extra copies. The archive is reversible.
@MainActor
final class VoiceHistoryStore: ObservableObject {
    static let shared = VoiceHistoryStore()

    @Published private(set) var entries: [VoiceHistoryEntry] = []
    @Published private(set) var issue: String?
    let root: URL

    private struct Catalog: Codable {
        var version = 1
        var entries: [VoiceHistoryEntry] = []
    }

    private static let maxIndexBytes = 16_777_216
    private var index: URL { root.appendingPathComponent("catalog.json") }
    private var audioFolder: URL { root.appendingPathComponent("Recordings", isDirectory: true) }

    init(root: URL? = nil) {
        self.root = root?.standardizedFileURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceNarrator/History", isDirectory: true)
        reload()
    }

    /// The catalog is parsed as a whole; on malformed data don't publish a
    /// misleading empty state or permit writes to replace the damaged index.
    func reload() {
        do {
            entries = try readCatalog().entries
            issue = nil
        } catch {
            issue = error.localizedDescription
        }
    }

    @discardableResult
    func addRecording(from source: URL, name: String, transcript: String, duration: Double? = nil,
                      language: String? = nil, voiceID: String? = nil) async throws -> VoiceHistoryEntry {
        try Task.checkCancellation()
        let cleanedName = try Self.checkedName(name)
        try prepareStorage()
        let id = UUID()
        let ext = source.pathExtension.lowercased()
        let suffix = Self.acceptedExtensions.contains(ext) ? ext : "wav"
        let fileName = id.uuidString + "." + suffix
        let staging = audioFolder.appendingPathComponent("." + id.uuidString + ".pending." + suffix)
        let destination = audioFolder.appendingPathComponent(fileName)
        let copy = Task.detached(priority: .utility) {
            try Self.copyRecording(from: source, to: staging)
        }
        defer { try? FileManager.default.removeItem(at: staging) }
        let measuredDuration = try await withTaskCancellationHandler {
            try await copy.value
        } onCancel: { copy.cancel() }
        try Task.checkCancellation()
        let entry = VoiceHistoryEntry(
            id: id, kind: .recording, name: cleanedName, createdAt: Date(),
            duration: Self.cleanDuration(duration) ?? measuredDuration, transcript: Self.cleanTranscript(transcript),
            archivedAt: nil, language: Self.cleanTag(language), voiceID: Self.cleanTag(voiceID),
            relatedRecordingID: nil, managedFile: fileName, externalPath: nil, bookmark: nil
        )
        try FileManager.default.moveItem(at: staging, to: destination)
        do {
            try mutate { $0.entries.insert(entry, at: 0) }
        } catch {
            // Do not leave an undiscoverable recording on an ordinary failure.
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return entry
    }

    @discardableResult
    func addExport(at url: URL, name: String, duration: Double? = nil,
                   language: String? = nil, voiceID: String? = nil) throws -> VoiceHistoryEntry {
        guard url.isFileURL else { throw VoiceHistoryError.invalidRecording }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw VoiceHistoryError.missingAudio
        }
        let storedBookmark = (try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                    includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil))
        let entry = VoiceHistoryEntry(
            id: UUID(), kind: .export, name: try Self.checkedName(name), createdAt: Date(),
            duration: Self.cleanDuration(duration), transcript: nil, archivedAt: nil,
            language: Self.cleanTag(language), voiceID: Self.cleanTag(voiceID),
            relatedRecordingID: nil, managedFile: nil, externalPath: url.standardizedFileURL.path, bookmark: storedBookmark
        )
        try mutate { $0.entries.insert(entry, at: 0) }
        return entry
    }

    @discardableResult
    func addVoiceProfile(from source: VoiceHistoryEntry, name: String, transcript: String? = nil) throws -> VoiceHistoryEntry {
        let cleanedName = try Self.checkedName(name)
        return try mutate { catalog in
            guard let stored = catalog.entries.first(where: { $0.id == source.id }),
                  stored.kind != .export,
                  let recording = catalog.entries.first(where: {
                      $0.id == (stored.relatedRecordingID ?? stored.id) && $0.kind == .recording
                  }) else { throw VoiceHistoryError.missingEntry }
            guard let text = Self.cleanTranscript(transcript ?? stored.transcript ?? recording.transcript ?? "") else {
                throw VoiceHistoryError.missingTranscript
            }
            guard let file = recording.managedFile else { throw VoiceHistoryError.missingAudio }
            _ = try checkedAudioURL(audioFolder.appendingPathComponent(file))
            let profile = VoiceHistoryEntry(
                id: UUID(), kind: .voiceProfile, name: cleanedName, createdAt: Date(),
                duration: recording.duration, transcript: text, archivedAt: nil,
                language: stored.language ?? recording.language, voiceID: stored.voiceID ?? recording.voiceID,
                relatedRecordingID: recording.id, managedFile: nil, externalPath: nil, bookmark: nil
            )
            catalog.entries.insert(profile, at: 0)
            return profile
        }
    }

    func setArchived(_ id: UUID, _ archived: Bool) throws {
        try edit(id) { entry in
            entry.archivedAt = archived ? (entry.archivedAt ?? Date()) : nil
        }
    }

    func rename(_ id: UUID, to name: String) throws {
        let cleaned = try Self.checkedName(name)
        try edit(id) { $0.name = cleaned }
    }

    func updateTranscript(_ id: UUID, to transcript: String) throws {
        try edit(id) { entry in
            guard entry.kind != .export else { throw VoiceHistoryError.missingEntry }
            let text = Self.cleanTranscript(transcript)
            if entry.kind == .voiceProfile && text == nil { throw VoiceHistoryError.missingTranscript }
            entry.transcript = text
        }
    }

    /// Fetch current metadata before playback, so an entry obtained from a
    /// filtered/archived view cannot smuggle a stale destination or bookmark.
    func audioURL(for entry: VoiceHistoryEntry) throws -> URL {
        guard let current = entries.first(where: { $0.id == entry.id }) else { throw VoiceHistoryError.missingEntry }
        switch current.kind {
        case .recording:
            guard let file = current.managedFile else { throw VoiceHistoryError.missingAudio }
            return try checkedAudioURL(audioFolder.appendingPathComponent(file))
        case .voiceProfile:
            guard let backing = entries.first(where: { $0.id == current.relatedRecordingID && $0.kind == .recording }),
                  let file = backing.managedFile else { throw VoiceHistoryError.missingAudio }
            return try checkedAudioURL(audioFolder.appendingPathComponent(file))
        case .export:
            if let bookmark = current.bookmark {
                for options: URL.BookmarkResolutionOptions in [[.withSecurityScope, .withoutUI], [.withoutUI]] {
                    var stale = false
                    if let url = try? URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil,
                                          bookmarkDataIsStale: &stale),
                       let existing = try? checkedAudioURL(url) {
                        return existing
                    }
                }
            }
            guard let path = current.externalPath else { throw VoiceHistoryError.missingAudio }
            return try checkedAudioURL(URL(fileURLWithPath: path))
        }
    }

    private func checkedAudioURL(_ url: URL) throws -> URL {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw VoiceHistoryError.missingAudio
        }
        return url
    }

    private func prepareStorage() throws {
        do {
            try FileManager.default.createDirectory(at: audioFolder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // Foundation applies attributes to the final component; explicitly
            // restrict History itself, which contains transcripts in its index.
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        } catch {
            throw VoiceHistoryError.unavailable
        }
    }

    private func readCatalog() throws -> Catalog {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: index)
        } catch {
            let code = error as NSError
            if (code.domain == NSCocoaErrorDomain
                && [CocoaError.fileReadNoSuchFile.rawValue, CocoaError.fileNoSuchFile.rawValue].contains(code.code))
                || (code.domain == NSPOSIXErrorDomain && code.code == Int(ENOENT)) {
                return Catalog()
            }
            throw VoiceHistoryError.unavailable
        }
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maxIndexBytes + 1) ?? Data()
        guard data.count <= Self.maxIndexBytes,
              let value = try? JSONDecoder().decode(Catalog.self, from: data),
              value.version == 1, Self.valid(value) else { throw VoiceHistoryError.damagedIndex }
        return value
    }

    private func mutate<T>(_ body: (inout Catalog) throws -> T) throws -> T {
        try prepareStorage()
        let lockURL = root.appendingPathComponent("catalog.lock")
        let lock = lockURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return -1 as Int32 }
            return Darwin.open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        }
        guard lock >= 0 else { throw VoiceHistoryError.unavailable }
        defer { _ = Darwin.close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw VoiceHistoryError.busy }
        do {
            // Reload while holding the lock: even two separate instances
            // cannot write stale snapshots over each other.
            var catalog = try readCatalog()
            let result = try body(&catalog)
            let data = try JSONEncoder().encode(catalog)
            guard data.count <= Self.maxIndexBytes else { throw VoiceHistoryError.capacity }
            try data.write(to: index, options: .atomic)
            entries = catalog.entries
            issue = nil
            return result
        } catch {
            if case VoiceHistoryError.damagedIndex = error { issue = error.localizedDescription }
            throw error
        }
    }

    private func edit(_ id: UUID, _ change: (inout VoiceHistoryEntry) throws -> Void) throws {
        try mutate { catalog in
            guard let i = catalog.entries.firstIndex(where: { $0.id == id }) else { throw VoiceHistoryError.missingEntry }
            try change(&catalog.entries[i])
        }
    }

    private nonisolated static let acceptedExtensions: Set<String> = ["wav", "wave", "aiff", "aif", "aifc", "caf", "mp3", "m4a", "aac", "flac", "mp4"]

    private nonisolated static func checkedName(_ value: String) throws -> String {
        let name = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !name.isEmpty else { throw VoiceHistoryError.invalidName }
        return name
    }

    private nonisolated static func cleanTag(_ value: String?) -> String? {
        let cleaned = String((value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        return cleaned.isEmpty ? nil : cleaned
    }

    private nonisolated static func cleanTranscript(_ value: String) -> String? {
        let cleaned = String(value.trimmingCharacters(in: .whitespacesAndNewlines).prefix(25_000))
        return cleaned.isEmpty ? nil : cleaned
    }

    private nonisolated static func cleanDuration(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private nonisolated static func valid(_ catalog: Catalog) -> Bool {
        guard Set(catalog.entries.map(\.id)).count == catalog.entries.count else { return false }
        let recordingIDs = Set(catalog.entries.filter { $0.kind == .recording }.map(\.id))
        for entry in catalog.entries {
            guard !entry.name.isEmpty, entry.duration == nil || cleanDuration(entry.duration) != nil else { return false }
            switch entry.kind {
            case .recording:
                guard let file = entry.managedFile, entry.externalPath == nil, entry.relatedRecordingID == nil,
                      file.hasPrefix(entry.id.uuidString + "."),
                      acceptedExtensions.contains(String(file.dropFirst(entry.id.uuidString.count + 1)))
                else { return false }
            case .export:
                guard let path = entry.externalPath, path.hasPrefix("/"), entry.managedFile == nil,
                      entry.relatedRecordingID == nil else { return false }
            case .voiceProfile:
                guard let id = entry.relatedRecordingID, recordingIDs.contains(id), entry.managedFile == nil,
                      entry.externalPath == nil, entry.transcript?.isEmpty == false else { return false }
            }
        }
        return true
    }

    private nonisolated static func copyRecording(from url: URL, to staging: URL) throws -> Double {
        try Task.checkCancellation()
        guard url.isFileURL else { throw VoiceHistoryError.invalidRecording }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0,
              size <= 512 * 1_024 * 1_024 else { throw VoiceHistoryError.invalidRecording }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: staging.path, contents: nil,
                                              attributes: [.posixPermissions: 0o600]) else { throw VoiceHistoryError.unavailable }
        let output = try FileHandle(forWritingTo: staging)
        defer { try? output.close() }
        var written = 0
        while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            written += chunk.count
            guard written <= size else { throw VoiceHistoryError.invalidRecording }
            try output.write(contentsOf: chunk)
        }
        guard written == size else { throw VoiceHistoryError.invalidRecording }
        try Task.checkCancellation()
        try output.synchronize()
        let audio: AVAudioFile
        do {
            audio = try AVAudioFile(forReading: staging)
        } catch { throw VoiceHistoryError.invalidRecording }
        guard let duration = cleanDuration(Double(audio.length) / audio.processingFormat.sampleRate) else {
            throw VoiceHistoryError.invalidRecording
        }
        return duration
    }
}
