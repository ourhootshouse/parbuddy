import Foundation

enum CourseAPIError: LocalizedError {
    case badResponse
    var errorDescription: String? { "Could not load that course." }
}

struct CourseAPI {
    var baseURL: URL
    var offlineStore: OfflineCourseStore

    init(
        baseURL: URL = CourseAPI.defaultBaseURL,
        offlineStore: OfflineCourseStore = .shared
    ) {
        self.baseURL = baseURL
        self.offlineStore = offlineStore
    }

    static var defaultBaseURL: URL {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "ParBuddyAPIBase") as? String,
           let url = URL(string: raw), !raw.isEmpty {
            return url
        }
        return URL(string: "https://parbuddy.ourhootshouse.workers.dev")!
    }

    func search(query: String) async -> [CourseSummary] {
        let bundled = bundledSummaries(matching: query)
        let downloaded = offlineStore.listSummaries(matching: query)
        let remote = await remoteSearch(query: query)
        return CourseSearch.merge(bundled: CourseSearch.merge(bundled: bundled, remote: downloaded), remote: remote)
    }

    func remoteSearch(query: String) async -> [CourseSummary] {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/courses"), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            components?.queryItems = [URLQueryItem(name: "q", value: query)]
        }
        guard let url = components?.url else { return [] }
        do {
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                return (try? JSONDecoder().decode(SearchResponse.self, from: data))?.courses ?? []
            }
        } catch {
            Task { @MainActor in
                PairingDiagnostics.shared.log("Network error: GET /v1/courses failed: \(error.localizedDescription)")
            }
            return []
        }
        return []
    }

    func course(id: String) async throws -> CourseDetail {
        if let local = bundledCourse(id: id) { return local }
        do {
            let fresh = try await fetchFreshCourse(id: id)
            if offlineStore.isDownloaded(id: id) {
                _ = try? offlineStore.save(fresh)
            }
            return fresh
        } catch {
            if let cached = offlineStore.load(id: id) {
                return cached
            }
            throw error
        }
    }

    func fetchFreshCourse(id: String) async throws -> CourseDetail {
        if let local = bundledCourse(id: id) { return local }
        let url = baseURL.appendingPathComponent("v1/courses/\(id)")
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? -1
            Task { @MainActor in
                PairingDiagnostics.shared.log("Network error: GET /v1/courses/\(id) returned HTTP \(code)")
            }
            throw CourseAPIError.badResponse
        }
        return try JSONDecoder().decode(CourseResponse.self, from: data).course.normalizedTees()
    }

    func bundledSummaries(matching query: String) -> [CourseSummary] {
        let summaries = bundledCourses().map {
            CourseSummary(
                id: $0.id,
                name: $0.name,
                city: $0.city,
                location: $0.location,
                source: $0.source,
                holeCount: $0.holes.count
            )
        }
        return CourseSearch.filter(summaries, query: query)
    }

    func bundledCourse(id: String) -> CourseDetail? {
        bundledCourses().first(where: { $0.id == id })?.normalizedTees()
    }

    private func bundledCourses() -> [CourseDetail] {
        guard let url = Bundle.main.url(forResource: "demo-courses", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let bundle = try? JSONDecoder().decode(CourseBundle.self, from: data) else {
            return []
        }
        return bundle.courses
    }
}

private struct SearchResponse: Codable {
    var courses: [CourseSummary]
}

private struct CourseResponse: Codable {
    var course: CourseDetail
}
