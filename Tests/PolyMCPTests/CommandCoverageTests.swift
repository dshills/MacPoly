import XCTest
import PolyCore
@testable import PolyMCP

/// Everything a person can change in a project should be open to scripts and agents.
///
/// A new kind of edit does not compile here until `Edit.init` names it and `Edit.reach` says how to get to it.
/// Add a shared command in `ScriptingAPI`. `.missing` is a debt, and the number of those may only go down.
/// A feature that adds neither a kind of edit nor an action below goes unnoticed here, so look at new panels as well.
final class CommandCoverageTests: XCTestCase {
    enum Reach {
        /// Scripts and agents both have it, through a command of `ScriptingAPI`.
        case shared(String)
        /// Agents have it through this tool, and scripts through `scene.tools`. It has no shared command yet.
        case toolOnly(String)
        /// Neither has it yet.
        case missing
        /// Nothing a person does by itself.
        case inside(String)
    }

    enum Edit: String, CaseIterable {
        case addGeometry, reviseGeometry, convertGeometry, addObject, addPrimitive, renameObject, deleteObjects, duplicateObjects, setTransform, setIsolation
        case transformObjects, reparentObject, setOrigin, applyObjectTransform, makeMeshUnique, setVisibility, setRenderIncluded, setLocked
        case createCollection, moveObjectToCollection, arrangeScene, setSceneLayout, setTextBlocks, setReferencePictures, setDrawing, setShaderAOVs, setFilmColor
        case setCalibratedLighting, setRealisticSurfaces, setCompositeGraph, setPropertyAnimation, setTracking, setGroom, reparentCollection, renameCollection
        case setCollectionFlags, setDisplayUnit, createMaterial, updateMaterial, renameMaterial, duplicateMaterial, deleteMaterial, assignMaterial
        case addImage, relinkImage, paintTiles, applyMaterialTexture, removeUnusedResources, setImageLinks, addModifier, updateModifier
        case reorderModifier, duplicateModifier, removeModifier, applyModifiersThrough, setMultires, replaceMesh, updateCamera, updateLight
        case updateEnvironment, setSequenceTimeline, updateRenderSettings, setActiveCamera, createClip, setAction, deleteClip, updateClipRange
        case insertKeyframe, deleteKeyframes, moveKeyframes, scaleKeyframes, updateKeyframeTangents, addConstraint, updateConstraint
        case removeConstraint, setGameAsset, setSurfaceWear, setObjectPhysics, setScenePhysics, setPhysicsResult, applyTrackEasing, setMotionKeys
        case setTrackExtrapolation, createSkeleton, updateSkeleton, deleteSkeleton, bindMeshToSkeleton, removeBones, poseJoint, setIKConstraint
        case removeIKConstraint, addShapeKey, setShapeKeyWeight, removeShapeKey, setGeometryGraph, setShaderGraph, setMaterialNodes, selectObjects
        case setShapeKeys, setFaceControls, setBlinking, applyLibrary, setPaintLayers, setMeshCaches, setAssets, editCurves, setMarkers, setVolume, setVolumeBake, setVertexGroups, setHairStyle, setGarment, setStrap, setFigure, setRuffle
        case setParticles, setForceField, shatter, setShatterStrength, setShatterMass
        case changeAttachments
        case requireRevision, batch

