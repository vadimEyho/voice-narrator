import Foundation
import AVFoundation

@main enum VoiceWaveformCheck {
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("waveform-check-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let frames: AVAudioFrameCount = 50_003  // not a multiple of chunk or bin size
        let bins = 160
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let pcm = buffer.floatChannelData!
        for channel in 0..<2 {
            for i in 0..<Int(frames) { pcm[channel][i] = 0 }
        }
        let impulses: [(Int, Int, Float)] = [(0, 0, 0.125), (0, 16_383, -0.5), (1, 16_384, 0.625),
                                              (0, 25_001, 0.25), (1, 49_999, -0.875)]
        var expected = [Float](repeating: 0, count: bins)
        for (c,i,sample) in impulses {
            pcm[c][i] = sample
            let bucket = (0..<bins).first { (i >= Int(frames) * $0 / bins) && (i < Int(frames) * ($0 + 1) / bins) }!
            expected[bucket] = max(expected[bucket], abs(sample))
        }
        var fileSettings = format.settings
        fileSettings[AVLinearPCMIsNonInterleaved] = false
        let wav = try AVAudioFile(forWriting: url, settings: fileSettings)
        try wav.write(from: buffer)
        wav.close()
        let result = try await WaveformEnvelope.read(from: url, bins: bins)
        precondition(result.peaks == expected)
        precondition(abs(result.duration - Double(frames) / 48_000) < 0.000001)
        precondition(result.peaks.filter { $0 == 0 }.count >= 155)
        let capped = try await WaveformEnvelope.read(from: url, bins: 900)
        precondition(capped.peaks.count == 512 && capped.peaks.max() == 0.875)
        let task = Task {
            try? await Task.sleep(for: .seconds(60))
            return try await WaveformEnvelope.read(from: url)
        }
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("cancelling decoder returned a waveform")
        } catch is CancellationError {}
        print("WAVEFORM PASS · exact stereo PCM peaks across non-even chunk/bin boundaries; silence preserved; finite duration, 512-bin bound and cancellation")
    }
}
