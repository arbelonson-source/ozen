import Foundation

/// How hot the phone is, in the four steps iOS reports
/// (`ProcessInfo.ThermalState`), without importing anything Apple-only.
public enum DeviceHeat: Int, Sendable, Comparable, CaseIterable {
    case nominal, fair, serious, critical

    public static func < (lhs: DeviceHeat, rhs: DeviceHeat) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// How often Whisper re-reads the sentence still being spoken.
///
/// Every live pass re-decodes the whole utterance so far, so over a long
/// dinner the model runs thousands of times. A phone that gets hot slows
/// its own chips down, and then each pass takes longer and the captions
/// fall further behind: running flat out makes things worse. So the
/// in-progress text refreshes less often when the phone is hot or in Low
/// Power Mode, and never more often than the last pass took. The final,
/// careful pass at the end of each sentence is never skipped; only the
/// live preview slows down.
public enum InferenceCadence {
    public static let baseSeconds = 0.6
    public static let maxRestSeconds = 1.5

    public static func secondsBetweenLivePasses(
        heat: DeviceHeat,
        lowPowerMode: Bool,
        lastPassSeconds: Double?
    ) -> Double {
        var interval: Double
        switch heat {
        case .nominal, .fair: interval = baseSeconds
        case .serious: interval = 1.5
        case .critical: interval = 4.0
        }
        if lowPowerMode {
            interval = max(interval, 1.2)
        }
        // `interval` is measured from the start of one pass to the start of
        // the next (WhisperKitEngine.runStreaming counts the audio that
        // arrived since a pass began), and audio keeps arriving in real time
        // while a pass runs. So the rest after a pass is `interval` minus
        // the pass's own length. Give the chip as long to rest as it just
        // worked, capped at `maxRestSeconds` so a person never waits long
        // for the live text after one slow pass; a hot phone still rests at
        // least its heat step once a pass has outlasted it.
        if let lastPassSeconds, lastPassSeconds.isFinite, lastPassSeconds > 0 {
            var rest = min(lastPassSeconds, maxRestSeconds)
            if lastPassSeconds >= interval {
                rest = max(rest, interval)
            }
            interval = max(interval, lastPassSeconds + rest)
        }
        return interval
    }

    /// Speech a line needs, from where it began to where it was last
    /// heard, before its first live pass. Without it the first pass ran
    /// over the half second of lead-in and a syllable: a whole pass of the
    /// phone's time that came back empty or as a guess, while the person
    /// had barely started. The Android app waits for the same second.
    public static let firstPassSpeechSeconds = 1.0

    /// Whether the line still being spoken gets a live pass now: at least
    /// `interval` seconds of new audio since the last one, in a line with
    /// at least `firstPassSpeechSeconds` of speech. A line's final pass
    /// doesn't ask.
    public static func livePassDue(
        samples: Int,
        samplesAtLastPass: Int,
        interval: Double,
        firstSpeechStart: Int?,
        lastSpeechEnd: Int,
        sampleRate: Double
    ) -> Bool {
        let enoughNewAudio = samples - samplesAtLastPass >= Int(interval * sampleRate)
        let speechSoFar = lastSpeechEnd - (firstSpeechStart ?? lastSpeechEnd)
        return enoughNewAudio && speechSoFar >= Int(firstPassSpeechSeconds * sampleRate)
    }
}
