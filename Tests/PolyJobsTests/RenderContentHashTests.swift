import PolyCore
import PolyJobs
import XCTest

/// A stopped sequence goes on only while the picture would still be the same.
final class RenderContentHashTests: XCTestCase {
    private func hash(_ change: (inout EnvironmentSettings) -> Void = { _ in }) -> String {
        var scene = Self.scene
        change(&scene.environment)
        return RenderSequenceManifest.computeContentHash(snapshot: scene, cameraID: nil, clipID: nil, settings: scene.renderSettings, startFrame: 0, endFrame: 10)
    }
    private static let scene = DocumentSnapshot.makeDefault()

    func testEveryPartOfTheLookAndTheSkyCounts() {
        let changes: [String: (inout EnvironmentSettings) -> Void] = [
            "tone": { $0.postProcess.toneMapper = ToneMapperMode.allCases.first { $0 != .aces }! },
            "color look": { $0.postProcess.colorLook = .goldenHour }, "glare": { $0.postProcess.anamorphicGlare = 0.3 },
            "color fringes": { $0.postProcess.chromaticAberration = 0.3 }, "grain": { $0.postProcess.filmGrain = 0.3 },
            "sky shown": { $0.hdriVisibleInBackground = true }, "haze": { $0.atmosphere = .goldenMist }
        ]
        for (name, change) in changes { XCTAssertNotEqual(hash(change), hash(), name) }
        XCTAssertEqual(Set(changes.values.map { hash($0) }).count, changes.count)
        let turned = hash { $0.hdriVisibleInBackground = true; $0.hdriRotationDegrees = 90 }
        let blurred = hash { $0.hdriVisibleInBackground = true; $0.hdriBackgroundBlur = 0.9 }
        XCTAssertEqual(Set([turned, blurred, hash { $0.hdriVisibleInBackground = true }]).count, 3)
        XCTAssertEqual(hash(), hash())
    }
}
