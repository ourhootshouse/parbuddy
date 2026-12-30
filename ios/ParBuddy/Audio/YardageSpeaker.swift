import AVFoundation
import Foundation

@MainActor
final class YardageSpeaker {
    private let synth = AVSpeechSynthesizer()

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.stopSpeaking(at: .immediate)
        synth.speak(utterance)
    }

    func speakYardage(hole: Int, par: Int, center: Int?, toPar: String, unit: DistanceUnit = .yards) {
        let unitWord = unit == .meters ? "meters" : "yards"
        let yards = center.map { "\($0) \(unitWord) to the center" } ?? "yardage unavailable"
        speak("Hole \(hole), par \(par). \(yards). Score \(toPar).")
    }
}
