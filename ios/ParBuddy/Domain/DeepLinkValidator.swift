import Foundation

enum DeepLinkValidator {
    static let allowedScheme = "parbuddy"

    /// Production Meta AI callbacks arrive as the HTTPS Universal Link registered with Meta.
    static let universalLinkHost = "parbuddy.ourhootshouse.workers.dev"
    static let universalLinkPathPrefix = "/mwdat/"

    /// Meta AI callbacks must either use the ParBuddy custom scheme (Developer Mode)
    /// or the registered HTTPS Universal Link, and include `metaWearablesAction`.
    static func isValidMetaCallback(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let items = components.queryItems ?? []
        guard items.contains(where: { $0.name == "metaWearablesAction" && !($0.value ?? "").isEmpty }) else { return false }

        guard let scheme = url.scheme?.lowercased() else { return false }
        if scheme == allowedScheme { return true }
        if scheme == "https",
           components.host?.lowercased() == universalLinkHost,
           components.path.hasPrefix(universalLinkPathPrefix) {
            return true
        }
        return false
    }
}
