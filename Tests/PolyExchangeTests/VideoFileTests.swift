import PolyExchange
import XCTest

final class VideoFileTests: XCTestCase {
    func testAFileThatIsNoVideoIsRefused() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data("not a video".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            _ = try await VideoFile.people(in: url)
            XCTFail("A text file was read as a video.")
        } catch {}
    }
}
