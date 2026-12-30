import AVFoundation
import XCTest
@testable import ParBuddy

final class ShotTracerExportTests: XCTestCase {
    func testExportTracedVideoWritesPlayableClip() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let source = dir.appendingPathComponent("source.mp4")
        let output = dir.appendingPathComponent("traced.mp4")
        try await SyntheticClipFactory.writeDemoClip(to: source, seconds: 1.2)
        let sourceDuration = try await AVURLAsset(url: source).load(.duration).seconds
        XCTAssertGreaterThan(sourceDuration, 0.8)

        let arc = ShotTracerMath.arcFromManualSeeds(
            launch: TracePoint(x: 0.15, y: 0.75, t: 0),
            apex: TracePoint(x: 0.50, y: 0.28, t: 0.5),
            landing: TracePoint(x: 0.85, y: 0.72, t: 1)
        )
        try await ShotTracerProcessor.exportTracedVideo(source: source, arc: arc, to: output)

        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        let asset = AVURLAsset(url: output)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, sourceDuration * 0.7)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertFalse(tracks.isEmpty)
        let attrs = try FileManager.default.attributesOfItem(atPath: output.path)
        let size = attrs[.size] as? NSNumber
        XCTAssertGreaterThan(size?.intValue ?? 0, 1000)
    }
}
