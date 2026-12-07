import Darwin
import Foundation
import MachO

/// Optional, offline Xiph RNNoise speech denoising with the pinned v0.1.1 model.
/// Use only on speech with audible stationary/background noise, not by default.
public enum RNNoiseEnhancement {
    public enum Failure: LocalizedError, Sendable {
        case unavailable
        case unsupportedAudio
        case processing

        public var errorDescription: String? {
            switch self {
            case .unavailable: studioText("Не найден локальный модуль RNNoise. Выключите шумоподавление или установите полную сборку Voice Narrator.", "The local RNNoise library is missing. Turn noise reduction off or install the full Voice Narrator build.")
            case .unsupportedAudio: studioText("Для RNNoise нужна корректная монофоническая дорожка с частотой от 8 до 48 кГц.", "RNNoise requires a valid mono track with a sample rate from 8 to 48 kHz.")
            case .processing: studioText("RNNoise не смог обработать этот звук. Оригинальная дорожка не изменена.", "RNNoise couldn't process this audio. The original track is unchanged.")
            }
        }
    }

    private static let predictionRate = 48_000
    private static let frameSize = 480
    private static let pcmScale: Float = 32_768
    private static let libraryName = "libVoiceNarratorRNNoise.dylib"

    private typealias Create = @convention(c) (OpaquePointer?) -> OpaquePointer?
    private typealias Destroy = @convention(c) (OpaquePointer) -> Void
    private typealias FrameCount = @convention(c) () -> Int32
    private typealias ProcessFrame = @convention(c) (OpaquePointer, UnsafeMutablePointer<Float>, UnsafePointer<Float>) -> Float

    /// A process retains one immutable handle. Backend initialization runs once;
    /// each invocation owns an independent recurrent audio state.
    private final class Backend: @unchecked Sendable {
        let handle: UnsafeMutableRawPointer
        let make: Create
        let destroy: Destroy
        let run: ProcessFrame

        init?(_ library: URL) {
            guard let opened = dlopen(library.path, RTLD_NOW | RTLD_LOCAL) else { return nil }
            guard let createSymbol = dlsym(opened, "rnnoise_create"),
                  let destroySymbol = dlsym(opened, "rnnoise_destroy"),
                  let sizeSymbol = dlsym(opened, "rnnoise_get_frame_size"),
                  let processSymbol = dlsym(opened, "rnnoise_process_frame") else {
                dlclose(opened)
                return nil
            }
            let create = unsafeBitCast(createSymbol, to: Create.self)
            let destroy = unsafeBitCast(destroySymbol, to: Destroy.self)
            let length = unsafeBitCast(sizeSymbol, to: FrameCount.self)
            let run = unsafeBitCast(processSymbol, to: ProcessFrame.self)
            guard length() == RNNoiseEnhancement.frameSize, let state = create(nil) else {
                dlclose(opened)
                return nil
            }
            // v0.1.1 lazily initializes shared FFT tables on first processing.
            // Warm here before the static Backend is published to other threads.
            let silence = [Float](repeating: 0, count: RNNoiseEnhancement.frameSize)
            var output = silence
            _ = output.withUnsafeMutableBufferPointer { out in
                silence.withUnsafeBufferPointer { input in run(state, out.baseAddress!, input.baseAddress!) }
            }
            destroy(state)
            handle = opened
            make = create
            self.destroy = destroy
            self.run = run
        }

        deinit { dlclose(handle) }
    }

    private static let backend: Backend? = {
        var candidates: [URL] = []
        if let location = Bundle.main.privateFrameworksURL {
            candidates.append(location.appendingPathComponent(libraryName))
        }
        // The Agent CLI in Contents/MacOS is not CFBundleExecutable, so its
        // main bundle may not expose Contents/Frameworks through Bundle.
        var size: UInt32 = UInt32(PATH_MAX)
        var location = [CChar](repeating: 0, count: Int(size))
        if _NSGetExecutablePath(&location, &size) != 0 {
            location = [CChar](repeating: 0, count: Int(size))
        }
        if _NSGetExecutablePath(&location, &size) == 0 {
            let path = String(decoding: location.prefix(while: { $0 != 0 }).map(UInt8.init(bitPattern:)), as: UTF8.self)
            let executable = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let bin = executable.deletingLastPathComponent()
            if bin.lastPathComponent == "MacOS" && bin.deletingLastPathComponent().lastPathComponent == "Contents" {
                candidates.append(bin.deletingLastPathComponent()
                    .appendingPathComponent("Frameworks").appendingPathComponent(libraryName))
            }
        }
        return candidates.lazy.compactMap(Backend.init).first
    }()

