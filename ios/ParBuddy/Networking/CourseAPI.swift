import Foundation

enum CourseAPIError: LocalizedError {
    case badResponse
    var errorDescription: String? { "Could not load that course." }
}

struct CourseAPI {
    var baseURL: URL

    init(baseURL: URL = CourseAPI.defaultBaseURL) {
        self.baseURL = baseURL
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
        var remote: [CourseSummary] = []
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/courses"), resolvingAgainstBaseURL: false)
        if !query.isEmpty {
            components?.queryItems = [URLQueryItem(name: "q", value: query)]
        }
        if let url = components?.url {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                    remote = (try? JSONDecoder().decode(SearchResponse.self, from: data))?.courses ?? []
                }
            } catch {
                remote = []
            }
        }
        var seen = Set<String>()
        return (bundled + remote).filter { seen.insert($0.id).inserted }
    }

    func course(id: String) async throws -> CourseDetail {
        if let local = bundledCourse(id: id) { return local }
        let url = baseURL.appendingPathComponent("v1/courses/\(id)")
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CourseAPIError.badResponse
        }
        return try JSONDecoder().decode(CourseResponse.self, from: data).course
    }

    func bundledSummaries(matching query: String) -> [CourseSummary] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return bundledCourses()
            .filter { q.isEmpty || $0.name.lowercased().contains(q) || ($0.city ?? "").lowercased().contains(q) }
            .map {
                CourseSummary(
                    id: $0.id,
                    name: $0.name,
                    city: $0.city,
                    location: $0.location,
                    source: $0.source,
                    holeCount: $0.holes.count
                )
            }
    }

    func bundledCourse(id: String) -> CourseDetail? {
        bundledCourses().first(where: { $0.id == id })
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
