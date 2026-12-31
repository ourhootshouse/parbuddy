import Foundation

enum RelativeScoreTerm: String, Equatable, Sendable {
    case holeInOne
    case albatross
    case eagle
    case birdie
    case par
    case bogey
    case doubleBogey
    case tripleBogey

    func strokes(forPar par: Int) -> Int {
        switch self {
        case .holeInOne: return 1
        case .albatross: return max(1, par - 3)
        case .eagle: return max(1, par - 2)
        case .birdie: return max(1, par - 1)
        case .par: return par
        case .bogey: return par + 1
        case .doubleBogey: return par + 2
        case .tripleBogey: return par + 3
        }
    }

    var spokenLabel: String {
        switch self {
        case .holeInOne: return "hole in one"
        case .albatross: return "albatross"
        case .eagle: return "eagle"
        case .birdie: return "birdie"
        case .par: return "par"
        case .bogey: return "bogey"
        case .doubleBogey: return "double bogey"
        case .tripleBogey: return "triple bogey"
        }
    }
}

enum VoiceCommand: Equatable, Sendable {
    case logScore(Int)
    case logRelativeScore(RelativeScoreTerm)
    case logPutts(Int)
    case logFairway(FairwayResult)
    case logGir(GirResult)
    case nextHole
    case previousHole
    case speakYardage
    case markShot(club: String)
    case recordClip
    case undo
}

struct WakePhraseMatch: Equatable, Sendable {
    var triggered: Bool
    var remainder: String
}

enum WakePhraseDetector {
    /// Common speech-to-text variants of "ParBuddy"
    private static let wakePatterns: [String] = [
        "hey parbuddy",
        "hey par buddy",
        "hey bar buddy",
        "ok parbuddy",
        "ok par buddy",
        "parbuddy",
        "par buddy",
        "par body",
        "bar buddy",
        "part buddy",
    ]

