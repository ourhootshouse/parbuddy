import Foundation

struct OfflineCourseRecord: Codable, Equatable, Sendable, Identifiable {
    var id: String { course.id }
    var course: CourseDetail
    var downloadedAt: Date
    var sizeBytes: Int
    var version: Int
    /// Bunker and water geometry saved with the course so hazard and layup yardages work with no signal.
    var hazards: [CourseHazard]?

    init(course: CourseDetail, downloadedAt: Date = Date(), sizeBytes: Int = 0, version: Int = 1, hazards: [CourseHazard]? = nil) {
        self.course = course
        self.downloadedAt = downloadedAt
        self.sizeBytes = sizeBytes
        self.version = version
        self.hazards = hazards
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    var summary: CourseSummary {
        CourseSummary(
            id: course.id,
            name: course.name,
            city: course.city,
            location: course.location,
            source: course.source,
            holeCount: course.holes.count
        )
    }
}

final class OfflineCourseStore: @unchecked Sendable {
    static let shared = OfflineCourseStore.applicationSupport()

    private let directory: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let queue = DispatchQueue(label: "parbuddy.offlinecoursestore")

    init(directory: URL, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    static func applicationSupport() -> OfflineCourseStore {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return OfflineCourseStore(directory: root.appendingPathComponent("ParBuddy/offline-courses", isDirectory: true))
    }

    @discardableResult
    func save(_ course: CourseDetail, downloadedAt: Date = Date()) throws -> OfflineCourseRecord {
        try queue.sync {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = fileURL(for: course.id)
            // Keep hazards saved earlier for this course when only the geometry is refreshed.
            let existingHazards: [CourseHazard]? = {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return (try? decoder.decode(OfflineCourseRecord.self, from: data))?.hazards
            }()
            var record = OfflineCourseRecord(course: course, downloadedAt: downloadedAt, sizeBytes: 0, version: 1, hazards: existingHazards)
            var finalData = try encoder.encode(record)
            for _ in 0..<3 {
                if record.sizeBytes == finalData.count { break }
                record.sizeBytes = finalData.count
                finalData = try encoder.encode(record)
            }
            try finalData.write(to: url, options: [.atomic])
            return record
        }
    }

    /// Saves hazard geometry alongside an already downloaded course. No-op if the course isn't downloaded.
    func saveHazards(_ hazards: [CourseHazard], courseId: String) {
        queue.sync {
            let url = fileURL(for: courseId)
            guard let data = try? Data(contentsOf: url),
                  var record = try? decoder.decode(OfflineCourseRecord.self, from: data) else { return }
            record.hazards = hazards
            for _ in 0..<3 {
                guard let encoded = try? encoder.encode(record) else { return }
                if record.sizeBytes == encoded.count {
                    try? encoded.write(to: url, options: [.atomic])
                    return
                }
                record.sizeBytes = encoded.count
            }
        }
    }

    func loadHazards(courseId: String) -> [CourseHazard]? {
        guard let hazards = record(id: courseId)?.hazards, !hazards.isEmpty else { return nil }
        return hazards
    }

    func load(id: String) -> CourseDetail? {
        record(id: id)?.course
    }

    func record(id: String) -> OfflineCourseRecord? {
        queue.sync {
            let url = fileURL(for: id)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(OfflineCourseRecord.self, from: data)
        }
    }

    func isDownloaded(id: String) -> Bool {
        queue.sync {
            fileManager.fileExists(atPath: fileURL(for: id).path)
        }
    }

    func listRecords() -> [OfflineCourseRecord] {
        queue.sync {
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return [] }
            let records = files
                .filter { $0.pathExtension == "json" }
                .compactMap { url -> OfflineCourseRecord? in
                    guard let data = try? Data(contentsOf: url) else { return nil }
                    return try? decoder.decode(OfflineCourseRecord.self, from: data)
                }
            return records.sorted { $0.downloadedAt > $1.downloadedAt }
        }
    }

    func listSummaries(matching query: String = "") -> [CourseSummary] {
        let summaries = listRecords().map(\.summary)
        return CourseSearch.filter(summaries, query: query)
    }

    func delete(id: String) throws {
        try queue.sync {
            let url = fileURL(for: id)
            if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
    }

    func deleteAll() throws {
        try queue.sync {
            guard let files = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { return }
            for file in files where file.pathExtension == "json" {
                try fileManager.removeItem(at: file)
            }
        }
    }

    func totalSizeBytes() -> Int {
        listRecords().reduce(0) { $0 + $1.sizeBytes }
    }

    private func fileURL(for id: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let sanitized = id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let safeName = String(sanitized)
        return directory.appendingPathComponent("\(safeName).json", isDirectory: false)
    }
}

@MainActor
final class OfflineCourseManager: ObservableObject {
    static let shared = OfflineCourseManager()

    @Published private(set) var records: [OfflineCourseRecord] = []
    @Published private(set) var downloadingIds: Set<String> = []
    @Published var lastError: String?

    private let store: OfflineCourseStore

    init(store: OfflineCourseStore = .shared) {
        self.store = store
        refresh()
    }

    func refresh() {
        records = store.listRecords()
    }

    func isDownloaded(_ courseId: String) -> Bool {
        records.contains(where: { $0.id == courseId }) || store.isDownloaded(id: courseId)
    }

    func record(for courseId: String) -> OfflineCourseRecord? {
        records.first(where: { $0.id == courseId }) ?? store.record(id: courseId)
    }

    var totalSizeBytes: Int {
        records.reduce(0) { $0 + $1.sizeBytes }
    }

    var formattedTotalSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalSizeBytes), countStyle: .file)
    }

    func cacheCourse(_ course: CourseDetail) {
        do {
            _ = try store.save(course)
            refresh()
        } catch {
            lastError = "Could not save offline copy: \(error.localizedDescription)"
        }
        Task { await self.cacheHazards(for: course) }
    }

    /// Fetches bunker/water geometry for a downloaded course and stores it locally.
    func cacheHazards(for course: CourseDetail, api: SmartConditionsAPI = SmartConditionsAPI()) async {
        guard store.isDownloaded(id: course.id) else { return }
        let fetched = await api.fetchHazards(near: course.location, radiusMeters: 1200)
        let hazards = fetched.isEmpty ? HazardMath.demoHazards(for: course) : fetched
        guard !hazards.isEmpty else { return }
        store.saveHazards(hazards, courseId: course.id)
        refresh()
    }

    func download(courseId: String, api: CourseAPI = CourseAPI()) async {
        guard !downloadingIds.contains(courseId) else { return }
        downloadingIds.insert(courseId)
        lastError = nil
        defer { downloadingIds.remove(courseId) }

        do {
            let detail = try await api.fetchFreshCourse(id: courseId)
            _ = try store.save(detail)
            refresh()
        } catch {
            lastError = "Could not download course for offline use."
        }
    }

    func delete(courseId: String) {
        do {
            try store.delete(id: courseId)
            refresh()
        } catch {
            lastError = "Could not remove offline course."
        }
    }

    func deleteAll() {
        do {
            try store.deleteAll()
            refresh()
        } catch {
            lastError = "Could not clear offline courses."
        }
    }
}
