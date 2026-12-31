import Foundation
import UniformTypeIdentifiers

enum ShotClipImportError: LocalizedError {
    case missingRound
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .missingRound:
            return "Start a round before saving a swing clip."
        case .copyFailed:
            return "Could not copy that swing video into this round."
        }
    }
}

enum ShotClipImport {
    static let allowedExtensions: Set<String> = ["mp4", "mov", "m4v"]

    static func preferredExtension(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if allowedExtensions.contains(ext) { return ext }
        if let type = UTType(filenameExtension: ext), type.conforms(to: .mpeg4Movie) {
            return "mp4"
        }
        return "mov"
    }

    static func destinationFileName(hole: Int, source: URL, id: UUID = UUID()) -> String {
        "h\(hole)-\(id.uuidString).\(preferredExtension(for: source))"
    }

    static func copyVideo(from source: URL, to destination: URL, fileManager: FileManager = .default) throws {
        let accessed = source.startAccessingSecurityScopedResource()
        defer {
            if accessed { source.stopAccessingSecurityScopedResource() }
        }
        try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw ShotClipImportError.copyFailed
        }
        guard fileManager.fileExists(atPath: destination.path) else {
            throw ShotClipImportError.copyFailed
        }
    }
}
