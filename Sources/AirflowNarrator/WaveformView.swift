#if SWIFT_PACKAGE
import NarrationCore
#endif
import Accelerate
import AVFoundation
import SwiftUI

/// Uniform peak bins measured from the decoded PCM, never synthesized decoration.
/// Each bin contains the absolute maximum across its frames and input channels.
struct WaveformEnvelope: Sendable {
    let peaks: [Float]
    let duration: Double

    enum DecodeError: LocalizedError {
        case empty, tooLong, readFailed

        var errorDescription: String? {
            switch self {
            case .empty: studioText("В записи нет аудиоданных.", "This recording contains no audio data.")
            case .tooLong: studioText("Запись слишком длинная для построения волны.", "This recording is too long to display a waveform.")
            case .readFailed: studioText("Не удалось прочитать аудиоданные записи.", "Couldn't read the recording's audio data.")
            }
        }
    }

    static func read(from url: URL, bins: Int = 160) async throws -> Self {
        let work = Task.detached(priority: .utility) {
            try decode(url, bins: min(512, max(24, bins)))
        }
        return try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
    }

    private static func decode(_ url: URL, bins: Int) throws -> Self {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let audio = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let total = audio.length
        let format = audio.processingFormat
        let rate = format.sampleRate
        guard total > 0, rate.isFinite, rate > 0 else { throw DecodeError.empty }
        let duration = Double(total) / rate
        guard duration <= 60 * 60, total <= 345_600_000 else { throw DecodeError.tooLong }
        let channels = Int(format.channelCount)
        guard (1...16).contains(channels) else { throw DecodeError.readFailed }
        let sampleBins = min(bins, Int(total))
        var peaks = [Float](repeating: 0, count: sampleBins)
        let chunk: AVAudioFrameCount = 16_384
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let data = buffer.floatChannelData else { throw DecodeError.readFailed }
        var absoluteFrame: AVAudioFramePosition = 0
        var bucket = 0
        var bucketEnd = total / AVAudioFramePosition(sampleBins)
        while absoluteFrame < total {
            try Task.checkCancellation()
            try audio.read(into: buffer, frameCount: min(chunk, AVAudioFrameCount(total - absoluteFrame)))
            let decoded = Int(buffer.frameLength)
            guard decoded > 0 else { throw DecodeError.readFailed }
            var within = 0
            while within < decoded {
                // All real frames are assigned exactly once, even when bucket
                // boundaries do not divide the file length or read size evenly.
                let count = min(decoded - within, Int(bucketEnd - absoluteFrame))
                guard count > 0, bucket < sampleBins else { throw DecodeError.readFailed }
                for channel in 0..<channels {
                    var value: Float = 0
                    vDSP_maxmgv(data[channel].advanced(by: within), 1, &value, vDSP_Length(count))
                    if value.isFinite { peaks[bucket] = max(peaks[bucket], value) }
                }
                within += count
                absoluteFrame += AVAudioFramePosition(count)
                if absoluteFrame == bucketEnd {
                    bucket += 1
                    if bucket < sampleBins {
                        bucketEnd = total * AVAudioFramePosition(bucket + 1) / AVAudioFramePosition(sampleBins)
                    }
                }
            }
        }
        try Task.checkCancellation()
        return .init(peaks: peaks, duration: duration)
    }
}

/// A signal display with absolute positioning in seconds and a keyboard /
/// VoiceOver-adjustable playhead. While dragging we preview the position, then
/// commit one seek when the pointer is released.
struct StudioWaveformView: View {
    let envelope: WaveformEnvelope?
    let position: Double
    let duration: Double
    let seek: (Double) -> Void
    @GestureState private var draft: Double?
    @FocusState private var hasFocus: Bool

    private var length: Double {
        if duration.isFinite, duration > 0 { return duration }
        return envelope?.duration ?? 0
    }

    private var displayedPosition: Double {
        let time = draft ?? position
        return time.isFinite ? min(max(0, time), length) : 0
    }