        init(_ command: DocumentCommand) {
            self = switch command {
            case .applyLibrary: .applyLibrary
            case .setPaintLayers: .setPaintLayers
            case .setAssets: .setAssets
            case .setMeshCaches: .setMeshCaches
            case .setVolume: .setVolume
            case .setParticles: .setParticles
            case .setForceField: .setForceField
            case .shatter: .shatter
            case .setShatterStrength: .setShatterStrength
            case .setShatterMass: .setShatterMass
            case .setVolumeBake: .setVolumeBake
            case .editCurves: .editCurves
            case .setMarkers: .setMarkers
            case .setVertexGroups: .setVertexGroups
            case .addGeometry: .addGeometry
            case .reviseGeometry: .reviseGeometry
            case .convertGeometry: .convertGeometry
            case .addObject: .addObject
            case .addPrimitive: .addPrimitive
            case .renameObject: .renameObject
            case .deleteObjects: .deleteObjects
            case .duplicateObjects: .duplicateObjects
            case .setTransform: .setTransform
            case .transformObjects: .transformObjects
            case .reparentObject: .reparentObject
            case .setOrigin: .setOrigin
            case .applyObjectTransform: .applyObjectTransform
            case .makeMeshUnique: .makeMeshUnique
            case .setVisibility: .setVisibility
            case .setIsolation: .setIsolation
            case .setRenderIncluded: .setRenderIncluded
            case .setLocked: .setLocked
            case .createCollection: .createCollection
            case .moveObjectToCollection: .moveObjectToCollection
            case .arrangeScene: .arrangeScene
            case .setSceneLayout: .setSceneLayout
            case .setTextBlocks: .setTextBlocks
            case .setReferencePictures: .setReferencePictures
            case .setDrawing: .setDrawing
            case .setShaderAOVs: .setShaderAOVs
            case .setFilmColor: .setFilmColor
            case .setCalibratedLighting: .setCalibratedLighting
            case .setRealisticSurfaces: .setRealisticSurfaces
            case .setCompositeGraph: .setCompositeGraph
            case .setPropertyAnimation: .setPropertyAnimation
            case .setTracking: .setTracking
            case .setGroom: .setGroom
            case .setHairStyle: .setHairStyle
            case .setGarment: .setGarment
            case .setStrap: .setStrap
            case .setFigure: .setFigure
            case .setRuffle: .setRuffle
            case .reparentCollection: .reparentCollection
            case .renameCollection: .renameCollection
            case .setCollectionFlags: .setCollectionFlags
            case .setDisplayUnit: .setDisplayUnit
            case .createMaterial: .createMaterial
            case .updateMaterial: .updateMaterial
            case .renameMaterial: .renameMaterial
            case .duplicateMaterial: .duplicateMaterial
            case .deleteMaterial: .deleteMaterial
            case .assignMaterial: .assignMaterial
            case .addImage: .addImage
            case .relinkImage: .relinkImage
            case .paintTiles: .paintTiles
            case .applyMaterialTexture: .applyMaterialTexture
            case .removeUnusedResources: .removeUnusedResources
            case .setImageLinks: .setImageLinks
            case .addModifier: .addModifier
            case .updateModifier: .updateModifier
            case .reorderModifier: .reorderModifier
            case .duplicateModifier: .duplicateModifier
            case .removeModifier: .removeModifier
            case .applyModifiersThrough: .applyModifiersThrough
            case .setMultires: .setMultires
            case .replaceMesh: .replaceMesh
            case .updateCamera: .updateCamera
            case .updateLight: .updateLight
            case .updateEnvironment: .updateEnvironment
            case .setSequenceTimeline: .setSequenceTimeline
            case .updateRenderSettings: .updateRenderSettings
            case .setActiveCamera: .setActiveCamera
            case .createClip: .createClip
            case .setAction: .setAction
            case .deleteClip: .deleteClip
            case .updateClipRange: .updateClipRange
            case .insertKeyframe: .insertKeyframe
            case .deleteKeyframes: .deleteKeyframes
            case .moveKeyframes: .moveKeyframes
            case .scaleKeyframes: .scaleKeyframes
            case .updateKeyframeTangents: .updateKeyframeTangents
            case .addConstraint: .addConstraint
            case .updateConstraint: .updateConstraint
            case .removeConstraint: .removeConstraint
            case .setGameAsset: .setGameAsset
            case .setSurfaceWear: .setSurfaceWear
            case .setObjectPhysics: .setObjectPhysics
            case .setScenePhysics: .setScenePhysics
            case .setPhysicsResult: .setPhysicsResult
            case .applyTrackEasing: .applyTrackEasing
            case .setMotionKeys: .setMotionKeys
            case .setTrackExtrapolation: .setTrackExtrapolation
            case .createSkeleton: .createSkeleton
            case .updateSkeleton: .updateSkeleton
            case .deleteSkeleton: .deleteSkeleton
            case .bindMeshToSkeleton: .bindMeshToSkeleton
            case .removeBones: .removeBones
            case .poseJoint: .poseJoint
            case .setIKConstraint: .setIKConstraint
            case .removeIKConstraint: .removeIKConstraint
            case .addShapeKey: .addShapeKey
            case .setShapeKeyWeight: .setShapeKeyWeight
            case .removeShapeKey: .removeShapeKey
            case .setShapeKeys: .setShapeKeys
            case .setFaceControls: .setFaceControls
            case .setBlinking: .setBlinking
            case .setGeometryGraph: .setGeometryGraph
            case .setShaderGraph: .setShaderGraph
            case .setMaterialNodes: .setMaterialNodes
            case .selectObjects: .selectObjects
            case .changeAttachments: .changeAttachments
            case .requireRevision: .requireRevision
            case .batch: .batch
            }
        }

