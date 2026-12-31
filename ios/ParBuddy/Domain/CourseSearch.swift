import Foundation

enum CourseSearch {
    static let emptyHint = "No courses matched — try Overpeck, Mosholu, or Van Cortlandt"
    static let remoteDebounceNanoseconds: UInt64 = 180_000_000
    static let featuredCourseId = "demo-overpeck"

    static func normalized(_ query: String) -> String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    static func matches(_ course: CourseSummary, query: String) -> Bool {
        let q = normalized(query)
        if q.isEmpty { return true }
        if course.name.lowercased().contains(q) { return true }
        if (course.city ?? "").lowercased().contains(q) { return true }
        return false
    }

    static func filter(_ courses: [CourseSummary], query: String) -> [CourseSummary] {
        courses.filter { matches($0, query: query) }
    }

    static func merge(bundled: [CourseSummary], remote: [CourseSummary]) -> [CourseSummary] {
        var seen = Set<String>()
        return (bundled + remote).filter { seen.insert($0.id).inserted }
    }

    static func visibleResults(
        bundled: [CourseSummary],
        remote: [CourseSummary],
        query: String
    ) -> [CourseSummary] {
        merge(bundled: filter(bundled, query: query), remote: filter(remote, query: query))
    }
}

@MainActor
final class CourseSearchController: ObservableObject {
    @Published var query = ""
    @Published private(set) var results: [CourseSummary] = []
    @Published private(set) var isLoading = false
    @Published private(set) var remoteFailed = false

    private let api: CourseAPI
    private var bundledCatalog: [CourseSummary] = []
    private var remoteCatalog: [CourseSummary] = []
    private var searchTask: Task<Void, Never>?

    init(api: CourseAPI = CourseAPI()) {
        self.api = api
        bundledCatalog = CourseSearch.merge(
            bundled: api.bundledSummaries(matching: ""),
            remote: api.offlineStore.listSummaries(matching: "")
        )
        results = bundledCatalog
    }

    var showEmptyState: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && results.isEmpty && !isLoading
    }

    func cardInfo(for summary: CourseSummary) -> CourseCardInfo {
        if let detail = api.bundledCourse(id: summary.id) ?? api.offlineStore.load(id: summary.id) {
            return CourseCardInfo(
                summary: summary,
                par: detail.totalPar,
                teeCount: detail.tees.count,
                offlineReady: true
            )
        }
        return CourseCardInfo(
            summary: summary,
            par: nil,
            teeCount: 0,
            offlineReady: summary.source.lowercased() == "demo" || api.offlineStore.isDownloaded(id: summary.id)
        )
    }

    func featuredCourse() -> CourseDetail? {
        api.bundledCourse(id: CourseSearch.featuredCourseId) ?? api.bundledCourse(id: bundledCatalog.first?.id ?? "")
    }

    func queryChanged(_ newValue: String) {
        query = newValue
        applyLocalFilter()
        scheduleRemoteSearch()
    }

    func submit() async {
        searchTask?.cancel()
        applyLocalFilter()
        await runRemoteSearch(for: query)
    }

    func bootstrap() async {
        bundledCatalog = CourseSearch.merge(
            bundled: api.bundledSummaries(matching: ""),
            remote: api.offlineStore.listSummaries(matching: "")
        )
        applyLocalFilter()
        await runRemoteSearch(for: query)
    }

    private func applyLocalFilter() {
        results = CourseSearch.visibleResults(
            bundled: bundledCatalog,
            remote: remoteCatalog,
            query: query
        )
    }

    private func scheduleRemoteSearch() {
        searchTask?.cancel()
        let pending = query
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: CourseSearch.remoteDebounceNanoseconds)
            guard let self, !Task.isCancelled else { return }
            await self.runRemoteSearch(for: pending)
        }
    }

    private func runRemoteSearch(for pending: String) async {
        isLoading = true
        remoteFailed = false
        let remote = await api.remoteSearch(query: pending)
        guard pending == query else { return }
        if remote.isEmpty, !pending.isEmpty {
            // Keep bundled matches visible even if the Worker returns nothing.
            remoteFailed = false
        }
        remoteCatalog = remote
        applyLocalFilter()
        isLoading = false
    }
}
