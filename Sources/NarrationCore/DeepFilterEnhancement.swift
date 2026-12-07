import AVFoundation
import CryptoKit
import Darwin
import Foundation
import Security

/// Optional pretrained DeepFilterNet3 CPU cleaner, installed only on explicit request.
public enum DeepFilterEnhancement {
    public enum Failure: LocalizedError, Sendable {
        case notInstalled, installInProgress, badDistribution, unsupportedAudio, processing, timedOut
        public var errorDescription: String? {
            switch self {
            case .notInstalled: studioText("DeepFilterNet не установлен. Загрузите модель в настройках обработки.", "DeepFilterNet is not installed. Download it from Processing.")
            case .installInProgress: studioText("Загрузка DeepFilterNet уже выполняется.", "A DeepFilterNet download is already running.")
            case .badDistribution: studioText("Не удалось проверить официальную сборку DeepFilterNet. Модель не установлена.", "Couldn't verify the official DeepFilterNet package. The model was not installed.")
            case .unsupportedAudio: studioText("DeepFilterNet нужна монофоническая дорожка с частотой 24, 44,1 или 48 кГц, до 30 минут.", "DeepFilterNet needs a mono track at 24, 44.1, or 48 kHz, up to 30 minutes long.")
            case .processing: studioText("DeepFilterNet не смог обработать эту дорожку. Оригинал не изменён.", "DeepFilterNet couldn't process this track. The original is unchanged.")
            case .timedOut: studioText("DeepFilterNet не ответил вовремя. Оригинал не изменён.", "DeepFilterNet timed out. The original is unchanged.")
            }
        }
    }

    private actor Installer {
        private var busy = false
        func perform(in parent: URL) async throws {
            guard !busy else { throw Failure.installInProgress }
            busy = true
            defer { busy = false }
            try await DeepFilterEnhancement.installFiles(in: parent)
        }
    }