        var reach: Reach {
            switch self {
            case .setPaintLayers: .toolOnly("object_paint")
            case .setAssets: .toolOnly("asset_library")
            case .setVertexGroups: .toolOnly("group_edit")
            case .addGeometry: .toolOnly("object_add_spline_curve")
            case .addObject: .shared("mesh.add")
            case .addPrimitive: .shared("object.add")
            case .renameObject: .shared("object.rename")
            case .deleteObjects: .shared("object.remove")
            case .duplicateObjects: .toolOnly("object_duplicate")
            case .setTransform: .shared("object.transform")
            case .transformObjects: .toolOnly("object_transform")
            case .reparentObject: .shared("object.parent")
            case .applyObjectTransform: .toolOnly("object_apply_transform")
            case .makeMeshUnique: .toolOnly("object_make_unique")
            case .setVisibility: .shared("object.visibility")
            case .setIsolation: .toolOnly("visibility_change")
            case .setLocked: .shared("object.lock")
            case .createCollection: .shared("collection.add")
            case .moveObjectToCollection: .shared("object.collection")
            case .arrangeScene: .shared("scene.arrange")
            case .setReferencePictures: .toolOnly("scene_reference_picture")
            case .setShaderAOVs: .toolOnly("scene_shader_aovs")
            case .setActiveCamera: .toolOnly("scene_focus_camera_on_object")
            case .setCompositeGraph: .shared("composite.edit")
            case .setGroom: .toolOnly("mesh_groom")
            case .setHairStyle: .shared("character.hair")
            case .setGarment: .shared("character.dress")
            case .setStrap: .shared("character.strap")
            case .setFigure: .shared("character.face")
            case .setRuffle: .shared("character.ruffle")
            case .reparentCollection: .shared("collection.set")
            case .renameCollection: .shared("collection.set")
            case .setCollectionFlags: .shared("collection.set")
            case .createMaterial: .shared("material.add")
            case .updateMaterial: .shared("material.set")
            case .duplicateMaterial: .shared("material.copy")
            case .deleteMaterial: .shared("material.remove")
            case .assignMaterial: .shared("material.assign")
            case .addImage: .toolOnly("image_add")
            case .setMeshCaches: .toolOnly("motion_cache")
            case .setVolume: .shared("volume.set")
            case .setParticles: .shared("particles.set")
            case .setForceField: .shared("force.set")
            case .shatter: .shared("shatter.break")
            case .setShatterStrength, .setShatterMass: .shared("shatter.set")
            case .setVolumeBake: .toolOnly("volume_bake")
            case .paintTiles: .toolOnly("object_paint")
            case .applyMaterialTexture: .inside("material.texture binds an image through updateMaterial.")
            // Materials have a command. Images that nothing uses do not.
            case .removeUnusedResources: .shared("materials.removeUnused")
            case .setImageLinks: .inside("Bookkeeping of linked files.")
            case .addModifier: .shared("modifier.add")
            case .updateModifier: .shared("modifier.set")
            case .reorderModifier: .shared("modifier.move")
            case .removeModifier: .shared("modifier.remove")
            case .applyModifiersThrough: .shared("modifier.apply")
            case .setMultires: .toolOnly("mesh_multires")
            case .replaceMesh: .shared("mesh.replace")
            case .updateCamera: .toolOnly("camera_edit")
            case .updateEnvironment: .toolOnly("environment_set")
            case .createClip: .toolOnly("clip_create")
            case .setAction: .toolOnly("clip_action")
            case .setMarkers: .shared("marker.edit")
            case .updateClipRange: .shared("clip.set")
            // The timeline sends all of these as editCurves now, and so do the tool and the commands.
            case .editCurves: .shared("curve.edit")
            case .deleteKeyframes: .shared("key.remove")
            case .moveKeyframes: .shared("key.move")
            case .scaleKeyframes: .shared("key.scale")
            case .updateKeyframeTangents: .shared("key.handle")
            case .insertKeyframe: .toolOnly("keyframe_insert")
            case .addConstraint, .updateConstraint: .toolOnly("constraint_add")
            case .removeConstraint: .toolOnly("constraint_remove")
            case .setSurfaceWear: .toolOnly("object_wear")
            case .setGameAsset: .toolOnly("game_asset_set")
            case .setObjectPhysics: .toolOnly("object_physics")
            case .setScenePhysics: .toolOnly("physics_scene")
            case .setPhysicsResult: .toolOnly("physics_simulate")
            case .applyTrackEasing: .toolOnly("fcurve_apply_easing")
            case .setMotionKeys: .toolOnly("motion_to_keys")
            case .setTrackExtrapolation: .toolOnly("fcurve_set_extrapolation")
            case .createSkeleton: .toolOnly("rig_create_skeleton")
            case .updateSkeleton: .shared("rig.lockBone")
            case .deleteSkeleton: .shared("rig.remove")
            case .removeIKConstraint: .shared("rig.removeIK")
            case .bindMeshToSkeleton: .shared("rig.setWeights")
            case .removeBones: .shared("rig.reduceBones")
            case .poseJoint: .toolOnly("rig_pose_joint")
            case .setIKConstraint: .toolOnly("rig_add_ik")
            case .addShapeKey: .toolOnly("shape_key_add")
            case .setShapeKeys, .removeShapeKey: .toolOnly("shape_key_edit")
            case .setFaceControls: .toolOnly("face_slider_edit")
            case .setBlinking: .shared("character.blink")
            case .setShapeKeyWeight: .toolOnly("shape_key_set_weight")
            case .setGeometryGraph: .toolOnly("geo_nodes_edit_graph")
            case .setShaderGraph: .inside("setMaterialNodes sends the graph together with its images.")
            case .setMaterialNodes: .toolOnly("material_nodes_set")
            case .setRealisticSurfaces: .toolOnly("configure_post_process")
            case .selectObjects: .shared("selection.set")
            case .changeAttachments: .shared("object.attachToBone")
            case .requireRevision: .inside("Guards other edits against an older project.")
            case .batch: .inside("Holds other edits.")
            case .updateLight, .setRenderIncluded: .shared("objects.set")
            case .reviseGeometry, .convertGeometry, .setOrigin, .setSceneLayout, .setTextBlocks,
                 .setDrawing, .setFilmColor, .setCalibratedLighting, .setPropertyAnimation,
                 .setTracking, .setDisplayUnit, .renameMaterial, .relinkImage, .duplicateModifier,
                 .setSequenceTimeline, .updateRenderSettings, .deleteClip,
                 .applyLibrary: .missing
            }
        }
    }

