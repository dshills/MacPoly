import XCTest
import PolyCore
@testable import PolyEvaluation

final class PortraitComplexionTests: XCTestCase {
    func testSkinLightLiftsCheekShadowWithoutFlatteningFineDetailOrRecoloringLips() throws {
        let width = 2304
        func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }
        var atlas = [UInt8](repeating: 144, count: width * 2048 * 4)
        // An artificial patch of shade, a freckle, lip pigment and an atlas margin.
        for y in 800..<980 {
            for x in 1550..<1740 {
                let i = offset(x, y)
                for c in 0..<3 { atlas[i+c] = 112 }
            }
        }
        let cheek = offset(1640, 900), freckle = cheek + 4
        let lip = offset(1152, 1069), margin = offset(70, 70)
        for c in 0..<3 {
            atlas[freckle+c] = 73
            atlas[lip+c] = [172, 80, 98][c]
            atlas[margin+c] = 44
        }
        let result = try PortraitSkinLight.correct(atlas)
        for c in 0..<3 {
            XCTAssertGreaterThan(result[cheek+c], 134)
            XCTAssertLessThan(result[cheek+c], 150)
            XCTAssertEqual(Double(result[freckle+c]) / Double(result[cheek+c]), 73.0 / 112, accuracy: 0.01)
        }
        for i in [lip, margin] {
            XCTAssertEqual(result[i...i+3], atlas[i...i+3])
        }
        XCTAssertEqual(result[cheek+3], atlas[cheek+3])
    }

    func testDetailPreservesOrbitalContrastWithoutPaintingShadowsOntoFlatSkin() throws {
        let width = 2304
        func pixel(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }
        var source = [UInt8](repeating: 152, count: width * 2048 * 4)
        // A fold under one eye, an otherwise uniform opposite eye, and a broad
        // cheek shadow with a single freckle. Keep the alpha channel independent.
        for y in 626..<659 {
            for x in 1380..<1560 {
                for c in 0..<3 { source[pixel(x,y)+c] = 119 }
            }
        }
        for y in 834..<1050 {
            for x in 1540..<1770 {
                for c in 0..<3 { source[pixel(x,y)+c] = 112 }
            }
        }
        let cheek = pixel(1660, 940), freckle = cheek+4, lid = pixel(1470,642)
        for c in 0..<3 { source[freckle+c] = 80 }
        let detail = try PortraitSkinLight.correct(source, mode: .detail)
        let even = try PortraitSkinLight.correct(source, mode: .even)
        XCTAssertEqual(try PortraitSkinLight.correct(source, mode: .source), source)
        XCTAssertEqual(detail[pixel(834,642)], 152)
        XCTAssertGreaterThan(detail[cheek], 133)
        XCTAssertLessThan(detail[lid], even[lid])
        XCTAssertLessThanOrEqual(detail[lid], 119)
        XCTAssertEqual(Double(detail[freckle]) / Double(detail[cheek]), 80.0/112, accuracy: 0.01)
        XCTAssertEqual(detail[lid+3], source[lid+3])
        XCTAssertEqual(detail[pixel(24,720)], source[pixel(24,720)])
    }

    func testSoftLidsReducesThePaintedFoldWithoutRemovingFrecklesOrChangingOtherFeatures() throws {
        func pixel(_ x: Int, _ y: Int) -> Int { 4 * (2304 * y + x) }
        var source = [UInt8](repeating: 152, count: 2304 * 2048 * 4)
        for y in 626..<659 {
            for x in 1380..<1560 {
                for c in 0..<3 { source[pixel(x, y)+c] = 96 }
            }
        }
        let lid = pixel(1470, 642), speck = lid + 4
        source[lid+3] = 21
        for c in 0..<3 {
            source[speck+c] = 68
            source[pixel(1152, 670)+c] = 80
            source[pixel(1470, 431)+c] = 72
            source[pixel(1152, 1080)+c] = 99
        }
        let detail = try PortraitSkinLight.correct(source, mode: .detail)
        let soft = try PortraitSkinLight.correct(source, mode: .softLids)
        for c in 0..<3 {
            XCTAssertGreaterThan(Int(soft[lid+c]), Int(detail[lid+c]) + 15)
            XCTAssertLessThan(soft[lid+c], 145)
            XCTAssertEqual(Int(soft[lid+c]) - Int(soft[speck+c]),
                           Int(detail[lid+c]) - Int(detail[speck+c]), accuracy: 1)
        }
        XCTAssertEqual(soft[lid+3], 21)
        XCTAssertEqual(soft[pixel(834, 642)], 152)
        for i in [pixel(1152, 670), pixel(1470, 431), pixel(1152, 1080), pixel(1620, 972)] {
            XCTAssertEqual(soft[i...i+3], detail[i...i+3])
        }
    }

    func testFilmChangesOnlyPreviewToneMappingAndEdgeSmoothing() throws {
        var (scene, head, body, _) = try portraitFitFixture()
        scene.environment.postProcess.vignetteIntensity = 0.2
        let original = scene.semanticHash()
        let preview = try StudioPortraitFilm.preview(in: scene, portrait: head)
        var expected = scene
        expected.environment.postProcess.toneMapper = .agx
        expected.environment.postProcess.fxaaEnabled = true
        XCTAssertEqual(preview.semanticHash(), expected.semanticHash())
        XCTAssertNotEqual(preview.semanticHash(), original)
        XCTAssertEqual(try StudioPortraitFilm.preview(in: preview, portrait: head).semanticHash(), expected.semanticHash())
        XCTAssertThrowsError(try StudioPortraitFilm.preview(in: scene, portrait: body))
        XCTAssertEqual(scene.semanticHash(), original)
    }

    func testFilmOnRenamedStandaloneStudyKeepsCustomGradeAndDoesNotNeedARig() throws {
        var scene = fixture()
        var data = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        data.skinBinding = nil
        scene.objects[head]?.kind = .mesh(data)
        scene.objects[head]?.name = "In progress"
        scene.objects[head]?.parentID = nil
        scene.objects.removeValue(forKey: body)
        scene.objectOrder = [head]
        scene.environment.postProcess.vignetteIntensity = 0.32
        let original = scene.semanticHash()
        XCTAssertNil(PortraitProportions(in: scene, portrait: head))
        let film = try StudioPortraitFilm.preview(in: scene, portrait: head)
        var expected = scene
        expected.environment.postProcess.toneMapper = .agx
        expected.environment.postProcess.fxaaEnabled = true
        XCTAssertEqual(film.semanticHash(), expected.semanticHash())
        XCTAssertEqual(scene.semanticHash(), original)
        data.shapeKeys.removeAll { $0.name == "Lid opening" }
        scene.objects[head]?.kind = .mesh(data)
        scene.objects[head]?.name = "Head II"
        XCTAssertThrowsError(try StudioPortraitFilm.preview(in: scene, portrait: head))
    }

    func testTraceDefaultsPreserveArtistGradeAndUseNativeTransport() throws {
        var scene = fixture()
        scene.environment.postProcess = PostProcessSettings()
        XCTAssertEqual(StudioPortraitFilm.initialPreview(in: scene, supportsTracing: true), .traced)
        XCTAssertEqual(StudioPortraitFilm.initialPreview(in: scene, supportsTracing: false), .film)
        scene.environment.postProcess.vignetteIntensity = 0.17
        XCTAssertEqual(StudioPortraitFilm.initialPreview(in: scene, supportsTracing: true), .scene)
        XCTAssertEqual(StudioPortraitFilm.initialPreview(in: scene, supportsTracing: false), .scene)
        let settings = StudioPortraitFilm.traceSettings
        XCTAssertEqual(settings.samplesPerPixel, 8)
        XCTAssertEqual(settings.maxBounces, 4)
        XCTAssertTrue(settings.enableDenoiser)
        XCTAssertEqual(settings.motionBlurShutter, 0)
        XCTAssertFalse(settings.enableAOVExport)
    }

    private let head = ObjectID(), body = ObjectID()
    private let faceID = MaterialID(), bodyID = MaterialID()

    // The complete study signature on a small stand-in mesh. No reference portraits are required.
    private func fixture() -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Study")
        let signed = [
            "Skull depth", "Crown", "Temple width", "Cheek plane", "Jaw width", "Chin projection",
            "Chin breadth", "Lower face length", "Nose projection", "Bridge arch", "Alar width",
            "Brow ridge", "Eye spacing", "Eye size", "Lid opening", "Eye tilt", "Orbital depth",
            "Mouth width", "Lip fullness", "Nasal length", "Malar volume", "Neck width", "Photo contours"
        ]
        let refinements = [
            "Brow contour", "Orbital shape", "Cheeks and folds", "Alar structure", "Lip contour",
            "Jaw and pinna", "Profile relief", "Nose planes", "Ear anatomy", "Lid softness",
            "Nostril rims", "Inner ear folds", "Cheekbone arc", "Midface volume", "Mouth surround",
            "Lip anatomy", "Dental character", "Skin transitions", "Skin relief", "Lower lid roll",
            "Cheek compression lines", "Helix span"
        ]
        let mesh = MeshHandle.cube(), torso = MeshHandle.cube()
        let skin = MeshSkinBinding(skeletonID: SkeletonID())
        var keys = signed.map { ShapeKey(name: $0, weight: -0.25, range: -1...1) }
        keys += refinements.map { ShapeKey(name: $0, weight: 0.75, vertexDeltas: [1: [0, 0, -0.0003]]) }
        let blink = ShapeKey(name: "Blink")
        keys.append(blink)
        let image = ImageResource(name: "Map", format: .png, width: 1, height: 1, encodedBytes: Data([0]))
        scene.images[image.id] = image
        var face = MaterialResource(id: faceID, name: "Face", normalScale: 0.82,
                                    baseColorTexture: .init(imageID: image.id), normalTexture: .init(imageID: image.id))
        face.skinProfile = .standard
        scene.materials[faceID] = face
        scene.materials[bodyID] = MaterialResource(id: bodyID, name: "Neck", roughnessFactor: 0.99)
        let eye = MaterialResource(name: "Eye")
        scene.materials[eye.id] = eye
        let data = MeshObjectData(meshID: mesh.meshID, materialSlots: [faceID, eye.id], skinBinding: skin, shapeKeys: keys)
        scene.meshes[mesh.meshID] = mesh
        scene.meshes[torso.meshID] = torso
        scene.objects[head] = SceneObject(id: head, name: "Study", collectionID: scene.rootCollectionID,
                                         parentID: body, kind: .mesh(data))
        scene.objects[body] = SceneObject(id: body, name: "Body", collectionID: scene.rootCollectionID,
                                         kind: .mesh(.init(meshID: torso.meshID, materialSlots: [bodyID], skinBinding: skin)))
        scene.objects[body]?.figure = FigureShape(CharacterBody(.realistic))
        scene.objectOrder = [body, head]
        let clip = AnimationClip(name: "Blink", fps: 24, endFrame: 24, tracks: [
            .init(target: .shapeKeyWeight(head, blink.id), keyframes: [.init(tick: 0, value: .scalar(1))])
        ])
        scene.clips[clip.id] = clip
        scene.propertyAnimation = .init(custom: [.init(objectID: head, key: "Artist", value: 0.2)])
        return scene
    }

    func testAttachedPortraitRestoresSculptColorsAndMotionWithoutDrift() throws {
        let original = fixture(), history = TransactionHistory(initialSnapshot: original)
        let base = try XCTUnwrap(PortraitComplexion(in: original, portrait: head))
        XCTAssertEqual(base.age, 0)
        XCTAssertEqual(base.skinTone, 0)
        var edit = base
        edit.age = 1
        edit.skinTone = -0.9
        let command = try edit.command(in: original, portrait: head)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let result = history.currentSnapshot
        XCTAssertEqual(PortraitComplexion(in: result, portrait: head), edit)
        let age = try XCTUnwrap(result.objects[head]?.kind.meshData?.shapeKeys.last)
        XCTAssertTrue(PortraitComplexion.isManaged(age.id, on: head))
        XCTAssertFalse(age.vertexDeltas.isEmpty)
        XCTAssertEqual(age.weight, 1)
        XCTAssertEqual(result.clips, original.clips)
        XCTAssertEqual(result.images, original.images)
        XCTAssertEqual(result.materials.filter { ![faceID, bodyID].contains($0.key) },
                       original.materials.filter { ![faceID, bodyID].contains($0.key) })
        XCTAssertEqual(result.materials[bodyID]?.baseColorFactor, result.materials[faceID]?.baseColorFactor)
        XCTAssertLessThan(try XCTUnwrap(result.materials[bodyID]?.baseColorFactor.x), 0.5)
        XCTAssertGreaterThan(try XCTUnwrap(result.materials[faceID]?.normalScale), 0.82)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), original.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), result.semanticHash())
        edit.age = -0.62
        edit.skinTone = 0.5
        let next = try edit.command(in: result, portrait: head)
        XCTAssertTrue(history.commit(command: next).isCommitted)
        let back = try base.command(in: history.currentSnapshot, portrait: head)
        XCTAssertTrue(history.commit(command: back).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), original.semanticHash())
    }

    func testComposesWithMaterialFinishAndIndependentWeightsInEitherOrder() throws {
        let source = fixture()
        func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        var finish = try XCTUnwrap(source.materials[faceID])
        finish.skinProfile?.detail = 1.36
        finish.roughnessFactor = 0.38
        let key = try XCTUnwrap(source.objects[head]?.kind.meshData?.shapeKeys.first)
        let sculpt = DocumentCommand.setShapeKeyWeight(objectID: head, shapeKeyID: key.id, weight: 0.27)
        let first = DocumentCommand.updateMaterial(material: finish)
        let base = try apply(first, to: source)
        var edit = try XCTUnwrap(PortraitComplexion(in: base, portrait: head))
        edit.age = 0.7
        let aging = try edit.command(in: base, portrait: head)
        let older = try apply(.batch(commands: [first, sculpt, aging], label: "Portrait"), to: source)
        XCTAssertEqual(older.materials[faceID]?.skinProfile, finish.skinProfile)
        XCTAssertEqual(older.materials[faceID]?.roughnessFactor, 0.38)
        XCTAssertEqual(older.objects[head]?.kind.meshData?.shapeKeys.first?.weight, 0.27)
        edit.skinTone = 0.9
        let staged = try apply(edit.command(in: older, portrait: head), to: older)
        let direct = try apply(.batch(commands: [sculpt, edit.command(in: base, portrait: head)], label: "Portrait"), to: base)
        XCTAssertEqual(staged.semanticHash(), direct.semanticHash())
    }

    func testRefusesSharedLockedDrivenAndEditedAgeShapes() throws {
        let source = fixture()
        var edit = try XCTUnwrap(PortraitComplexion(in: source, portrait: head))
        edit.age = .infinity
        XCTAssertThrowsError(try edit.command(in: source, portrait: head))
        edit.age = 0.6
        edit.skinTone = 1
        var scene = source
        scene.objects[body]?.locked = true
        XCTAssertThrowsError(try edit.command(in: scene, portrait: head))
        scene = source
        var mesh = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        mesh.materialSlots.append(bodyID)
        scene.objects[head]?.kind = .mesh(mesh)
        XCTAssertThrowsError(try edit.command(in: scene, portrait: head))
        scene = source
        scene.propertyAnimation?.drivers = [.init(target: .init(faceID.rawValue, .baseRed), expression: "0.1", variables: [:])]
        XCTAssertThrowsError(try edit.command(in: scene, portrait: head))
        let command = try edit.command(in: source, portrait: head)
        scene = try DocumentReducer.apply(command: command, to: source, selection: .init()).get().snapshot
        mesh = try XCTUnwrap(scene.objects[head]?.kind.meshData)
        mesh.shapeKeys[mesh.shapeKeys.count - 1].vertexDeltas = [1: [0, 0, 0.004]]
        scene.objects[head]?.kind = .mesh(mesh)
        edit.age = 0
        XCTAssertThrowsError(try edit.command(in: scene, portrait: head))
    }
}
