import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class PortraitBreezeStorageTests: XCTestCase {
    func testBreezeRequiresPlaybackSupportButUnrelatedPropertiesDont() throws {
        var scene = DocumentSnapshot.makeDefault()
        let body = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        let clip = AnimationClip(name: "Gust")
        scene.clips[clip.id] = clip
        let wind = CustomProperty(objectID: body, key: "studio.portrait.breeze.v1", value: 0)
        for fitted in [false, true] {
            let host = CustomProperty(objectID: body, key: fitted ? "studio.portrait.breezeResponse.v1" : "other", value: 1)
            scene.propertyAnimation = .init(curves: [.init(clipID: clip.id, target: wind.path,
                keys: [.init(tick: 0, value: .scalar(1))])], custom: [wind, host])
            let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).macpoly")
            defer { try? FileManager.default.removeItem(at: url) }
            var manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            let name = "portrait-breeze.v1"
            XCTAssertEqual(manifest.requiredFeatures.contains(name), fitted)
            let opened = try PackageReader().read(at: url)
            XCTAssertEqual(opened.snapshot.propertyAnimation, scene.propertyAnimation)
            if fitted {
                manifest.requiredFeatures.removeAll { $0 == name }
                XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .init()))
            }
        }
    }
}