    /// Edits that nobody can reach. Lower this when a gap closes. Never raise it.
    private let mayBeMissing = 18
    /// Edits that scripts reach only through `scene.tools`, and that `build_steps` cannot do.
    /// It rose from 37 to 38 with the cameras: `updateCamera` was missing, and `camera_edit` sets a camera's lens, focus and guides.
    /// Isolating objects adds one to that, and `visibility_change` does it.
    /// Raise it only for an edit that has a tool, and say why here.
    /// Smoke adds one to 38, setVolumeBake: a bake is the result of a long calculation, like physics_simulate, and not something to set.
    /// Vertex groups add one, 41: `group_edit` makes them and sets their weights.
    /// Shape keys add three: `shape_key_edit` manages, mirrors, blends and removes them, which closes a gap, and `face_slider_edit` sets the sliders.
    /// Realistic surfaces add one, 45: `configure_post_process` turns them on and off, one setting for the whole scene.
    /// Exact weights take one away, 44: `rig.setWeights` lets scripts bind a mesh.
    /// Motion to keys adds one, 45: `motion_to_keys` works out the keys and checks them on every frame, which a list of raw keys would not.
    private let mayNeedATool = 45

    func testEveryKindOfEditCanBeReached() {
        XCTAssertEqual(Edit(.selectObjects(ids: [])), .selectObjects)
        let commands = Set(BuildSteps.commands.map(\.name)), tools = Set(MCPToolRegistry.allSchemas.map(\.name))
        var missing = [String](), toolOnly = [String]()
        for edit in Edit.allCases {
            switch edit.reach {
            case .shared(let name): XCTAssertTrue(commands.contains(name), "\(edit.rawValue): there is no command \(name).")
            case .toolOnly(let name):
                XCTAssertTrue(tools.contains(name), "\(edit.rawValue): there is no tool \(name).")
                toolOnly.append(edit.rawValue)
            case .missing: missing.append(edit.rawValue)
            case .inside(let reason): XCTAssertFalse(reason.isEmpty)
            }
        }
        XCTAssertEqual(missing.count, mayBeMissing, "Neither scripts nor agents reach: \(missing.joined(separator: ", "))")
        XCTAssertEqual(toolOnly.count, mayNeedATool, "Only a tool reaches these: \(toolOnly.joined(separator: ", "))")
    }

