import Foundation

enum DeepLinkValidator {
    static let allowedScheme = "parbuddy"

    /// Meta AI callbacks must use the ParBuddy scheme and include `metaWearablesAction`.
    static func isValidMetaCallback(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == allowedScheme else { return false }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let items = components.queryItems ?? []
        return items.contains(where: { $0.name == "metaWearablesAction" && !($0.value ?? "").isEmpty })
    }
}