    private final class DownloadGuard: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) { }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            if totalBytesWritten > byteSize || totalBytesExpectedToWrite > byteSize {
                downloadTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            let allowed = ["github.com", "release-assets.githubusercontent.com", "objects.githubusercontent.com"]
            if let url = request.url, url.scheme == "https", url.user == nil,
               let host = url.host, allowed.contains(host) {
                completionHandler(request)
            } else {
                completionHandler(nil)
            }
        }
    }

    static let source = URL(string: "https://github.com/Rikorose/DeepFilterNet/releases/download/v0.5.6/deep-filter-0.5.6-aarch64-apple-darwin")!
    private static let byteSize: Int64 = 27_877_081
    private static let sha256 = "4601e7f4e4c03e59a4c5b5000216ef3add3e808799cfccd95e14e83ea4611081"
    private static let binary = "deep-filter-0.5.6"
    private static let installer = Installer()

    private static var installRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/VoiceNarrator/DeepFilterNet", isDirectory: true)
    }

    private static var executable: URL { installRoot.appendingPathComponent(binary) }

    /// Lightweight UI hint. The process entry point also checks SHA-256 and
    /// code signature before every invocation, not merely presence on disk.
    public static var available: Bool {
        isPinnedFile(executable, requireExecute: true)
    }

    public static func install() async throws {
        try await installer.perform(in: installRoot)
    }

    // The test harness calls these implementation points under a private
    // scratch directory. The public path and release URL are never overridable.
    static func installFiles(in parent: URL) async throws {
        let target = parent.appendingPathComponent(binary)
        if (try? verify(target)) != nil { return }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 100
        let session = URLSession(configuration: config, delegate: DownloadGuard(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (download, response): (URL, URLResponse)
        do {
            (download, response) = try await session.download(from: source)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw error
        }
        defer { try? FileManager.default.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              isPinnedFile(download, requireExecute: false),
              try hashFile(download) == sha256 else { throw Failure.badDistribution }

        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard Darwin.lstat(parent.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o022 == 0 else {
            throw Failure.badDistribution
        }
        let staging = parent.appendingPathComponent(".install-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let pending = staging.appendingPathComponent(binary)
        try FileManager.default.copyItem(at: download, to: pending)
        guard Darwin.chmod(pending.path, 0o700) == 0 else { throw Failure.badDistribution }
        try verify(pending)
        try Task.checkCancellation()
        // Replace a stale binary only after validating the exact new asset.
        // Rename never follows a symlink at the final path.
        guard Darwin.rename(pending.path, target.path) == 0 else { throw Failure.badDistribution }
    }

    private static func isPinnedFile(_ path: URL, requireExecute: Bool) -> Bool {
        var info = stat()
        return Darwin.lstat(path.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG &&
            info.st_size == byteSize && (!requireExecute || (info.st_uid == getuid() &&
                info.st_mode & 0o100 != 0 && info.st_mode & 0o022 == 0))
    }

    private static func hashFile(_ path: URL) throws -> String {
        let fd = Darwin.open(path.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.badDistribution }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var digest = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func verify(_ path: URL) throws {
        guard isPinnedFile(path, requireExecute: true),
              try hashFile(path) == sha256 else { throw Failure.badDistribution }
        var signed: SecStaticCode?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(path as CFURL, flags, &signed) == errSecSuccess,
              let signed,
              SecStaticCodeCheckValidity(signed, flags, nil) == errSecSuccess else {
            throw Failure.badDistribution
        }
    }

    public static func process(_ samples: [Float], sampleRate: Int, strength: Double) async throws -> [Float] {
        try await process(samples, sampleRate: sampleRate, strength: strength, using: executable)
    }

    static func process(_ samples: [Float], sampleRate: Int, strength: Double, using tool: URL) async throws -> [Float] {
        guard strength.isFinite, (0...1).contains(strength) else { throw Failure.unsupportedAudio }
        if strength == 0 || samples.isEmpty { return samples }
        guard [24_000, 44_100, 48_000].contains(sampleRate),
              samples.count <= sampleRate * 1800,
              samples.allSatisfy(\.isFinite) else { throw Failure.unsupportedAudio }
        let attenuation = String(Int((strength * 20).rounded()))
        if attenuation == "0" { return samples }
        guard isPinnedFile(tool, requireExecute: true) else { throw Failure.notInstalled }
        try verify(tool)
        try Task.checkCancellation()

        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoiceNarrator-DeepFilter-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let input = work.appendingPathComponent("source.wav")
        let outputs = work.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: outputs, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])

        // The official CLI keeps the input rate and removes 30 ms to compensate
        // algorithmic latency. Feed an explicit tail so it never consumes real
        // audio. Four extra zero samples cover observed fractional-rate
        // rounding (44.1 kHz returned one extra sample before this cushion).
        let tail = sampleRate * 30 / 1000 + 4
        try writeInput(samples, sampleRate: sampleRate, tail: tail, to: input)
        let timeout = Duration.seconds(max(30, min(300, samples.count / sampleRate / 2 + 20)))
        try await run(tool: tool, arguments: ["--compensate-delay", "--atten-lim-db", attenuation,
                      "--output-dir", outputs.path, input.path], work: work, timeout: timeout)
        let output = outputs.appendingPathComponent(input.lastPathComponent)
        let result = try readOutput(output, sampleRate: sampleRate, expected: samples.count)
        try Task.checkCancellation()
        return result
    }

    private static func writeInput(_ samples: [Float], sampleRate: Int, tail: Int, to url: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(sampleRate),
                                         channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_384),
              let dst = buffer.floatChannelData?[0] else { throw Failure.processing }
        // The official CLI's hound WAV reader supports signed PCM. Keep
        // quantization confined to the explicitly selected processed copy.
        let formatSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ]
        let file = try AVAudioFile(forWriting: url, settings: formatSettings, commonFormat: .pcmFormatFloat32,
                                   interleaved: false)
        let total = samples.count + tail
        for start in stride(from: 0, to: total, by: 16_384) {
            try Task.checkCancellation()
            let count = min(total - start, 16_384)
            for i in 0..<count {
                let position = start + i
                dst[i] = position < samples.count ? max(-1, min(1, samples[position])) : 0
            }
            buffer.frameLength = AVAudioFrameCount(count)
            try file.write(from: buffer)
        }
        file.close()
    }

    private static func readOutput(_ url: URL, sampleRate: Int, expected: Int) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        // Remove only the tiny known surplus at the end. Reject missing
        // samples and unexpected length changes instead of hiding corruption.
        guard (Int64(expected)...Int64(expected + 8)).contains(file.length), file.fileFormat.channelCount == 1,
              file.fileFormat.sampleRate == Double(sampleRate),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else {
            throw Failure.processing
        }
        var results = [Float]()
        results.reserveCapacity(expected)
        while results.count < expected {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: AVAudioFrameCount(min(expected - results.count, 16_384)))
            guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { throw Failure.processing }
            results += UnsafeBufferPointer(start: data, count: Int(buffer.frameLength))
        }
        guard results.count == expected, results.allSatisfy(\.isFinite) else { throw Failure.processing }
        return results
    }

    private static func run(tool: URL, arguments: [String], work: URL, timeout: Duration) async throws {
        let proc = Process()
        proc.executableURL = tool
        proc.arguments = arguments
        proc.currentDirectoryURL = work
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        proc.environment = ["HOME": work.path, "TMPDIR": work.path,
                            "XDG_CACHE_HOME": work.path, "XDG_CONFIG_HOME": work.path]
        try Task.checkCancellation()
        try proc.run()
        let deadline = ContinuousClock.now.advanced(by: timeout)
        do {
            while proc.isRunning {
                guard ContinuousClock.now < deadline else { throw Failure.timedOut }
                try await Task.sleep(for: .milliseconds(90))
            }
            try Task.checkCancellation()
        } catch {
            if proc.isRunning {
                proc.terminate()
                let grace = Task.detached { try? await Task.sleep(for: .milliseconds(500)) }
                await grace.value
                if proc.isRunning { _ = Darwin.kill(proc.processIdentifier, SIGKILL) }
                for _ in 0..<5 where proc.isRunning {
                    let pause = Task.detached { try? await Task.sleep(for: .milliseconds(50)) }
                    await pause.value
                }
            }
            throw error
        }
        guard proc.terminationReason == .exit, proc.terminationStatus == 0 else {
            throw Failure.processing
        }
    }
}