    public static var available: Bool { backend != nil }

    /// The original sample count and sample-rate timeline are preserved. For
    /// lower rates, interpolate only the model's correction back into the dry
    /// samples, so resampling does not filter the untouched part of the track.
    /// Strength 0 is an exact bypass and does not need the bundled library.
    public static func process(_ samples: [Float], sampleRate: Int, strength: Double = 0.60) throws -> [Float] {
        guard strength.isFinite, (0...1).contains(strength) else { throw Failure.unsupportedAudio }
        if strength == 0 || samples.isEmpty { return samples }
        guard (8_000...predictionRate).contains(sampleRate),
              samples.count <= sampleRate * 1800,
              samples.allSatisfy(\.isFinite) else { throw Failure.unsupportedAudio }
        guard let backend, let state = backend.make(nil) else { throw Failure.unavailable }
        defer { backend.destroy(state) }

        let up = Double(predictionRate) / Double(sampleRate)
        let down = 1 / up
        let workCount = Int(ceil(Double(samples.count) * up))
        let blocks = (workCount + frameSize - 1) / frameSize
        let mix = Float(strength)
        var output = samples
        var predictorInput = [Float](repeating: 0, count: frameSize)
        var previousInput = predictorInput
        var predictorOutput = predictorInput
        var write = 0
        var priorCorrection: Float = 0

        for block in 0...blocks {
            // Check every 160 ms of audio, not per sample.
            if block % 16 == 0 { try Task.checkCancellation() }
            let start = block * frameSize
            for index in 0..<frameSize {
                let position = start + index
                if position >= workCount {
                    predictorInput[index] = 0
                    continue
                }
                let location = Double(position) * down
                let lowIndex = min(samples.count - 1, Int(location))
                let fraction = Float(location - Double(lowIndex))
                let left = samples[lowIndex]
                let right = lowIndex + 1 < samples.count ? samples[lowIndex + 1] : 0
                predictorInput[index] = max(-1, min(1, left + (right - left) * fraction)) * pcmScale
            }

            _ = predictorOutput.withUnsafeMutableBufferPointer { target in
                predictorInput.withUnsafeBufferPointer { source in
                    backend.run(state, target.baseAddress!, source.baseAddress!)
                }
            }

            // The overlap-add predictor emits the previous 10 ms block.
            // Discard the first output and flush once to recover the full tail.
            if block > 0 {
                let from = (block - 1) * frameSize
                for index in 0..<frameSize {
                    let change = (predictorOutput[index] - previousInput[index]) / pcmScale
                    guard change.isFinite else { throw Failure.processing }
                    predictorOutput[index] = change
                }
                while write < samples.count {
                    let offset = Double(write) * up - Double(from)
                    let floor = Int(offset.rounded(.down))
                    let fraction = Float(offset - Double(floor))
                    let needsRight = fraction > 0.00001
                    guard floor + (needsRight ? 1 : 0) < frameSize else { break }
                    guard floor >= -1 else { throw Failure.processing }
                    let left = floor == -1 ? priorCorrection : predictorOutput[floor]
                    let right = needsRight ? predictorOutput[floor + 1] : left
                    let correction = left + (right - left) * fraction
                    output[write] = max(-1, min(1, samples[write] + mix * correction))
                    write += 1
                }
                priorCorrection = predictorOutput[frameSize - 1]
            }
            swap(&predictorInput, &previousInput)
        }

        try Task.checkCancellation()
        guard write == samples.count else { throw Failure.processing }
        return output
    }
}
