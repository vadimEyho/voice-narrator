import AppKit
import NarrationCore
import SwiftUI

struct VideoWorkspace: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.studioGlassColor) private var glassTint
    @Environment(\.colorScheme) private var theme
    let model: NarratorState
    @State private var includeReference = false
    @State private var created: URL?
    @State private var note = ""
    @State private var busy = false

    private var referenceReady: Bool {
        model.voice.wantsReference && model.voice.model.isMLX && model.consent &&
        model.referenceURL != nil && !model.referenceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var jobVoice: Voice {
        if includeReference && referenceReady { return model.voice }
        if model.voice.model == .vox && !model.voice.wantsReference { return model.voice }
        return model.language == .russian ? .voxRUMale : .voxENMale
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            NarratorDialogTitle(icon: "film.stack", title: studioText("Озвучка для видео", "Video Narration"),
                                detail: studioText("Локальная задача для Alia или другого агента", "Local job for Alia or another agent"))
            Text(studioText("Сохраняет текущий сценарий и настройки в отдельную папку. Агент получает WAV через CLI без открытого окна, аккаунта или сервера.", "Save the current script and settings in a job folder. An agent can render the WAV via CLI with no window, account, or server."))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            jobSummary
            if !note.isEmpty || created != nil {
                jobResult
            }
            Divider().opacity(0.7)
            HStack(spacing: 10) {
                Button(studioText("Инструкция", "Guide"), systemImage: "book") {
                    if let file = Bundle.main.url(forResource: "CLI", withExtension: "md") { NSWorkspace.shared.open(file) }
                }
                Spacer(minLength: 12)
                Button(studioText("Закрыть", "Close")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(studioText("Подготовить задачу…", "Prepare Job…")) { chooseDestination() }
                    .modifier(VideoTaskButtonStyle())
                    .disabled(!model.hasText || busy)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(StudioGrid.sheet)
        .frame(width: 575)
        .studioSheet()
    }

    private var jobSummary: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(studioText("Параметры задачи", "Job Settings"), systemImage: "slider.horizontal.3")
                .font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
                GridRow {
                    Text(studioText("Голос", "Voice")).foregroundStyle(.secondary)
                    Text(jobVoice.title).fontWeight(.medium)
                }
                GridRow {
                    Text(studioText("Обработка", "Processing")).foregroundStyle(.secondary)
                    Text((SoundPreset(rawValue: model.soundName) ?? .studio).title)
                        .fontWeight(.medium)
                }
            }
            .font(.callout)
            if referenceReady {
                Divider().opacity(0.7)
                Toggle(studioText("Включить копию выбранного референса в папку задачи", "Copy the selected voice reference into the job folder"), isOn: $includeReference)
                    .font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .modifier(NarratorDialogPanel())
    }

    private var jobResult: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !note.isEmpty {
                Label {
                    Text(note)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } icon: {
                    Image(systemName: created == nil ? "info.circle" : "checkmark.circle.fill")
                        .foregroundStyle(glassTint.accent(for: theme))
                }
            }
            if let created {
                HStack(spacing: 10) {
                    Button(studioText("Показать задачу", "Show Job Folder"), systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([created])
                    }
                    Button(studioText("Скопировать команду", "Copy Command"), systemImage: "document.on.document") {
                        let cli = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/voice-narrator")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(shellQuote(cli.path) + " video --job " + shellQuote(created.path), forType: .string)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .modifier(NarratorDialogPanel())
    }

    private func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = studioText("Выбрать папку", "Choose Folder")
        if panel.runModal() == .OK, let parent = panel.url {
            stage(in: parent)
        }
    }

    private func stage(in parent: URL) {
        busy = true
        defer { busy = false }
        let id = String(UUID().uuidString.lowercased().prefix(12))
        let folder = parent.appendingPathComponent("Voice Narrator Video " + id, isDirectory: true)
        let script = Data(model.text.utf8)
        let keys: [SoundPreset: String] = [.dry:"dry", .natural:"natural", .warm:"warm", .dark:"dark",
                                           .clear:"clear", .soft:"soft", .studio:"studio"]
        let preset = SoundPreset.allCases.first(where: { $0.rawValue == model.soundName }) ?? .studio
        var ownsFolder = false
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            ownsFolder = true
            try script.write(to: folder.appendingPathComponent("script.md"), options: .atomic)
            var spec: [String: Any] = ["schema_version": 1, "job_id": "video-" + id, "input": "script.md",
                                      "output": "narration.wav", "voice": jobVoice.id,
                                      "preset": keys[preset] ?? "studio", "speed": model.speed, "direction": model.directions]
            if jobVoice.model == .vox, model.voxControls != VoxControls() {
                let v = model.voxControls
                spec["vox_controls"] = ["prompt": v.prompt, "steps": v.steps, "guidance": v.guidance]
            }
            if let strength = model.sound.rnnoiseStrength { spec["rnnoise_strength"] = strength }
            if let strength = model.sound.deepFilterStrength { spec["deep_filter_strength"] = strength }
            if includeReference && referenceReady, let source = model.referenceURL {
                let name = "reference." + source.pathExtension
                try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
                try Data(model.referenceText.utf8).write(to: folder.appendingPathComponent("reference.txt"), options: .atomic)
                spec["reference"] = ["audio": name, "transcript": "reference.txt", "consent": true]
            }
            let job = folder.appendingPathComponent("job.json")
            try JSONSerialization.data(withJSONObject: spec, options: [.prettyPrinted, .sortedKeys]).write(to: job, options: .atomic)
            created = job
            note = studioText("Задача готова. Результат появится рядом как narration.wav после запуска агентом.", "Job ready. The agent will render narration.wav in the job folder.")
        } catch {
            if ownsFolder { try? FileManager.default.removeItem(at: folder) }
            note = studioText("Не удалось подготовить задачу: ", "Couldn't prepare the job: ") + error.localizedDescription
        }
    }
}

/// Match the nested-task hierarchy without taking focus away from system controls.
struct NarratorDialogTitle: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        StudioSheetHeader(title: title, subtitle: detail, icon: icon)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NarratorDialogPanel: ViewModifier {
    @Environment(\.colorScheme) private var appearance

    func body(content: Content) -> some View {
        let surface = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content
            .background {
                surface.fill(appearance == .dark ? .white.opacity(0.04) : .white.opacity(0.55))
            }
            .overlay {
                surface.strokeBorder(.primary.opacity(appearance == .dark ? 0.12 : 0.08))
                    .allowsHitTesting(false)
            }
    }
}

private struct VideoTaskButtonStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.buttonStyle(.glassProminent)
        } else {
            content.buttonStyle(.borderedProminent).tint(StudioPalette.accent)
        }
    }
}
