import XCTest
@testable import PolyCore

/// The name of a rendered file says what it is, unless a format says more.
final class RenderFileEndingTests: XCTestCase {
    func testTheEndingDecidesWithoutAFormat() throws {
        for (path, format) in [("/a/X.mp4", MovieOutputFormat.mp4H264), ("X.MP4", .mp4H264), ("X.mov", .proRes422), ("X.png", .pngSequence)] {
            XCTAssertEqual(try MovieOutputFormat.chosen(nil, for: path), format, path)
        }
        for path in ["Frames", "Shot.v2", "/a.mp4/Frames", ".mp4", ""] { XCTAssertNil(try MovieOutputFormat.chosen(nil, for: path), path) }
    }

    func testAFormatHasToFitTheEnding() throws {
        for format in MovieOutputFormat.allCases {
            for ending in ["png", "mp4", "mov"] {
                if ending == format.fileExtension {
                    XCTAssertEqual(try MovieOutputFormat.chosen(format, for: "X.\(ending)"), format)
                } else {
                    XCTAssertThrowsError(try MovieOutputFormat.chosen(format, for: "X.\(ending)")) { XCTAssertTrue($0.localizedDescription.contains("ends in .\(ending)"), "\($0)") }
                }
            }
            XCTAssertEqual(try MovieOutputFormat.chosen(format, for: "X"), format)
            XCTAssertEqual(try MovieOutputFormat.chosen(format, for: "Shot.v2"), format)
        }
    }

    func testOtherPictureAndMovieFilesAreRefused() {
        for ending in ["jpg", "exr", "gif", "webm", "avi", "TIFF"] {
            XCTAssertThrowsError(try MovieOutputFormat.chosen(nil, for: "X.\(ending)")) {
                XCTAssertEqual($0 as? FileEndingError, FileEndingError(message: "MacPoly cannot render to a .\(ending.lowercased()) file.", suggestion: "End the file name in .png or .mp4 or .mov."))
            }
            XCTAssertThrowsError(try MovieOutputFormat.chosen(.mp4HEVC, for: "X.\(ending)"))
        }
        XCTAssertThrowsError(try MovieOutputFormat.chosen(nil, for: "X.mp4", among: [.pngSequence]))
        XCTAssertThrowsError(try MovieOutputFormat.chosen(nil, for: "X.png", among: [.mp4H264, .proRes422]))
    }
}