    // MARK: Features that change through one kind of edit

    private static func action(_ edit: UVEdit) -> String {
        switch edit {
        case .transform: "transform"
        case .place: "set"
        case .split: "split"
        case .rip: "rip"
        case .stitch: "stitch"
        case .weld: "weld"
        case .relax: "relax"
        case .relaxBrush: "relaxBrush"
        case .movePins: "movePins"
        case .straighten: "straighten"
        case .align: "align"
        case .distribute: "distribute"
        case .turnToLongestEdge: "turnToEdge"
        case .turnUpright: "turnUpright"
        case .pack: "pack"
        case .stack: "stack"
        }
    }

    private static func action(_ edit: StripEdit) -> String {
        switch edit {
        case .move: "move"
        case .trim: "trim"
        case .fade: "fade"
        case .split: "split"
        case .duplicate: "duplicate"
        case .delete: "delete"
        case .mute: "mute"
        case .muteLayer: "muteLayer"
        case .soloLayer: "soloLayer"
        case .renameLayer: "renameLayer"
        case .add: "add"
        case .update: "set"
        case .editKeys: "editKeys"
        }
    }

    private static func action(_ edit: KeyCurveEdit) -> String {
        switch edit {
        case .move: "move"
        case .scaleTime: "scaleTime"
        case .tangent: "handle"
        case .interpolation: "interpolation"
        case .ease: "ease"
        case .modifiers: "modifiers"
        case .extrapolation: "extrapolation"
        case .paste: "copy"
        case .delete: "delete"
        }
    }

    private static func action(_ edit: PaintLayerEdit) -> String {
        switch edit {
        case .add: "add_layer"
        case .remove: "remove_layer"
        case .duplicate: "duplicate_layer"
        case .move: "move_layer"
        case .change: "change_layer"
        case .mergeDown: "merge_down"
        case .mask: "mask"
        case .clear: "clear_layer"
        case .bump: "bump"
        }
    }

    private static func action(_ edit: FaceSetAction) -> String {
        switch edit {
        case .fromMask: "fromMask"
        case .fromParts: "fromParts"
        case .fromUVs: "fromUVs"
        case .fromMaterials: "fromMaterials"
        case .fromSharpEdges: "fromSharpEdges"
        case .grow: "grow"
        case .shrink: "shrink"
        case .hide: "hide"
        case .show: "show"
        case .isolate: "isolate"
        case .remove: "remove"
        case .showAll: "showAll"
        case .clear: "clear"
        }
    }

