import Foundation

struct YardagePhrase: Equatable {
    enum Position: Equatable {
        case live
        case offCourse
        case gpsUnavailable
    }

    struct Hazard: Equatable {
        var kind: String
        var side: String?
        var distance: Int
    }

    var hole: Int
    var par: Int
    var center: Int?
    var front: Int? = nil
    var back: Int? = nil
    var toPar: String? = nil
    var unit: DistanceUnit = .yards
    var position: Position = .live
    var isStale: Bool = false
    var playsLike: Int? = nil
    var hazard: Hazard? = nil

    func text() -> String {
        var sentences = ["Hole \(Self.number(hole)), par \(Self.number(par))."]
        let unitName: (Int) -> String = { value in
            let name = unit == .meters ? "meter" : "yard"
            return value == 1 ? name : name + "s"
        }

        guard let center, center >= 0 else {
            sentences.append(position == .live
                ? "I don't have your yardage yet."
                : "I don't have a distance for this hole yet.")
            if let score = Self.score(toPar) { sentences.append(score) }
            return sentences.joined(separator: " ")
        }

        if position == .live && isStale {
            sentences.append("The GPS signal is weak right now. Try again in a moment.")
            if let score = Self.score(toPar) { sentences.append(score) }
            return sentences.joined(separator: " ")
        }

        switch position {
        case .live:
            break
        case .offCourse:
            sentences.append("Here's a preview from the tee.")
        case .gpsUnavailable:
            sentences.append("GPS isn't available, so here's a preview from the tee.")
        }

        var distances = "\(Self.number(center)) \(unitName(center)) to the middle"
        if let front, front >= 0 { distances += ", \(Self.number(front)) front" }
        if let back, back >= 0 { distances += ", \(Self.number(back)) back" }
        sentences.append(Self.capitalizedFirst(distances) + ".")

        if position == .live {
            if let playsLike, playsLike >= 0, abs(playsLike - center) >= 3 {
                sentences.append("It plays like \(Self.number(playsLike)).")
            } else if let hazard, hazard.distance > 0, hazard.distance <= max(center, 1) {
                let side = hazard.side.map { " on the \($0)" } ?? ""
                sentences.append("Watch for \(hazard.kind)\(side), \(Self.number(hazard.distance)) \(unitName(hazard.distance)) ahead.")
            }
        }

        if let score = Self.score(toPar) { sentences.append(score) }
        return sentences.joined(separator: " ")
    }

    static func score(_ value: String?) -> String? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.uppercased() == "E" || raw.lowercased() == "even" { return "You're even." }
        let normalized = raw.replacingOccurrences(of: "−", with: "-")
        guard let score = Int(normalized) else { return nil }
        if score == 0 { return "You're even." }
        return score > 0
            ? "You're \(number(score)) over par."
            : "You're \(number(-score)) under par."
    }

    // The speech synthesizer reads standalone numbers as natural cardinal numbers.
    static func number(_ value: Int) -> String {
        String(value)
    }

    private static func capitalizedFirst(_ s: String) -> String {
        s.prefix(1).uppercased() + s.dropFirst()
    }
}
