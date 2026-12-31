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
        recoverPendingDeletions()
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


    private static func clipFileNames(for round: GolfRound) -> Set<String> {
        var names = Set<String>()
        for clip in round.clips {
            names.insert(clip.fileName)
            if let tracer = clip.tracerFileName { names.insert(tracer) }
            // An export that finished after its round was saved may not be in the metadata.
            names.insert("tracer-\(clip.id.uuidString).mp4")
        }
        return names
    }

    private func managedClipURL(_ name: String) -> URL? {
        guard !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\\") else { return nil }
        return clipsDirectory.appendingPathComponent(name, isDirectory: false)
    }

    private func fileExistsWithoutFollowingLink(_ url: URL) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)) != nil
    }

    /// Deletes saved rounds, or all saved rounds when ids is nil.
    /// Media is staged first so a failed history write can restore the files.
    func deleteHistory(ids: Set<UUID>?, activeRound: GolfRound? = nil) throws -> [GolfRound] {
        try queue.sync {
            guard fileManager.fileExists(atPath: roundsURL.path) else { return [] }
            let rounds = try decoder.decode([GolfRound].self, from: Data(contentsOf: roundsURL))
            let removed = rounds.filter { ids?.contains($0.id) ?? true }
            guard !removed.isEmpty else { return rounds }
            let remaining = rounds.filter { !(ids?.contains($0.id) ?? true) }

            var protected = Set(remaining.flatMap { Self.clipFileNames(for: $0) })
            if let activeRound {
                protected.formUnion(Self.clipFileNames(for: activeRound))
            }
            if fileManager.fileExists(atPath: activeURL.path) {
                let storedActive = try decoder.decode(GolfRound.self, from: Data(contentsOf: activeURL))
                protected.formUnion(Self.clipFileNames(for: storedActive))
            }

            var candidates = Set(removed.flatMap { Self.clipFileNames(for: $0) })
            candidates.subtract(protected)
            let data = try encoder.encode(remaining)
            let trash = directory.appendingPathComponent("pending-deletion", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            var moved: [(original: URL, staged: URL)] = []

            do {
                for name in candidates.sorted() {
                    guard let url = managedClipURL(name) else {
                        throw RoundStoreDeletionError.invalidClipPath
                    }
                    guard fileExistsWithoutFollowingLink(url) else { continue }
                    if moved.isEmpty {
                        try fileManager.createDirectory(at: trash, withIntermediateDirectories: true)
                    }
                    let staged = trash.appendingPathComponent(name)
                    try fileManager.moveItem(at: url, to: staged)
                    moved.append((original: url, staged: staged))
                }
                try data.write(to: roundsURL, options: [.atomic])
            } catch {
                var restoredAll = true
                for item in moved.reversed() {
                    do {
                        try fileManager.moveItem(at: item.staged, to: item.original)
                    } catch {
                        restoredAll = false
                    }
                }
                if restoredAll { try? fileManager.removeItem(at: trash) }
                throw error
            }

            if !moved.isEmpty {
                do {
                    try fileManager.removeItem(at: trash)
                } catch {
                    throw RoundStoreDeletionError.cleanupPending
                }
            }
            return remaining
        }
    }

    /// Remove leftover staged media only after its history deletion was committed.
    private func recoverPendingDeletions() {
        let root = directory.appendingPathComponent("pending-deletion", isDirectory: true)
        guard let batches = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        var referenced = Set<String>()
        do {
            if fileManager.fileExists(atPath: roundsURL.path) {
                let rounds = try decoder.decode([GolfRound].self, from: Data(contentsOf: roundsURL))
                for round in rounds { referenced.formUnion(Self.clipFileNames(for: round)) }
            }
            if fileManager.fileExists(atPath: activeURL.path) {
                let active = try decoder.decode(GolfRound.self, from: Data(contentsOf: activeURL))
                referenced.formUnion(Self.clipFileNames(for: active))
            }
        } catch {
            return
        }
        for batch in batches {
            guard let items = try? fileManager.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil) else { continue }
            for item in items {
                let name = item.lastPathComponent
                if referenced.contains(name), let original = managedClipURL(name) {
                    if !fileExistsWithoutFollowingLink(original) {
                        try? fileManager.moveItem(at: item, to: original)
                    }
                } else {
                    try? fileManager.removeItem(at: item)
                }
            }
            if (try? fileManager.contentsOfDirectory(atPath: batch.path).isEmpty) == true {
                try? fileManager.removeItem(at: batch)
            }
        }
    }

    func removeUnreferencedMedia(_ fileName: String, activeRound: GolfRound?) {
        queue.sync {
            guard let url = managedClipURL(fileName) else { return }
            var referenced = Set<String>()
            do {
                if fileManager.fileExists(atPath: roundsURL.path) {
                    for round in try decoder.decode([GolfRound].self, from: Data(contentsOf: roundsURL)) {
                        referenced.formUnion(Self.clipFileNames(for: round))
                    }
                }
                if fileManager.fileExists(atPath: activeURL.path) {
                    let active = try decoder.decode(GolfRound.self, from: Data(contentsOf: activeURL))
                    referenced.formUnion(Self.clipFileNames(for: active))
                }
            } catch { return }
            if let activeRound { referenced.formUnion(Self.clipFileNames(for: activeRound)) }
            if !referenced.contains(fileName), fileExistsWithoutFollowingLink(url) {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    func retryPendingDeletionCleanup() {
        queue.sync { recoverPendingDeletions() }
    }

    func clipURL(fileName: String) -> URL {
        clipsDirectory.appendingPathComponent(fileName)
    }
}

enum RoundStoreDeletionError: LocalizedError {
    case invalidClipPath
    case cleanupPending

    var errorDescription: String? {
        switch self {
        case .invalidClipPath:
            return "A saved clip has an invalid file name, so the round was not deleted."
        case .cleanupPending:
            return "The rounds were removed, but some clip files could not be deleted. ParBuddy will try again the next time it opens."
        }
    }
}
