import Foundation

/// Keeps the same validation for generating now and for any future view of
/// a voice. A saved profile is not selectable for synthesis until the user
/// has explicitly permitted use of its reference in this session.
public enum VoiceReadiness: String, Equatable, Sendable {
    case ready, missingAudio, missingTranscript, needsConsent

    public static func evaluate(voice: Voice, hasReference: Bool, transcript: String, consent: Bool) -> Self {
        guard voice.wantsReference else { return .ready }
        guard hasReference else { return .missingAudio }
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .missingTranscript }
        return consent ? .ready : .needsConsent
    }
}
