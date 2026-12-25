#if DEBUG
import AppKit
import PolyCore
import PolyMetal
import PolyStorage

/// The same moments in every look, so that they can be compared.
extension InterfacePicture {
    static var beautiful: [InterfacePicture] {
        var pictures: [InterfacePicture] = []
        for look in StageLook.allCases {
            for appearance in [StudioAppearance.dark, .light] { pictures += moments(look, appearance) }
        }
        // The same cabin under every sky, and what choosing a sunset did before skies had a stage.
        func cabin(_ name: String, _ prepare: @escaping @MainActor (DocumentEditorState) -> Void) -> InterfacePicture {
            moment(.goldenHour, .dark, "cabin-\(name)", scene: { logCabin() }) { state in
                state.frameNewScene(margin: 0.02)
                prepare(state)
            }
        }
        pictures.append(cabin("none") { _ in })
        pictures.append(cabin("sunset-before") { state in
            var next = state.snapshot.environment
            next.preset = .sunset
            _ = state.commit(.updateEnvironment(next))
            state.shadingMode = .materialPreview
            state.reevaluateScene()
        })
        for preset in EnvironmentPreset.allCases {
            for (ending, shading) in [("", ShadingMode.materialPreview), ("-lit", .sceneLit)] {
                pictures.append(cabin(preset.rawValue + ending) { state in
                    var next = state.snapshot.environment
                    next.choose(preset)
                    _ = state.commit(state.snapshot.settingEnvironment(next))
                    guard ending == "-lit" else { return }
                    state.shadingMode = shading
                    state.reevaluateScene()
                })
            }
        }
        return pictures
    }

    /// A small log cabin with a porch light's worth of detail, made of basic shapes like an agent's first draft.
    private static func logCabin() -> DocumentSnapshot {
        shapes("Cabin") { paint, add in
            let wood = paint("Logs", SIMD3(0.36, 0.19, 0.09), 0.75), dark = paint("Roof", SIMD3(0.13, 0.09, 0.08), 0.8)
            let stone = paint("Stone", SIMD3(0.36, 0.35, 0.33), 0.9), glass = paint("Window", SIMD3(0.10, 0.13, 0.16), 0.08)
            let leaf = paint("Pine", SIMD3(0.05, 0.14, 0.07), 0.85)
            add("Base", .cube(size: SIMD3(4.4, 0.3, 3.4)), stone, SIMD3(0, 0.15, 0), .zero)
            for row in 0..<8 {
                let y = 0.43 + Double(row) * 0.25
                for side in [-1.0, 1] {
                    add("Log", .cylinder(radius: 0.13, height: 4.2, segments: 20), wood, SIMD3(0, y, side * 1.4), SIMD3(0, 0, 90))
                    add("Log", .cylinder(radius: 0.13, height: 3.2, segments: 20), wood, SIMD3(side * 1.85, y, 0), SIMD3(90, 0, 0))
                }
            }
            for side in [-1.0, 1] { add("Roof", .cube(size: SIMD3(4.8, 0.12, 2.3)), dark, SIMD3(0, 2.98, side * 0.92), SIMD3(side * 35, 0, 0)) }
            for (row, width) in [2.4, 1.7, 1.0, 0.4].enumerated() {
                for side in [-1.0, 1] {
                    add("Gable", .cylinder(radius: 0.13, height: width, segments: 20), wood, SIMD3(side * 1.85, 2.43 + Double(row) * 0.24, 0), SIMD3(90, 0, 0))
                }
            }
            add("Door", .cube(size: SIMD3(0.8, 1.6, 0.1)), dark, SIMD3(0.6, 1.1, 1.54), .zero)
            add("Window", .cube(size: SIMD3(0.8, 0.7, 0.1)), glass, SIMD3(-0.9, 1.4, 1.54), .zero)
            add("Chimney", .cube(size: SIMD3(0.55, 3.8, 0.55)), stone, SIMD3(-1.2, 1.9, -1.2), .zero)
            for (x, z, size) in [(-4.2, -1.6, 1.0), (3.9, -2.2, 1.25), (4.6, 0.9, 0.75)] {
                add("Trunk", .cylinder(radius: 0.12 * size, height: 0.8 * size, segments: 16), wood, SIMD3(x, 0.4 * size, z), .zero)
                for level in 0..<3 {
                    let step = Double(level)
                    add("Pine", .cone(radiusBottom: (1 - 0.24 * step) * size, radiusTop: 0, height: 1.3 * size, segments: 24), leaf,
                        SIMD3(x, (1.2 + 0.75 * step) * size, z), .zero)
                }
            }
        }
    }