    var body: some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                let width = max(1, proxy.size.width)
                Canvas { context, size in
                    draw(in: context, size: size)
                }
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($draft) { value, state, _ in
                            if length > 0 { state = time(for: value.location.x, width: width) }
                        }
                        .onEnded { value in
                            guard length > 0 else { return }
                            hasFocus = true
                            seek(time(for: value.location.x, width: width))
                        }
                )
            }
            .frame(minHeight: 34, idealHeight: 54, maxHeight: 92)

            HStack {
                Text(Self.timecode(displayedPosition)).foregroundStyle(.primary)
                Spacer()
                Text(Self.timecode(length)).foregroundStyle(.secondary)
            }
            .font(.caption2.monospacedDigit())
        }
        .focusable(length > 0)
        .focused($hasFocus)
        .onKeyPress(.leftArrow) { step(by: -5); return .handled }
        .onKeyPress(.rightArrow) { step(by: 5); return .handled }
        .onKeyPress(.home) { if length > 0 { seek(0) }; return .handled }
        .onKeyPress(.end) { if length > 0 { seek(length) }; return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(studioText("Волна и позиция воспроизведения", "Waveform and playback position"))
        .accessibilityValue(length > 0 ? studioText("\(Self.timecode(displayedPosition)) из \(Self.timecode(length))", "\(Self.timecode(displayedPosition)) of \(Self.timecode(length))") : studioText("Нет записи", "No recording"))
        .accessibilityHint(studioText("Стрелки перемещают воспроизведение на пять секунд", "Arrow keys move playback by five seconds"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(by: 5)
            case .decrement: step(by: -5)
            @unknown default: break
            }
        }
    }

    private func time(for x: CGFloat, width: CGFloat) -> Double {
        let span = max(1, width - 4)
        return Double(min(max(0, (x - 2) / span), 1)) * length
    }

    private func step(by seconds: Double) {
        guard length > 0 else { return }
        seek(min(max(0, displayedPosition + seconds), length))
    }

    private func draw(in context: GraphicsContext, size: CGSize) {
        let width = max(1, size.width - 4)
        let progress = length > 0 ? CGFloat(displayedPosition / length) : 0
        let head = 2 + width * progress
        let middle = size.height / 2
        let active = Color.accentColor
        var baseline = Path()
        baseline.move(to: CGPoint(x: 2, y: middle))
        baseline.addLine(to: CGPoint(x: width + 2, y: middle))
        context.stroke(baseline, with: .color(.secondary.opacity(0.20)), lineWidth: 0.75)

        if let peaks = envelope?.peaks, !peaks.isEmpty {
            let count = min(peaks.count, max(1, Int(width / 3.8)))
            let cell = width / CGFloat(count)
            let bar = min(3, max(1, cell * 0.63))
            // The tallest displayed bar is the true peak of this clip. The
            // exponent mildly expands quiet passages without inventing signal.
            let normalizer = max(0.02, peaks.max() ?? 1)
            var seen = Path()
            var remaining = Path()
            for index in 0..<count {
                let first = index * peaks.count / count
                let last = (index + 1) * peaks.count / count
                let peak = peaks[first..<last].max() ?? 0
                let scale = pow(CGFloat(peak / normalizer), 0.76)
                let height = max(1, (size.height - 4) * scale)
                let x = 2 + (CGFloat(index) + 0.5) * cell
                let rect = CGRect(x: x - bar / 2, y: middle - height / 2, width: bar, height: height)
                if x <= head {
                    seen.addRoundedRect(in: rect, cornerSize: CGSize(width: bar/2, height: bar/2))
                } else {
                    remaining.addRoundedRect(in: rect, cornerSize: CGSize(width: bar/2, height: bar/2))
                }
            }
            context.fill(remaining, with: .color(.secondary.opacity(0.54)))
            context.fill(seen, with: .color(active.opacity(0.95)))
        }

        if length > 0 {
            var playhead = Path()
            playhead.move(to: CGPoint(x: head, y: 1))
            playhead.addLine(to: CGPoint(x: head, y: size.height - 1))
            context.stroke(playhead, with: .color(active), lineWidth: draft != nil || hasFocus ? 1.8 : 1.1)
        }
    }

    private static func timecode(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(min(seconds, 86_400).rounded(.down))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
