import Foundation

/// A local recovery record. It contains the script only, never a reference recording or a transcript.
struct StudioSession {
    private struct Draft: Codable {
        let version: Int
        let text: String
    }

    private let folder: URL
    private var current: URL { folder.appendingPathComponent("script.json") }
    private var previous: URL { folder.appendingPathComponent("script.previous.json") }

    init(folder: URL? = nil) {
        let appID = Bundle.main.bundleIdentifier ?? "studio.eikhols.voice-narrator"
        let name = appID == "studio.eikhols.voice-narrator" ? "Recovery" : "Recovery-" + appID
        self.folder = folder ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceNarrator", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
    }

    func load() -> String? { decode(current)?.text ?? decode(previous)?.text }

    func save(_ script: String) throws {
        if let old = decode(current), old.text == script { return }
        guard !script.isEmpty || FileManager.default.fileExists(atPath: current.path)
            || FileManager.default.fileExists(atPath: previous.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        if let old = decode(current) {
            try write(old, to: previous)
        }
        try write(Draft(version: 1, text: script), to: current)
    }

    private func write(_ draft: Draft, to url: URL) throws {
        try JSONEncoder().encode(draft).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func decode(_ file: URL) -> Draft? {
        guard let data = try? Data(contentsOf: file),
              let draft = try? JSONDecoder().decode(Draft.self, from: data), draft.version == 1 else { return nil }
        return draft
    }
}