    static func detect(in transcript: String) -> WakePhraseMatch {
        let normalized = VoiceCommandParser.normalize(transcript)
        for pattern in wakePatterns {
            if let range = normalized.range(of: pattern) {
                let tail = String(normalized[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return WakePhraseMatch(triggered: true, remainder: tail)
            }
        }
        return WakePhraseMatch(triggered: false, remainder: normalized)
    }
}

enum VoiceCommandParser {
    static func normalize(_ raw: String) -> String {
        let lowered = raw.lowercased()
        let allowed = lowered.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch.isWhitespace || ch == "'" {
                return ch
            }
            return " "
        }
        return String(allowed)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Parses a spoken transcript into a VoiceCommand.
    /// If requireWakePhrase is true, returns nil unless "ParBuddy" (or a close phonetic match) was spoken.
    static func parse(_ rawTranscript: String, requireWakePhrase: Bool = false) -> VoiceCommand? {
        let wake = WakePhraseDetector.detect(in: rawTranscript)
        if requireWakePhrase && !wake.triggered {
            return nil
        }
        let text = wake.remainder
        guard !text.isEmpty else { return nil }

        // 1. Undo
        if matchesAny(text, ["undo", "undo that", "undo last", "cancel that", "scratch that", "take that back"]) {
            return .undo
        }

        // 2. Record POV clip
        if matchesAny(text, [
            "record", "record clip", "record shot", "record swing", "record video",
            "start recording", "film this", "film my swing", "capture shot", "pov clip",
        ]) || text.hasPrefix("record ") {
            return .recordClip
        }

        // 3. Yardage query
        if text.contains("yardage") || text.contains("distance") || text.contains("how far")
            || text.contains("yards to") || text.contains("read yardage") || text.contains("speak yardage") {
            return .speakYardage
        }

        // 4. Hole navigation
        if text.contains("next hole") || text.contains("advance hole") || text == "next" {
            return .nextHole
        }
        if text.contains("previous hole") || text.contains("last hole") || text.contains("prior hole")
            || text.contains("go back a hole") || text.contains("back a hole") {
            return .previousHole
        }

        // 5. Mark shot with club
        if let club = parseMarkShotClub(from: text) {
            return .markShot(club: club)
        }

        // 6. Putts (check before generic score numbers so "two putts" isn't parsed as score 2)
        if text.contains("putt") {
            if let putts = extractNumber(from: text), (0...6).contains(putts) {
                return .logPutts(putts)
            }
            if text.contains("no putt") || text.contains("chip in") || text.contains("holed out") {
                return .logPutts(0)
            }
        }

        // 7. Fairway
        if text.contains("fairway") || text.contains("missed left") || text.contains("missed right")
            || text.contains("miss left") || text.contains("miss right") {
            if text.contains("left") {
                return .logFairway(.left)
            }
            if text.contains("right") {
                return .logFairway(.right)
            }
            if text.contains("hit") || text.contains("in regulation") || text.contains("yes") {
                return .logFairway(.hit)
            }
        }

        // 8. Green in regulation (GIR)
        if text.contains("green") || text.contains("gir") {
            if text.contains("miss") || text.contains("no") || text.contains("off") {
                return .logGir(.miss)
            }
            if text.contains("hit") || text.contains("on") || text.contains("regulation") || text.contains("yes") {
                return .logGir(.hit)
            }
        }

        // 9. Relative score terms ("I made par", "birdie", "double bogey", "hole in one")
        if let relative = parseRelativeScore(from: text) {
            return .logRelativeScore(relative)
        }

        // 10. Numeric score ("log a five", "score 4", "put me down for a 6", "i got a 5")
        let scoreTriggers = ["log", "score", "made", "got", "shot", "put me down", "record a", "write down", "carded", "mark a"]
        if scoreTriggers.contains(where: { text.contains($0) }) || isStandaloneScorePhrase(text) {
            if let value = extractNumber(from: text), (1...15).contains(value) {
                return .logScore(value)
            }
        }

        return nil
    }

    private static func matchesAny(_ text: String, _ phrases: [String]) -> Bool {
        phrases.contains { text == $0 }
    }

    private static func isStandaloneScorePhrase(_ text: String) -> Bool {
        let tokens = text.split(separator: " ")
        return tokens.count <= 2 && extractNumber(from: text) != nil
    }

    private static func parseRelativeScore(from text: String) -> RelativeScoreTerm? {
        if text.contains("hole in one") || text.contains("ace") { return .holeInOne }
        if text.contains("albatross") || text.contains("double eagle") { return .albatross }
        if text.contains("eagle") { return .eagle }
        if text.contains("birdie") || text.contains("birdy") { return .birdie }
        if text.contains("triple bogey") || text.contains("triple") { return .tripleBogey }
        if text.contains("double bogey") || text.contains("double") { return .doubleBogey }
        if text.contains("bogey") || text.contains("bogie") { return .bogey }
        // Avoid matching "parbuddy" or "par 4"
        let words = Set(text.split(separator: " ").map(String.init))
        if words.contains("par") && !text.contains("par 3") && !text.contains("par 4") && !text.contains("par 5") {
            return .par
        }
        return nil
    }

    private static func parseMarkShotClub(from text: String) -> String? {
        let triggers = ["mark shot", "mark my shot", "tag shot", "hit my", "hit a", "hitting", "using my", "using a", "shot with"]
        guard triggers.contains(where: { text.contains($0) }) else { return nil }
        return normalizeClubName(in: text)
    }

    static func normalizeClubName(in text: String) -> String? {
        let lowered = normalize(text)
        if lowered.contains("driver") { return "Driver" }
        if lowered.contains("pitching wedge") || hasToken(lowered, "pw") { return "PW" }
        if lowered.contains("gap wedge") || lowered.contains("approach wedge") || hasToken(lowered, "gw") || hasToken(lowered, "aw") { return "GW" }
        if lowered.contains("sand wedge") || hasToken(lowered, "sw") { return "SW" }
        if lowered.contains("lob wedge") || hasToken(lowered, "lw") { return "LW" }
        if lowered.contains("putter") { return "Putter" }

        let numberMap: [(String, String)] = [
            ("nine", "9"), ("9", "9"),
            ("eight", "8"), ("8", "8"),
            ("seven", "7"), ("7", "7"),
            ("six", "6"), ("6", "6"),
            ("five", "5"), ("5", "5"),
            ("four", "4"), ("4", "4"),
            ("three", "3"), ("3", "3"),
            ("two", "2"), ("2", "2"),
        ]

        if lowered.contains("wood") {
            for (word, digit) in numberMap where lowered.contains("\(word) wood") {
                return "\(digit)W"
            }
            return "3W"
        }
        if lowered.contains("hybrid") || lowered.contains("rescue") {
            for (word, digit) in numberMap where lowered.contains("\(word) hybrid") || lowered.contains("\(word)h") {
                return "\(digit)H"
            }
            return "Hybrid"
        }
        if lowered.contains("iron") {
            for (word, digit) in numberMap where lowered.contains("\(word) iron") {
                return "\(digit)i"
            }
        }
        for (_, digit) in numberMap {
            if hasToken(lowered, "\(digit)i") { return "\(digit)i" }
            if hasToken(lowered, "\(digit)w") { return "\(digit)W" }
            if hasToken(lowered, "\(digit)h") { return "\(digit)H" }
        }
        for deg in ["48", "50", "52", "54", "56", "58", "60", "62"] where lowered.contains(deg) {
            return "\(deg)°"
        }
        return nil
    }

    private static func hasToken(_ text: String, _ token: String) -> Bool {
        text.split(separator: " ").contains { $0 == token }
    }

    static func extractNumber(from text: String) -> Int? {
        let tokens = text.split(separator: " ").map(String.init)
        for token in tokens {
            if let num = Int(token) {
                return num
            }
        }
        let strictWords: [String: Int] = [
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4,
            "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
            "ten": 10, "eleven": 11, "twelve": 12,
        ]
        for token in tokens {
            if let val = strictWords[token] {
                return val
            }
        }
        for (idx, token) in tokens.enumerated() {
            if (token == "to" || token == "too"), idx + 1 < tokens.count, tokens[idx + 1].hasPrefix("putt") {
                return 2
            }
            if token == "for", idx > 0, tokens[idx - 1] == "a" {
                return 4
            }
        }
        return nil
    }
}
