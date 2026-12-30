import Foundation

final class RoundStore: @unchecked Sendable {
    private let directory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let queue = DispatchQueue(label: "parbuddy.roundstore")

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: clipsDirectory, withIntermediateDirectories: true)
    }

    static func applicationSupport() -> RoundStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return RoundStore(directory: root.appendingPathComponent("ParBuddy", isDirectory: true))
    }

    var clipsDirectory: URL {
        directory.appendingPathComponent("clips", isDirectory: true)
    }

    private var roundsURL: URL { directory.appendingPathComponent("rounds.json") }
    private var activeURL: URL { directory.appendingPathComponent("active-round.json") }

    func loadRounds() -> [GolfRound] {
        queue.sync {
            guard let data = try? Data(contentsOf: roundsURL) else { return [] }
            return (try? decoder.decode([GolfRound].self, from: data)) ?? []
        }
    }

    func loadActiveRound() -> GolfRound? {
        queue.sync {
            guard let data = try? Data(contentsOf: activeURL) else { return nil }
            return try? decoder.decode(GolfRound.self, from: data)
        }
    }

    func saveActiveRound(_ round: GolfRound?) {
        queue.sync {
            if let round {
                if let data = try? encoder.encode(round) {
                    try? data.write(to: activeURL, options: [.atomic])
                }
            } else {
                try? fileManager.removeItem(at: activeURL)
            }
        }
    }

    func saveRounds(_ rounds: [GolfRound]) {
        queue.sync {
            if let data = try? encoder.encode(rounds) {
                try? data.write(to: roundsURL, options: [.atomic])
            }
        }
    }

    func upsertHistory(_ round: GolfRound) {
        var rounds = loadRounds().filter { $0.id != round.id }
        rounds.insert(round, at: 0)
        saveRounds(rounds)
    }

    func clipURL(fileName: String) -> URL {
        clipsDirectory.appendingPathComponent(fileName)
    }
}