    private typealias Paint = (_ name: String, _ color: SIMD3<Double>, _ roughness: Double) -> MaterialID
    private typealias Add = (_ name: String, _ kind: PrimitiveKind, _ material: MaterialID, _ at: SIMD3<Double>, _ turn: SIMD3<Double>) -> Void

    /// Dark things and a thin wire, the hardest test for a canvas that is no longer bright.
    private static func darkThings() -> DocumentSnapshot {
        shapes("Dark Things") { paint, add in
            let rubber = paint("Rubber", SIMD3(0.012, 0.012, 0.013), 0.85), ink = paint("Ink", SIMD3(0.02, 0.04, 0.10), 0.35), moss = paint("Moss", SIMD3(0.03, 0.05, 0.025), 0.9)
            add("Tire", .torus(majorRadius: 0.8, minorRadius: 0.28, majorSegments: 64, minorSegments: 32), rubber, SIMD3(-1.6, 1.08, 0), SIMD3(90, 0, 0))
            add("Ink Ball", .uvSphere(radius: 0.8, segments: 64, rings: 32), ink, SIMD3(0.5, 0.8, 0), .zero)
            add("Moss Block", .cube(size: SIMD3(1, 1.4, 1)), moss, SIMD3(2.3, 0.7, 0), SIMD3(0, 25, 0))
            add("Wire", .cylinder(radius: 0.008, height: 5.4, segments: 12), rubber, SIMD3(0.3, 2.2, 0), SIMD3(0, 0, 90))
        }
    }

    /// The usual new project with these shapes instead of its own.
    private static func shapes(_ name: String, _ fill: (Paint, Add) -> Void) -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault(name: name)
        for object in scene.objects.values where object.kind.meshData != nil { scene.objects[object.id] = nil }
        scene.objectOrder.removeAll { scene.objects[$0] == nil }
        scene.collections[scene.rootCollectionID]?.objectIDs.removeAll { scene.objects[$0] == nil }
        scene.meshes = [:]
        scene.meshNames = [:]
        scene.materials = [:]
        func paint(_ name: String, _ color: SIMD3<Double>, _ roughness: Double) -> MaterialID {
            var material = MaterialResource(name: name)
            material.baseColorFactor = SIMD4(color, 1)
            material.roughnessFactor = roughness
            scene.materials[material.id] = material
            return material.id
        }
        func add(_ name: String, _ kind: PrimitiveKind, _ material: MaterialID, _ at: SIMD3<Double>, _ turn: SIMD3<Double>) {
            let id = MeshID()
            guard let mesh = try? kind.makeMesh(id: id) else { return }
            let object = SceneObject(name: name, collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
                                     transform: Transform(translation: at, rotation: .fromEulerXYZDegrees(turn), scale: SIMD3(1, 1, 1)),
                                     kind: .mesh(MeshObjectData(meshID: id, materialSlots: [material])))
            scene.meshes[id] = mesh
            scene.meshNames[id] = name
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        fill(paint, add)
        return scene
    }

