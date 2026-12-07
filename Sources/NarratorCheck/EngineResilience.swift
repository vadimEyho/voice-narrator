import Foundation
import AVFoundation
import NarrationCore

private actor ReentryProbe {
    var attempted = false
    var blocked = false

    func check(_ engine: Engine, destination: URL) async {
        guard !attempted else { return }
        attempted = true
        do {
            _ = try await engine.render(text: "Nested job must not run.", voice: .adam, to: destination)
        } catch NarrationError.engineBusy {
            blocked = true
        } catch {}
    }
}

enum EngineResilience {
    static func run(in dir: URL) async throws {
        let engine = Engine()
        let plan = """
            [at: 00:01]
            Like a calm breeze.
            [at: 00:05]
            Now over the open sea.
            [at: 00:09]
            Then the trees.
            [at: 00:13]
            And the coast is clear.
            [end: 00:17]
            """
        let existing = dir.appendingPathComponent("never-overwrite-on-cancel.wav")
        let nested = dir.appendingPathComponent("nested.wav")
        let marker = Data("existing file".utf8)
        try marker.write(to: existing)
        do {
            _ = try await Task {
                try await engine.render(text: plan, voice: .adam, to: existing) { message in
                    if message.hasPrefix("Готовлю WAV") {
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                }
            }.value
            preconditionFailure("Cancellation during finalization returned success")
        } catch is CancellationError {}
        let after = try Data(contentsOf: existing)
        precondition(after == marker, "Cancellation changed destination")

        let gate = ReentryProbe()
        let render = try await engine.render(text: plan, voice: .adam, to: existing) { _ in
            await gate.check(engine, destination: nested)
        }
        let blocked = await gate.blocked
        precondition(blocked && !FileManager.default.fileExists(atPath: nested.path))
        let file = try AVAudioFile(forReading: render.url)
        let rate = Int(file.processingFormat.sampleRate)
        precondition(rate == 24_000 && file.length == AVAudioFramePosition(17 * rate))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start:buffer.floatChannelData![0],count:Int(buffer.frameLength))
        for t in [1,5,9,13] {
            precondition(samples[(t * rate)..<((t + 3) * rate)].contains{ abs($0) > 0.02 })
            precondition(samples[(t * rate - rate/4)..<(t * rate)].allSatisfy{ abs($0) < 0.00001 })
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        precondition(!files.contains(where: { $0.hasPrefix(".narrator-") }))
        print("ENGINE RESILIENCE PASS · four ordered timecodes and exact length · reentry rejected · cancelled export preserved old bytes · atomic WAV replacement")
    }
}
