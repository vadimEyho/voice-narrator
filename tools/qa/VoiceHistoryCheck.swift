import AVFoundation
import Foundation

@MainActor
@main enum VoiceHistoryCheck {
    static func main() async throws {
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("history-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let working = scratch.appendingPathComponent("source.wav")
        let external = scratch.appendingPathComponent("export.wav")
        let root = scratch.appendingPathComponent("History")
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600)!
        buffer.frameLength = 1600
        for i in 0..<1600 { buffer.floatChannelData![0][i] = Float(i % 40) / 100 }
        var fileSettings = format.settings
        fileSettings[AVLinearPCMIsNonInterleaved] = false
        let wav = try AVAudioFile(forWriting: working, settings: fileSettings)
        try wav.write(from: buffer)
        wav.close()
        let bytes = try Data(contentsOf: working)
        try bytes.write(to: external)

        let one = VoiceHistoryStore(root: root)
        let two = VoiceHistoryStore(root: root)
        precondition(one.issue == nil && one.entries.isEmpty)
        let recording = try await one.addRecording(from: working, name: "  Начитка  ", transcript: "Пример текста.",
                                                   language: "ru", voiceID: "voxRUClone")
        precondition(recording.name == "Начитка")
        precondition(abs((recording.duration ?? 0) - 0.1) < 0.00001)
        let managed = try one.audioURL(for: recording)
        let FileManager = FileManager.default
        try FileManager.removeItem(at: working)
        let saved = try Data(contentsOf: managed)
        precondition(saved == bytes && managed.path != working.path)

        let export = try two.addExport(at: external, name: "Экспорт", language: "en", voiceID: "am_adam")
        precondition(two.entries.count == 2, "independent windows lost catalog updates")
        let externalResolved = try two.audioURL(for: export)
        precondition(externalResolved.resolvingSymlinksInPath() == external.resolvingSymlinksInPath())
        let profile = try one.addVoiceProfile(from: recording, name: "  Мой голос  ")
        precondition(one.entries.count == 3 && profile.language == "ru" && profile.voiceID == "voxRUClone")
        precondition(profile.transcript == "Пример текста." && profile.relatedRecordingID == recording.id)
        let profileAudio = try one.audioURL(for: profile)
        precondition(profileAudio == managed)
        let files = try FileManager.contentsOfDirectory(atPath: managed.deletingLastPathComponent().path)
        precondition(files.count == 1, "an export or profile duplicated recording media")

        try two.setArchived(recording.id, true)
        try one.setArchived(profile.id, true)
        let fresh = VoiceHistoryStore(root: root)
        precondition(fresh.entries.filter { $0.archivedAt != nil }.count == 2)
        let afterArchive = try fresh.audioURL(for: profile)
        precondition(afterArchive == managed)
        try fresh.setArchived(profile.id, false)
        try fresh.rename(profile.id, to: "Vox · Русский")
        try fresh.updateTranscript(profile.id, to: "Другой текст.")
        one.reload()
        let updated = one.entries.first { $0.id == profile.id }!
        precondition(updated.name == "Vox · Русский" && updated.archivedAt == nil && updated.transcript == "Другой текст.")
        precondition(one.entries.first { $0.id == recording.id }?.transcript == "Пример текста.")

        let cancelled = Task {
            try? await Task.sleep(for: .seconds(30))
            return try await one.addRecording(from: external, name: "Do not retain", transcript: "")
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            preconditionFailure("Cancelled recording was added")
        } catch is CancellationError {}
        let malformed = scratch.appendingPathComponent("not-really.wav")
        try Data("invalid WAV".utf8).write(to: malformed)
        do {
            _ = try await one.addRecording(from: malformed, name: "Not WAV", transcript: "")
            preconditionFailure("Unreadable audio was added")
        } catch VoiceHistoryError.invalidRecording {}
        let afterRejected = try FileManager.contentsOfDirectory(atPath: managed.deletingLastPathComponent().path)
        precondition(afterRejected.count == 1 && one.entries.count == 3)

        let catalog = root.appendingPathComponent("catalog.json")
        let damaged = Data("corrupt index".utf8)
        try damaged.write(to: catalog)
        one.reload()
        precondition(one.issue != nil && one.entries.count == 3)
        do {
            try one.rename(profile.id, to: "Do not overwrite")
            preconditionFailure("Damaged catalog was replaced")
        } catch VoiceHistoryError.damagedIndex {}
        let afterCorruption = try Data(contentsOf: catalog)
        precondition(afterCorruption == damaged && FileManager.fileExists(atPath: managed.path))

        print("VOICE HISTORY PASS · persisted private WAV, linked export, reused profile audio, language metadata, archive/restore, rename, two writers, cancel and invalid WAV cleanup, corrupt index untouched")
    }
}
