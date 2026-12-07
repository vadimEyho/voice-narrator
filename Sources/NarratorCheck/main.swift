import Foundation
import AVFoundation
import NarrationCore

let args = CommandLine.arguments
guard args.count >= 2 else { fatalError("usage: NarratorCheck output-folder [--clone] [--script path]") }
let folder = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
if args.contains("--voice-readiness") {
    let line = "An authorized recording has a transcript."
    precondition(VoiceReadiness.evaluate(voice: .voxENMale, hasReference: false, transcript: "", consent: false) == .ready)
    precondition(VoiceReadiness.evaluate(voice: .voxENClone, hasReference: false, transcript: line, consent: true) == .missingAudio)
    precondition(VoiceReadiness.evaluate(voice: .voxENClone, hasReference: true, transcript: "  ", consent: true) == .missingTranscript)
    precondition(VoiceReadiness.evaluate(voice: .voxENClone, hasReference: true, transcript: line, consent: false) == .needsConsent)
    precondition(VoiceReadiness.evaluate(voice: .voxENClone, hasReference: true, transcript: line, consent: true) == .ready)
    precondition(VoiceReadiness.evaluate(voice: .voxRUClone, hasReference: true, transcript: line, consent: true) == .ready)
    print("SAVED VOICE PASS · profile becomes renderable after explicit consent, missing audio and text blocked")
    exit(0)
}
if args.contains("--resilience") {
    try await EngineResilience.run(in: folder)
    exit(0)
}
if args.contains("--vox-cues") {
    let source = """
        [at: 00:01]
        First line.
        [vox: (Curious), with dry humor.]
        [delivery: energetic]
        [pause: 700]
        Second line.

        ## Next chapter
        Third line.
        [vox: default]
        Fourth line.
        [end: 00:24]
        """
    let plan = try DirectedScript.parse(source)
    precondition(plan.parts.map(\.section.text) == ["First line.", "Second line.", "Third line.", "Fourth line."])
    precondition(plan.parts.map(\.voxPrompt) == [nil, "Curious, with dry humor.", "Curious, with dry humor.", nil])
    precondition(plan.parts[0].startAt == 1 && plan.parts[1].pauseBefore == 0.7 && plan.parts[1].direction.speed > 1)
    precondition(plan.parts[2].direction.speed == 1 && plan.end == 24)
    do {
        _ = try DirectedScript.parse("[vox: ()]\nFirst line.")
        preconditionFailure("Accepted an empty native Vox cue")
    } catch DirectionError.invalidCue {}
    do {
        _ = try await Engine().render(text: source, voice: .adam, to: folder.appendingPathComponent("wrong-model.wav"))
        preconditionFailure("Accepted Vox-specific cues with Kokoro")
    } catch NarrationError.voxCuesRequireVox {}
    if args.contains("--vox-live") {
        let smoke = """
            [vox: Calm, clearly spoken, with a dry sense of humor.]
            The coast looks peaceful now.

            [at: 00:07]
            [vox: default]
            But the wind tells a different story.

            [end: 00:14]
            """
        var effects = SoundPreset.dry.settings
        if args.contains("--rnnoise") {
            precondition(RNNoiseEnhancement.available, "Bundle RNNoise before this explicit test")
            effects.rnnoiseStrength = 0.6
        }
        let output = folder.appendingPathComponent("vox-directed.wav")
        let render = try await Engine().render(text: smoke, voice: .voxENMale,
            sound: effects, vox: .init(prompt: "Adult male documentary narrator with a warm voice.", steps: 8, guidance: 1.8),
            to: output)
        let wav = try AVAudioFile(forReading: render.url)
        precondition(wav.length == 14 * 48_000 && wav.processingFormat.sampleRate == 48_000)
        let buffer = AVAudioPCMBuffer(pcmFormat: wav.processingFormat, frameCapacity: AVAudioFrameCount(wav.length))!
        try wav.read(into: buffer)
        let samples = UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength))
        precondition(samples[0..<96_000].contains { abs($0) > 0.02 })
        precondition(samples[312_000..<336_000].allSatisfy { abs($0) < 0.00001 })
        precondition(samples[336_000..<432_000].contains { abs($0) > 0.02 })
        print("VOX LIVE PASS · native cues + reset + exact 48 kHz anchors, RNNoise: \(effects.rnnoiseStrength != nil)")
    }
    print("VOX CUES PASS · block styling/reset, never spoken, pauses/anchors/chapters preserved, invalid model rejected")
    exit(0)
}
if args.contains("--rnnoise-master") {
    precondition(RNNoiseEnhancement.available, "Bundle RNNoise before this explicit test")
    // Test the master integration at a rate below the native 48 kHz predictor.
    let rate = 24_000
    let frames = rate * 2 + 11
    let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
    var fileSettings = format.settings
    fileSettings[AVLinearPCMIsNonInterleaved] = false
    let input = folder.appendingPathComponent("noise-fixture.wav")
    let file = try AVAudioFile(forWriting: input, settings: fileSettings)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    var seed: UInt64 = 667
    for i in 0..<frames {
        seed = 6364136223846793005 &* seed &+ 1
        let white = Float(Int16(truncatingIfNeeded: seed >> 32)) / 32768
        buffer.floatChannelData![0][i] = white * 0.06
    }
    try file.write(from: buffer)
    file.close()
    let dry = try Engine.masterSample(from: input, to: folder.appendingPathComponent("dry.wav"), settings: SoundPreset.dry.settings)
    var selected = SoundPreset.dry.settings
    selected.rnnoiseStrength = 0.6
    let wet = try Engine.masterSample(from: input, to: folder.appendingPathComponent("noise-reduced.wav"), settings: selected)
    let dryFile = try AVAudioFile(forReading: dry.url)
    let wetFile = try AVAudioFile(forReading: wet.url)
    precondition(dryFile.length == wetFile.length && dryFile.length == AVAudioFramePosition(frames))
    precondition(dry.sampleRate == rate && wet.sampleRate == rate)
    precondition(try! Data(contentsOf: dry.url) != Data(contentsOf: wet.url))
    print("RNNOISE MASTER PASS · model-enabled processing changed PCM without shifting the 24 kHz timeline")
    exit(0)
}
let scriptCheck = "# Title\n\n[Do not read this.]\n\nThe Atlantic looks different now.\n\n> Editor notes"
precondition(Script.spoken(scriptCheck) == "The Atlantic looks different now.")
let sample = "I started building Airflow in the browser, and the coast came much later."
let intro = "At first, the world felt almost too quiet. Then I flew over the coast, and for the first time, it felt like I was actually going somewhere."
let engine = Engine()
if args.contains("--studio-catalog") {
    let seedText = "I started making games in a browser. The coast came later."
    let seed = try await engine.render(text:seedText,voice:.adam,
                to:folder.appendingPathComponent("Synthetic male seed.wav"))
    precondition((3...5).contains(seed.duration), "Synthetic seed length \(seed.duration)")
    let ref = Reference(url:seed.url,transcript:seedText)
    let ru = "Самолёт летел прекрасно, пока океан не превратился в прямоугольник. Это не фича. Это мой баг-репорт."
    let en = "The plane flew beautifully, right up until the ocean turned into a rectangle. That's not a feature. That's my bug report."
    let examples: [(SpeechModel,Voice,String)] = [(.kokoro,.adam,en),(.lux,.own,en),(.supertonic,.m1,ru),
                                                  (.qwen,.qwenRU,ru),(.vox,.voxENMale,en)]
    var report = [String:[String:Double]]()
    for (model, voice, text) in examples {
        let start=Date()
        try await engine.prepare(model,voice:voice)
        let prep=Date().timeIntervalSince(start), begin=Date()
        let rawURL=folder.appendingPathComponent(model.rawValue+".wav")
        let studioURL=folder.appendingPathComponent(model.rawValue+"-studio.wav")
        let raw=try await engine.render(text:text,voice:voice,
                      reference:voice.wantsReference ? ref : nil,instruction:"conversational",
                      sound:SoundPreset.dry.settings,to:rawURL) { message in
            FileHandle.standardOutput.write(Data((message+"\n").utf8))
        }
        let seconds=Date().timeIntervalSince(begin)
        let studio=try Engine.masterSample(from:rawURL,to:studioURL,settings:SoundPreset.studio.settings)
        let f=try AVAudioFile(forReading:rawURL), g=try AVAudioFile(forReading:studioURL)
        precondition(f.length==g.length && f.fileFormat.sampleRate==g.fileFormat.sampleRate
                     && raw.duration>4 && raw.duration<28 && studio.peakDB<=(-1.65))
        report[model.id]=["prepare_s":prep,"render_s":seconds,"audio_s":raw.duration,"rtf":seconds/raw.duration]
        print("A/B PASS \(model.id) \(raw.duration)s, one take, \(raw.sampleRate) Hz, \(studio.peakDB) dBFS")
    }
    try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
        .write(to:folder.appendingPathComponent("Model timings.json"),options:.atomic)
    exit(0)
}
if let i = args.firstIndex(of: "--male-script"), i + 1 < args.count {
    let source = try String(contentsOfFile: args[i+1], encoding: .utf8)
    let target = folder.appendingPathComponent("AIRFLOW Devlog 01 — Voiceover Male.wav")
    let plan = try DirectedScript.parse(source, global:"conversational")
    print("SCRIPT: \(plan.parts.count) passages; end=\(plan.end ?? 0)")
    let track = try await engine.render(text:source,voice:.adam,instruction:"conversational",
        sound:.init(warmth:0.65,clarity:1.15,deEss:0.30,compression:0.24,lowCut:true,outputHeadroom:3),
        to:target) { message in
            FileHandle.standardOutput.write(Data((message+"\n").utf8))
        }
    let file = try AVAudioFile(forReading:track.url)
    if let end = plan.end { precondition(abs(track.duration-end) < 0.0001) }
    precondition(file.fileFormat.sampleRate == 24000 && track.peakDB <= -2.95)
    print("MALE WAV PASS Adam, \(track.duration)s, peak \(track.peakDB) dBFS")
    exit(0)
}
if args.contains("--lexicon") {
    let ru = Lexicon.apply("API, спс. Самолет взлетает; каталог и звонит. https://host/API user@API.com",
                           model:.supertonic,language:.russian,settings:GlossarySettings())
    precondition(ru.contains("эй пи ай") && ru.contains("спасибо") && ru.contains("самолёт") && ru.contains("катало́г") &&
        ru.contains("звони́т") && ru.contains("https://host/API user@API.com"))
    let en = Lexicon.apply("API. IDK. GUI and Godot.",model:.lux,language:.english,settings:GlossarySettings())
    precondition(en.contains("A P I") && en.contains("I don't know") && en.contains("gooey") && en.contains("guh-DOH"))
    let selected = Lexicon.apply("API, idk.",model:.kokoro,language:.english,settings:.init(abbreviations:false,slang:false,stress:false))
    precondition(selected == "API, idk.")
    precondition(try! Direction.parse("question").punctuate("Is it ready.") == "Is it ready?")
    let fixture = """
    [delivery: спокойно]
    Сейчас откройте каталог. Самолет уже на ВПП.

    [delivery: вопросительно]
    API работает.
    """
    let v = try await engine.render(text:fixture,voice:.m1,to:folder.appendingPathComponent("Dictionary demo RU.wav"))
    precondition(v.duration > 4 && v.duration < 25 && v.peakDB <= -2.95)
    print("LEXICON PASS abbreviation + slang + stress + URL protection + question cue; actual Russian WAV \(v.duration)s")
    exit(0)
}
if let i = args.firstIndex(of: "--catalog"), i + 1 < args.count {
    let source = URL(fileURLWithPath: args[i+1])
    let ref = Reference(url:source,transcript:"I started building Airflow in the browser, and the coast came much later.")
    let ru = "Когда самолёт выходит из облаков, берег видно гораздо лучше.\n\nА теперь послушайте, как меняется звук над водой."
    let en = "When the plane comes out of the clouds, the coast is easier to see.\n\nListen to how the sound changes over the water."
    let examples: [(SpeechModel,Voice,String)] = [(.kokoro,.heart,en),(.lux,.own,en),(.supertonic,.m1,ru),(.qwen,.qwenRU,ru)]
    var report = [String:[String:Double]]()
    for (model, voice, text) in examples {
        let start = Date()
        try await engine.prepare(model,voice:voice)
        let load = Date().timeIntervalSince(start)
        let t = Date()
        let settings = SoundSettings()
        let v = try await engine.render(text:text,voice:voice, speed: model == .qwen ? 1.03 : 1,
            reference:voice.model.requiresReference ? ref : nil,sound:settings,
            to:folder.appendingPathComponent(model.rawValue+".wav")) { print($0) }
        let seconds = Date().timeIntervalSince(t)
        let f = try AVAudioFile(forReading:v.url)
        precondition(v.duration > 4 && v.duration < 25 && v.peakDB <= -2.95 && f.length > 96000)
        var timings = ["prepare_s":load,"render_s":seconds,"audio_s":v.duration,"rtf":seconds/v.duration]
        if model != .qwen {
            let hot = Date()
            let repeatAudio = try await engine.render(text:text,voice:voice,
                reference:model.requiresReference ? ref : nil,to:folder.appendingPathComponent(model.rawValue+"-warm.wav"))
            timings["repeat_s"] = Date().timeIntervalSince(hot)
            timings["repeat_audio_s"] = repeatAudio.duration
        }
        report[model.rawValue] = timings
        print("CATALOG PASS \(model.id) render=\(seconds)s audio=\(v.duration)s")
    }
    let reportData = try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
    try reportData.write(to:folder.appendingPathComponent("Model timings.json"),options:.atomic)
    exit(0)
}
if args.contains("--russian") {
    let line = """
    [delivery: спокойно]
    Когда самолёт выходит из облаков, берег видно гораздо лучше.

    [pause: 650]
    А теперь послушайте, как меняется звук над водой.
    """
    let plan = try DirectedScript.parse(line, language: .russian)
    precondition(plan.parts.count == 2 && plan.parts[1].pauseBefore == 0.65)
    let native: [Float] = (0..<12000).map { sin(Float($0) * 0.1) * 0.35 }
    var dry = native, warm = native, clear = native
    SoundProcess.apply(&dry, rate: 44_100, settings: SoundPreset.dry.settings)
    SoundProcess.apply(&warm, rate: 44_100, settings: SoundPreset.warm.settings)
    SoundProcess.apply(&clear, rate: 44_100, settings: SoundPreset.clear.settings)
    precondition(dry == native && warm != clear && warm.allSatisfy(\.isFinite) && clear.allSatisfy(\.isFinite))
    for (voice, preset, name) in [(Voice.m1, SoundPreset.warm, "Русский — Тёплый диктор.wav"),
                                  (.f1,.clear,"Русский — Чёткая речь.wav")] {
        let v = try await engine.render(text: line, voice: voice, sound: preset.settings,
                                         to: folder.appendingPathComponent(name)) { print($0) }
        let f = try AVAudioFile(forReading: v.url)
        precondition(f.fileFormat.sampleRate == 44100 && v.duration > 4 && v.peakDB <= -2.95)
        print("RUSSIAN PASS \(voice.id) \(v.duration)s \(v.peakDB)dBFS")
    }
    exit(0)
}
if args.contains("--directions") {
    let source = """
    # Ignored title
    [at: 00:01]
    [delivery: calm, softer]
    The coastline comes closer.

    [at: 00:05]
    [pause: 700]
    [delivery: energetic]
    Now we can see the approach.

    [end: 00:10]
    """
    let plan = try DirectedScript.parse(source, global: "разговорно")
    precondition(plan.parts.count == 2 && plan.parts[0].startAt == 1
        && plan.parts[1].startAt == 5 && plan.parts[1].pauseBefore == 0.7 && plan.end == 10)
    precondition(plan.parts[0].direction.speed < plan.parts[1].direction.speed)
    for bad in ["[pause: 7000]\nWord.", "[at: 00:05]\nWord.\n[at: 00:04]\nAgain.", "[delivery: unknown]\nWord."] {
        do { _ = try DirectedScript.parse(bad); fatalError("accepted invalid cue") } catch is DirectionError {}
    }
    let track = try await engine.render(text: source, voice: .heart, instruction: "neutral",
        to: folder.appendingPathComponent("Direction timing test.wav")) { print($0) }
    let file = try AVAudioFile(forReading: track.url)
    precondition(file.length == 240_000 && track.duration == 10)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 240_000)!
    try file.read(into: pcm)
    let x = pcm.floatChannelData![0]
    func peak(_ a: Int, _ b: Int) -> Float { (a..<b).reduce(0) { max($0,abs(x[$1])) } }
    precondition(peak(0,24000) == 0 && peak(24000,85000) > 0.02)
    precondition(peak(120000,136800) == 0 && peak(136800,190000) > 0.02)
    print("DIRECTION PASS: 1.0s and 5.7s onsets, 10.0s exact, malformed tags rejected")
    if let i = args.firstIndex(of: "--script"), i + 1 < args.count {
        let text = try String(contentsOfFile: args[i+1], encoding: .utf8)
        let plan = try DirectedScript.parse(text)
        print("DEVLOG PARSE PASS: \(plan.parts.count) passages; end=\(plan.end ?? 0)")
        if args.contains("--render-full") {
            let full = try await engine.render(text: text, voice: .heart,
                to: folder.appendingPathComponent("AIRFLOW Devlog 01 — Voiceover draft.wav")) { print($0) }
            precondition(full.duration == 900)
            print("FULL SCRIPT PASS seconds=\(full.duration) peak=\(full.peakDB)")
        }
    }
    exit(0)
}
let audio = try await engine.render(text: sample, voice: .heart, to: folder.appendingPathComponent("Narrator comparison.wav")) { print($0) }
let check = try AVAudioFile(forReading: audio.url)
precondition(check.length > 24000 && check.fileFormat.sampleRate == 24000 && audio.peakDB <= -2.95)
print("STANDARD PASS seconds=\(audio.duration) peak=\(audio.peakDB) frames=\(check.length)")
if args.contains("--clone") {
    precondition((3...5).contains(audio.duration), "Reference must fit full conditioning window")
    let own = try await engine.render(text: intro, voice: .own, reference: .init(url: audio.url, transcript: sample),
                                      to: folder.appendingPathComponent("Clone engine test — synthetic reference.wav")) { print($0) }
    let file = try AVAudioFile(forReading: own.url)
    precondition(file.length > 48000 && file.fileFormat.sampleRate == 48000 && own.peakDB <= -2.95)
    print("CLONE PASS seconds=\(own.duration) peak=\(own.peakDB) frames=\(file.length)")
}
if let i = args.firstIndex(of: "--script"), i + 1 < args.count {
    let text = try String(contentsOfFile: args[i+1], encoding: .utf8)
    let full = try await engine.render(text: text, voice: .heart, to: folder.appendingPathComponent("AIRFLOW Devlog 01 — Voice test.wav")) { print($0) }
    print("FULL SCRIPT PASS seconds=\(full.duration) peak=\(full.peakDB)")
}
