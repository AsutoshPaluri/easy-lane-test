import AVFoundation

/// Speaks advice over music by ducking it. At most one prompt every 45 s, and the
/// same words at most once every 2 minutes, so the app never nags the driver.
final class Announcer: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var lastSpoken: Date?
    private var lastByText: [String: Date] = [:]
    var enabled = true

    override init() {
        super.init()
        synthesizer.delegate = self
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt,
                                                         options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    func say(_ text: String, now: Date = Date()) {
        guard enabled else { return }
        if let lastSpoken, now.timeIntervalSince(lastSpoken) < 45 { return }
        if let previous = lastByText[text], now.timeIntervalSince(previous) < 120 { return }
        lastSpoken = now
        lastByText[text] = now
        try? AVAudioSession.sharedInstance().setActive(true)
        synthesizer.speak(AVSpeechUtterance(string: text))
    }

    // Un-duck the driver's music once the prompt ends.
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