    private static func moment(_ look: StageLook, _ appearance: StudioAppearance, _ moment: String, scene: @escaping @MainActor () throws -> DocumentSnapshot,
                               _ prepare: @escaping @MainActor (DocumentEditorState) -> Void) -> InterfacePicture {
            var picture = InterfacePicture("beauty-\(look.rawValue)-\(moment)-\(appearance.rawValue)", appearance: appearance, settle: 1500) { controller in
                BeautifulView.shared.look = look
                BeautifulView.shared.plainCanvas = moment.hasSuffix("-old") ? 1 : 0.42
                let state = controller.macPolyDocument.editorState
                state.startBeautiful()
                prepare(state)
                func canvases(_ view: NSView) -> [ViewportMTKView] {
                    ((view as? ViewportMTKView).map { [$0] } ?? []) + view.subviews.flatMap(canvases)
                }
                InterfaceSnapshots.isReady = { [weak controller] in
                    let shown = controller?.window?.contentView.map(canvases) ?? []
                    return !shown.isEmpty && shown.allSatisfy { canvas in
                        canvas.renderer.isSettled || canvas.renderer.currentPacket.map { !canvas.renderer.showsStage(for: $0) } == true
                    }
                }
            }
            picture.scene = scene
            return picture
    }

    private static func moments(_ look: StageLook, _ appearance: StudioAppearance) -> [InterfacePicture] {
        func picture(_ name: String, scene: @escaping @MainActor () throws -> DocumentSnapshot,
                     _ prepare: @escaping @MainActor (DocumentEditorState) -> Void) -> InterfacePicture {
            moment(look, appearance, name, scene: scene, prepare)
        }
        return [
            picture("start", scene: { try StarterScene.make(look: look) }) { $0.frameNewScene(margin: 0.12) },
            picture("open", scene: { try openedModel() }) { $0.frameNewScene(margin: 0.06) },
            picture("new", scene: { newObject() }) { state in
                state.frameNewScene()
                guard let torus = state.snapshot.objects.values.first(where: { $0.name == "Torus" }) else { return }
                state.setSelectionDirectly(SelectionState(selectedObjectIDs: [torus.id], activeObjectID: torus.id))
            },
            picture("edit", scene: { try StarterScene.make(look: look) }) { state in
                state.frameNewScene(margin: 0.12)
                guard let block = state.snapshot.objects.values.first(where: { $0.name == "Block" }) else { return }
                state.setSelectionDirectly(SelectionState(selectedObjectIDs: [block.id], activeObjectID: block.id))
                state.setInteractionMode(.edit)
                state.setComponentDomain(.face)
            },
            // The hardest colors for an orange selection.
            picture("edges", scene: { try StarterScene.make(look: look) }) { state in
                select(state, "Ring", .edge) { mesh in Set(mesh.edges.enumerated().filter { $0.offset % 9 == 0 }.map(\.element.id)) }
            },
            picture("faces", scene: { try StarterScene.make(look: look) }) { state in
                select(state, "Plinth", .face) { mesh in Set(mesh.faces.filter { $0.cornerCount > 4 }.map(\.id)).union(mesh.faces.prefix(6).map(\.id)) }
            },
            // A sculpt with detail levels: the fill and its outline lie on the round surface, not on the cage.
            picture("sculptfaces", scene: { try detailedSculpt() }) { state in
                select(state, "Ball", .face) { mesh in Set(mesh.faces.prefix(3).map(\.id)) }
            },
            picture("below", scene: { try StarterScene.make(look: look) }) { state in
                state.frameNewScene(margin: 0.12)
                state.editorCamera.pitch = -0.30
                state.reevaluateScene()
            },
            picture("added", scene: { try StarterScene.make(look: look) }) { state in
                // The finish follows the object's identity. A fixed one looks the same in every picture.
                _ = state.commit(.addPrimitive(kind: state.fitting(.cube()), materialID: nil, objectID: ObjectID(rawValue: UUID(uuidString: "5B0A7C1E-3D52-4F0B-9A61-2C7E8D4F1A36")!)))
                state.setSelectionDirectly(SelectionState())
                state.frameNewScene(margin: 0.12)
            },
            picture("lit", scene: { try example("Windmill") }) { $0.frameNewScene(margin: 0.06) },
            // A lamp of the artist's own ends the stage. Edges must stay smooth without it.
            picture("ownlight", scene: { try StarterScene.make(look: look).withLamp() }) { state in
                state.frameNewScene(margin: 0.12)
                state.shadingMode = .sceneLit
                state.reevaluateScene()
            },
        ] + ["", "-old"].map { canvas in
            picture("dark" + canvas, scene: { darkThings() }) { state in
                state.frameNewScene(margin: 0.06)
                state.shadingMode = .sceneLit
                state.reevaluateScene()
            }
        } + ["", "-old"].flatMap { canvas in
            [("plain", "Windmill"), ("plainrobot", "ArticulatedRobot")].map { moment, name in
                picture(moment + canvas, scene: { try example(name) }) { state in
                    state.frameNewScene(margin: 0.06)
                    state.toggleBeautifulView()
                    guard let first = state.snapshot.objectOrder.first(where: { state.snapshot.objects[$0]?.kind.meshData != nil }) else { return }
                    state.setSelectionDirectly(SelectionState(selectedObjectIDs: [first], activeObjectID: first))
                }
            }
        }
    }