    /// The switches above stop a new action from going unnoticed. List it here too, so that its tool is checked.
    func testToolsOfferEveryActionOfTheirPanel() throws {
        let id = UUID(), uv: [UVEdit] = [
            .transform(move: .zero, radians: 0, scale: .one, pivot: nil), .place([:]), .split, .rip, .stitch, .weld, .relax(keepBorders: true),
            .relaxBrush(path: [], radius: 0.1, strength: 0.5, keepBorders: true), .movePins([:]), .straighten(follow: false),
            .align(try XCTUnwrap(UVAlignment.allCases.first)), .distribute(try XCTUnwrap(UVAxis.allCases.first)), .turnToLongestEdge,
            .turnUpright(up: [0, 1, 0]), .pack(UVPackSettings()), .stack
        ]
        let paint: [PaintLayerEdit] = [.add(PaintLayer(name: "Paint")), .remove(id), .duplicate(id), .move(id, to: 0), .change(id), .mergeDown(id),
                                       .mask(id, .reveal), .clear(id), .bump(0)]
        let sets: [FaceSetAction] = [.fromMask, .fromParts, .fromUVs, .fromMaterials, .fromSharpEdges(angle: 30), .grow(1), .shrink(1), .hide(1), .show(1),
                                     .isolate(1), .remove(1), .showAll, .clear]
        let clip = ClipID(), curve = CurveID.track(TrackID()), key = KeyRef(curve: curve, key: KeyID())
        let strips: [StripEdit] = [.move([id], ticks: 0, layers: 0), .trim(id, .start, to: 0), .fade(id, .start, length: 0), .split([id], at: 0), .duplicate([id]), .delete([id]),
                                   .mute([id], true), .muteLayer(id, true), .soloLayer(id, true), .renameLayer(id, ""), .add(clip, layer: nil, at: 0),
                                   .update(ActionStrip(clip: AnimationClip(name: "Source"))), .editKeys(nil)]
        let keys: [KeyCurveEdit] = [.move([key], ticks: 0, value: 0, axes: []), .scaleTime([key], pivot: 0, factor: 1), .tangent(key, axis: 0, incoming: true, slope: 0, weight: 0, aligned: true),
                                    .interpolation([key], .linear), .ease([key], nil), .modifiers(curve, []), .extrapolation(curve, .constant), .delete([key])]
        try check("animation_strips", offers: strips.map(Self.action), in: "operation")
        try check("animation_edit", offers: keys.map(Self.action) + ["copy", "cut", "duplicate", "insert"], in: "operation")
        try check("uv_edit", offers: uv.map(Self.action))
        try check("object_paint", offers: paint.map(Self.action))
        try check("mesh_face_sets", offers: sets.map(Self.action))
        try check("object_paint", offers: PaintMaskEdit.allCases.map(\.rawValue), in: "mask")
        try check("mesh_sculpt_mask", offers: SculptMaskEdit.allCases.map(\.rawValue))
        try check("mesh_sculpt_stroke", offers: SculptBrushKind.allCases.map(\.rawValue), in: "brush")
    }

    private func check(_ tool: String, offers actions: [String], in setting: String = "action") throws {
        let schema = try XCTUnwrap(MCPToolRegistry.allSchemas.first { $0.name == tool }?.inputSchema)
        let offered = Set((schema["properties"]?[setting]?["enum"]?.arrayValue ?? []).compactMap(\.stringValue))
        XCTAssertEqual(Set(actions).subtracting(offered), [], "\(tool) lacks these")
    }

    // MARK: Descriptions

    /// Script libraries make typed functions from these descriptions, so nothing may be left open.
    func testEverySettingSaysWhatItHolds() {
        var open = [String]()
        func walk(_ schema: JSONValue, _ place: String) {
            if let choices = schema["anyOf"]?.arrayValue {
                for (i, choice) in choices.enumerated() { walk(choice, "\(place)[choice \(i + 1)]") }
                return
            }
            let types = schema["type"]?.arrayValue?.compactMap(\.stringValue) ?? [schema["type"]?.stringValue].compactMap { $0 }
            if types.isEmpty { open.append(place) }
            if types.contains("array") { if let items = schema["items"] { walk(items, place + "[]") } else { open.append(place + "[]") } }
            for (name, value) in schema["properties"]?.objectValue ?? [:] { walk(value, "\(place).\(name)") }
            if let rest = schema["additionalProperties"], rest.objectValue != nil { walk(rest, place + ".*") }
        }
        for tool in MCPToolRegistry.allSchemas { walk(tool.inputSchema, tool.name) }
        XCTAssertEqual(open.sorted(), [], "These settings have no type.")
    }
}
