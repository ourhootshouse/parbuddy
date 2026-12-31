import CoreTransferable
import Foundation
import UniformTypeIdentifiers

struct MovieFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let ext = ShotClipImport.preferredExtension(for: received.file)
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("parbuddy-import-\(UUID().uuidString).\(ext)")
            try ShotClipImport.copyVideo(from: received.file, to: destination)
            return MovieFile(url: destination)
        }
    }
}