    private static func select(_ state: DocumentEditorState, _ name: String, _ domain: ComponentDomain, _ parts: (MeshHandle) -> Set<UInt64>) {
        state.frameNewScene(margin: 0.12)
        guard let object = state.snapshot.objects.values.first(where: { $0.name == name }),
              let id = object.kind.meshData?.meshID, let mesh = state.snapshot.meshes[id] else { return }
        state.setSelectionDirectly(SelectionState(selectedObjectIDs: [object.id], activeObjectID: object.id))
        state.setInteractionMode(.edit)
        state.setComponentDomain(domain)
        var selection = state.selection
        if domain == .edge { selection.selectedEdgeIDs = parts(mesh) } else { selection.selectedFaceIDs = parts(mesh) }
        state.setSelectionDirectly(selection)
    }

    private static func example(_ name: String) throws -> DocumentSnapshot {
        let root = ProcessInfo.processInfo.environment["MACPOLY_SNAPSHOT_EXAMPLES"] ?? "Examples"
        return try PackageReader().read(at: URL(fileURLWithPath: root).appendingPathComponent("\(name).macpoly"), recoveryAvailable: false).snapshot
    }

    private static func detailedSculpt() throws -> DocumentSnapshot {
        var scene = shapes("Sculpt") { paint, add in add("Ball", .cube(size: SIMD3(2, 2, 2)), paint("Clay", SIMD3(0.42, 0.24, 0.16), 0.7), SIMD3(0, 1, 0), .zero) }
        for (id, mesh) in scene.meshes { scene.sculpts[id] = try MultiresSculpt(cage: mesh, levels: 3) }
        return scene
    }

    /// The robot example on its own, without its laboratory and lights, like a model someone else made.
    private static func openedModel() throws -> DocumentSnapshot {
        var scene = try example("ArticulatedRobot")
        let extra = Set(scene.objects.values.filter { !$0.name.hasPrefix("MacPolyBot") }.map(\.id))
        for id in extra { scene.objects[id] = nil }
        scene.objectOrder.removeAll { extra.contains($0) }
        for id in Array(scene.collections.keys) { scene.collections[id]?.objectIDs.removeAll { extra.contains($0) } }
        scene.environment = EnvironmentSettings()
        scene.renderSettings.activeCameraID = nil
        scene.name = "Robot"
        return scene
    }

    /// One shape without a material, as the Add panel makes it, selected.
    private static func newObject() -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        let mesh = MeshID()
        for object in scene.objects.values where object.kind.meshData != nil {
            scene.objects[object.id]?.kind = .mesh(MeshObjectData(meshID: mesh, materialSlots: [nil]))
            scene.objects[object.id]?.transform.translation.y = 0.19
            scene.objects[object.id]?.name = "Torus"
        }
        scene.meshes = [mesh: .torus(id: mesh, majorRadius: 0.62, minorRadius: 0.19, majorSegments: 96, minorSegments: 32)]
        scene.meshNames = [mesh: "Torus"]
        return scene
    }
}

private extension DocumentSnapshot {
    func withLamp() -> DocumentSnapshot {
        var scene = self
        let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, childOrder: scene.objectOrder.count,
                               transform: Transform(translation: SIMD3(-2, 3, 2)), kind: .light(LightData(kind: .point, intensity: 60)))
        scene.objects[lamp.id] = lamp
        scene.objectOrder.append(lamp.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(lamp.id)
        return scene
    }
}
#endif
