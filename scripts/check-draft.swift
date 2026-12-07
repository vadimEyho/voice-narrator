import Foundation

@main
struct DraftCheck {
    static func main() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceNarrator-draft-check-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let session = StudioSession(folder: directory)
        try session.save("")
        precondition(!FileManager.default.fileExists(atPath: directory.path))
        try session.save("Сценарий 1")
        try session.save("Draft 2")
        precondition(session.load() == "Draft 2")
        let current = directory.appendingPathComponent("script.json")
        let old = directory.appendingPathComponent("script.previous.json")
        let attrs = try FileManager.default.attributesOfItem(atPath: current.path)
        precondition((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        try Data("broken JSON".utf8).write(to: current)
        precondition(session.load() == "Сценарий 1")
        try session.save("Draft 3")
        precondition(session.load() == "Draft 3")
        precondition(FileManager.default.fileExists(atPath: old.path))
        try session.save("")
        precondition(session.load() == "")
        print("PASS draft recovery: initial blank, atomic rotation, corrupt primary, private file, explicit blank")
    }
}
