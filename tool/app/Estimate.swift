import Foundation

/// Seconds of work of this Mac: a closed lid must not count as processing time.
func awake() -> Double { ProcessInfo.processInfo.systemUptime }

/// How long a transcription takes. Measured on a MacBook Air M1: 90 s, 10 min and about 2.5 hours of recording all fit this line.
/// `pace` is how much slower this Mac turned out to be; it is learned from finished runs.
func expectedTime(length: Double, pace: Double) -> Double { pace * (30 + 0.068 * length) }

/// What the window promises. Better to finish earlier than promised: the same Mac is up to a third slower when it is warm or busy.
func promisedTime(length: Double, pace: Double) -> Double { 1.4 * expectedTime(length: length, pace: pace) }

/// A slower run counts at once, a faster one by a quarter: the estimate should rather be too long than too short.
func learnedPace(old: Double?, length: Double, took: Double) -> Double? {
    guard length >= 120, took > 0 else { return nil }   // short ones are mostly loading of models
    let now = min(max(took / expectedTime(length: length, pace: 1), 0.3), 6)
    return old.map { now > $0 ? now : $0 + (now - $0) / 4 } ?? max(now, 1)
}

/// Seconds left. While voices are told apart only the estimate is known; the text stage reports its progress, which is more exact.
func timeLeft(expected: Double?, elapsed: Double, text: (progress: Double, seconds: Double)?) -> Double? {
    if let t = text, t.progress >= 0.05, t.seconds > 1 { return 1.2 * t.seconds / t.progress * (1 - t.progress) }
    guard let e = expected, e > elapsed else { return nil }
    return e - elapsed
}

/// «около 11 мин», rounded up
func roughly(_ seconds: Double) -> String {
    let m = Int((seconds / 60).rounded(.up))
    if seconds < 50 { return L("меньше минуты", "less than a minute") }
    if m <= 1 { return L("около минуты", "about a minute") }
    if m < 60 { return L("около \(m) мин", "about \(m) min") }
    return m % 60 == 0 ? L("около \(m / 60) ч", "about \(m / 60) h") : L("около \(m / 60) ч \(m % 60) мин", "about \(m / 60) h \(m % 60) min")
}

/// «1:02:05» or «12:30»
func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
