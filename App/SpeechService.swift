import AVFoundation
import Foundation

/// Gesprochene Ansagen. Nutzt eine hochwertige deutsche Stimme und duckt andere Audioquellen
/// (Musik, Podcasts) nur kurz. Erkennt AirPods und andere Kopfhörer.
@MainActor
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private lazy var voice: AVSpeechSynthesisVoice? = {
        let german = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "de-DE" }
        return german.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "de-DE")
    }()
    private var lastText: String?
    private var lastSpokenAt = Date.distantPast

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Sind gerade Kopfhörer (AirPods, Bluetooth, kabelgebunden) oder CarPlay verbunden?
    static var headphonesConnected: Bool {
        let types: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones, .carAudio, .airPlay]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { types.contains($0.portType) }
    }

    /// Name des verbundenen Kopfhörers („AirPods Pro von …“).
    static var headphoneName: String? {
        let types: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .headphones]
        return AVAudioSession.sharedInstance().currentRoute.outputs.first { types.contains($0.portType) }?.portName
    }

    var isSpeaking: Bool { synthesizer.isSpeaking }

    func speak(_ text: String, urgent: Bool = false) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // Gleiche Ansage nicht direkt wiederholen.
        if clean == lastText, Date().timeIntervalSince(lastSpokenAt) < 20 { return }
        lastText = clean
        lastSpokenAt = .now

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
        } catch {
            DebugLogger.shared.log("Speech session error: \(error.localizedDescription)")
        }
        if urgent, synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .word) }

        let utterance = AVSpeechUtterance(string: clean)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        utterance.prefersAssistiveTechnologySettings = true
        utterance.preUtteranceDelay = 0.05
        utterance.postUtteranceDelay = 0.1
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        deactivate()
    }

    private func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if !self.synthesizer.isSpeaking { self.deactivate() }
        }
    }
}

/// Deutsche Entfernungsangaben für Ansagen und Anzeigen.
enum DistanceText {
    static func short(_ meters: Double) -> String {
        if meters < 1_000 {
            let rounded = meters < 100 ? (meters / 5).rounded() * 5 : (meters / 10).rounded() * 10
            return "\(Int(max(5, rounded))) m"
        }
        let km = meters / 1_000
        return km < 10 ? String(format: "%.1f km", km).replacingOccurrences(of: ".", with: ",") : "\(Int(km.rounded())) km"
    }

    static func spoken(_ meters: Double) -> String {
        if meters < 1_000 {
            let rounded = meters < 100 ? (meters / 10).rounded() * 10 : (meters / 50).rounded() * 50
            return "\(Int(max(10, rounded))) Metern"
        }
        let km = meters / 1_000
        return String(format: "%.1f Kilometern", km).replacingOccurrences(of: ".", with: ",")
    }
}
