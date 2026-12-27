import Foundation
import PolyGeometry
import simd

// MARK: - Primitives & Commands

public enum PrimitiveKind: Sendable, Hashable, Codable {
    case cube(size: SIMD3<Double> = SIMD3<Double>(2, 2, 2))
    case plane(width: Double = 2.0, depth: Double = 2.0, segX: UInt32 = 1, segZ: UInt32 = 1)
    case uvSphere(radius: Double = 1.0, segments: UInt32 = 32, rings: UInt32 = 16)
    case cylinder(radius: Double = 1.0, height: Double = 2.0, segments: UInt32 = 32, capEnds: Bool = true)
    case cone(radiusBottom: Double = 1.0, radiusTop: Double = 0.0, height: Double = 2.0, segments: UInt32 = 32, capEnds: Bool = true)
    case torus(majorRadius: Double = 1.0, minorRadius: Double = 0.25, majorSegments: UInt32 = 32, minorSegments: UInt32 = 16)
    /// A flat disc of one face, or of triangles around its center.
    case circle(radius: Double = 1.0, segments: UInt32 = 32, fan: Bool = false)
    /// A ball of nearly equal triangles.
    case geoSphere(radius: Double = 1.0, divisions: UInt32 = 4)

    public var defaultName: String {
        switch self {
        case .cube: return "Cube"
        case .plane: return "Plane"
        case .uvSphere: return "Sphere"
        case .cylinder: return "Cylinder"
        case .cone: return "Cone"
        case .torus: return "Torus"
        case .circle: return "Circle"
        case .geoSphere: return "Geo Sphere"
        }
    }

    /// The same shape in another size, with the same segments.
    public func scaled(by factor: Double) -> PrimitiveKind {
        switch self {
        case .cube(let size): .cube(size: size * factor)
        case .plane(let width, let depth, let x, let z): .plane(width: width * factor, depth: depth * factor, segX: x, segZ: z)
        case .uvSphere(let radius, let segments, let rings): .uvSphere(radius: radius * factor, segments: segments, rings: rings)
        case .cylinder(let radius, let height, let segments, let caps):
            .cylinder(radius: radius * factor, height: height * factor, segments: segments, capEnds: caps)
        case .cone(let bottom, let top, let height, let segments, let caps):
            .cone(radiusBottom: bottom * factor, radiusTop: top * factor, height: height * factor, segments: segments, capEnds: caps)
        case .torus(let major, let minor, let majorSegments, let minorSegments):
            .torus(majorRadius: major * factor, minorRadius: minor * factor, majorSegments: majorSegments, minorSegments: minorSegments)
        case .circle(let radius, let segments, let fan): .circle(radius: radius * factor, segments: segments, fan: fan)
        case .geoSphere(let radius, let divisions): .geoSphere(radius: radius * factor, divisions: divisions)
        }
    }

    /// The triangles this primitive would produce, as a Double so that huge segment counts cannot overflow.
    private var estimatedTriangles: Double {
        switch self {
        case .cube: 12
        case .plane(_, _, let x, let z): 2 * Double(x) * Double(z)
        case .uvSphere(_, let segments, let rings): 2 * Double(segments) * Double(rings)
        case .cylinder(_, _, let segments, _), .cone(_, _, _, let segments, _): 4 * Double(segments)
        case .torus(_, _, let major, let minor): 2 * Double(major) * Double(minor)
        case .circle(_, let segments, _): Double(segments)
        case .geoSphere(_, let divisions): 20 * Double(divisions) * Double(divisions)
        }
    }

    public func makeMesh(id: MeshID) throws -> MeshHandle {
        guard estimatedTriangles <= Double(MeshBudget.triangles) else {
            throw PolyCoreError.invalidOperation("\(defaultName) exceeds the triangle budget. Reduce its segment counts.")
        }
        switch self {
        case .cube(let size):
            guard size.isFinite, size.x > 1e-6, size.y > 1e-6, size.z > 1e-6 else {
                throw PolyCoreError.invalidOperation("Cube dimensions must be finite and greater than 1e-6 m.")
            }
            return MeshHandle.cube(id: id, size: size)
        case .plane(let width, let depth, let segX, let segZ):
            guard width.isFinite, depth.isFinite, width > 1e-6, depth > 1e-6, segX >= 1, segZ >= 1 else {
                throw PolyCoreError.invalidOperation("Plane dimensions must be positive and segments >= 1.")
            }
            return MeshHandle.plane(id: id, width: width, depth: depth, segX: segX, segZ: segZ)
        case .uvSphere(let radius, let segments, let rings):
            guard radius.isFinite, radius > 1e-6, segments >= 3, rings >= 2 else {
                throw PolyCoreError.invalidOperation("UV Sphere requires positive radius, segments >= 3, rings >= 2.")
            }
            return MeshHandle.uvSphere(id: id, radius: radius, segments: segments, rings: rings)
        case .cylinder(let radius, let height, let segments, let capEnds):
            guard radius.isFinite, height.isFinite, radius > 1e-6, height > 1e-6, segments >= 3 else {
                throw PolyCoreError.invalidOperation("Cylinder requires positive radius/height and segments >= 3.")
            }
            return MeshHandle.cylinder(id: id, radius: radius, height: height, segments: segments, capEnds: capEnds)
        case .cone(let rb, let rt, let height, let segments, let capEnds):
            guard rb.isFinite, rt.isFinite, height.isFinite, rb >= 0, rt >= 0, (rb > 1e-6 || rt > 1e-6), height > 1e-6, segments >= 3 else {
                throw PolyCoreError.invalidOperation("Cone requires valid radii, positive height, and segments >= 3.")
            }
            return MeshHandle.cone(id: id, radiusBottom: rb, radiusTop: rt, height: height, segments: segments, capEnds: capEnds)
        case .torus(let major, let minor, let majorSeg, let minorSeg):
            guard major.isFinite, minor.isFinite, minor > 1e-6, major > minor + 1e-6, majorSeg >= 3, minorSeg >= 3 else {
                throw PolyCoreError.invalidOperation("Torus requires a radius larger than its thickness, and segments >= 3.")
            }
            return MeshHandle.torus(id: id, majorRadius: major, minorRadius: minor, majorSegments: majorSeg, minorSegments: minorSeg)
        case .circle(let radius, let segments, let fan):
            guard radius.isFinite, radius > 1e-6, segments >= 3, segments <= 4096, let ref = id.withUUIDBytes({ pg_mesh_create_circle($0, radius, segments, fan) }) else {
                throw PolyCoreError.invalidOperation("Circle requires a positive radius and 3 to 4096 segments.")
            }
            return MeshHandle(takingOwnership: ref)
        case .geoSphere(let radius, let divisions):
            guard radius.isFinite, radius > 1e-6, (1...256).contains(divisions), let ref = id.withUUIDBytes({ pg_mesh_create_geo_sphere($0, radius, divisions) }) else {
                throw PolyCoreError.invalidOperation("Geo Sphere requires a positive radius and 1 to 256 divisions.")
            }
            return MeshHandle(takingOwnership: ref)
        }
    }
}

public enum TextureMapSlot: String, CaseIterable, Codable, Sendable, Hashable {
    case baseColor
    case normal
    case occlusion
    case metallicRoughness
    case emissive
}

/// Stored by reference. Some commands hold more than 1 KB, and debug builds keep every command that a function makes on its stack.
public indirect enum DocumentCommand: Sendable {
    // Object / Scene
    case addGeometry(object: SceneObject, source: GeometrySource)
    case reviseGeometry(objectID: ObjectID, source: GeometrySource)
    case convertGeometry(objectID: ObjectID, duplicate: Bool = true)
    case addObject(object: SceneObject, mesh: MeshHandle? = nil, meshName: String? = nil)
    case addPrimitive(
        name: String? = nil,
        kind: PrimitiveKind,
        transform: Transform = .identity,
        collectionID: CollectionID? = nil,
        materialID: MaterialID? = nil,
        objectID: ObjectID = ObjectID(),
        meshID: MeshID = MeshID()
    )
    case renameObject(objectID: ObjectID, newName: String)
    case deleteObjects(objectIDs: [ObjectID], keepChildren: Bool)
    case duplicateObjects(objectIDs: [ObjectID], linked: Bool, offset: SIMD3<Double> = .zero)
    case setTransform(objectID: ObjectID, transform: Transform)
    case transformObjects(transforms: [ObjectID: Transform], label: String = "Transform")
    case reparentObject(objectID: ObjectID, newParentID: ObjectID?, preserveWorld: Bool = true)
    case setOrigin(objectID: ObjectID, newWorldOrigin: SIMD3<Double>, makeUniqueIfShared: Bool = true)
    case applyObjectTransform(objectID: ObjectID, rotation: Bool, scale: Bool, makeUniqueIfShared: Bool = true)
    /// `sharedWith` names other objects on the same mesh that move to the new one together with the first.
    case makeMeshUnique(objectID: ObjectID, newMeshID: MeshID = MeshID(), sharedWith: [ObjectID] = [])
    case setVisibility(objectIDs: [ObjectID], viewportVisible: Bool)
    case setIsolation(Set<ObjectID>?)
    case setRenderIncluded(objectIDs: [ObjectID], renderVisible: Bool)
    case setLocked(objectIDs: [ObjectID], locked: Bool)
    case createCollection(name: String, parentID: CollectionID? = nil, id: CollectionID = CollectionID())
    case moveObjectToCollection(objectIDs: [ObjectID], targetCollectionID: CollectionID)
    /// Orders, groups and parents rows of the scene list. Everything stays where it is in the scene.
    case arrangeScene(items: [SceneListItem], place: SceneListPlace)
    case setSceneLayout(SceneLayout?)
    // Two snapshots inline would enlarge every command, including unrelated
    // edits on the constrained stack of a cooperative worker.
    case applyLibrary(LibraryTransition)
    case setTextBlocks([TextBlock])
    case setReferencePictures([ReferencePicture])
    case setAssets([AssetMark])
    case setDrawing(DrawingProject?)
    case setShaderAOVs([ShaderAOV])
    case setFilmColor(FilmColorConfiguration?)
    case setCalibratedLighting(Bool)
    case setRealisticSurfaces(Bool)
    case setCompositeGraph(CompositeGraph?)
    case setPropertyAnimation(PropertyAnimation?)
    case setTracking(TrackingProject?)
    case setGroom(objectID: ObjectID, groom: GroomResource?)
    case reparentCollection(collectionID: CollectionID, parentID: CollectionID)
    case renameCollection(collectionID: CollectionID, name: String)
    case setCollectionFlags(collectionID: CollectionID, viewportVisible: Bool? = nil, renderVisible: Bool? = nil, locked: Bool? = nil)
    case setDisplayUnit(LengthUnit)

    // Resources
    case createMaterial(material: MaterialResource)
    case updateMaterial(material: MaterialResource)
    case renameMaterial(materialID: MaterialID, newName: String)
    case duplicateMaterial(materialID: MaterialID, newID: MaterialID = MaterialID(), newName: String? = nil)
    case deleteMaterial(materialID: MaterialID)
    case assignMaterial(objectID: ObjectID, slotIndex: Int, materialID: MaterialID?)
    case addImage(image: ImageResource)
    case relinkImage(imageID: ImageID, newImage: ImageResource)
    case paintTiles(objectID: ObjectID, patches: [TilePaintPatch])
    case setPaintLayers(PaintLayersChange)
    case applyMaterialTexture(
        objectID: ObjectID,
        slotIndex: Int = 0,
        channel: TextureMapSlot,
        image: ImageResource,
        uvLayerID: UInt32? = nil,
        additionalTiles: [Int: ImageResource]? = nil,
        label: String = "Update Material Texture"
    )
    case removeUnusedResources
    case setImageLinks(inventory: Data?)

    // Modifiers
    case addModifier(objectID: ObjectID, modifier: ModifierSpec, index: Int? = nil)
    case updateModifier(objectID: ObjectID, modifier: ModifierSpec)
    case reorderModifier(objectID: ObjectID, modifierID: ModifierID, toIndex: Int)
    case duplicateModifier(objectID: ObjectID, modifierID: ModifierID, newID: ModifierID = ModifierID())
    case removeModifier(objectID: ObjectID, modifierID: ModifierID)
    case applyModifiersThrough(objectID: ObjectID, modifierID: ModifierID, evaluatedMesh: MeshHandle)

    // Mesh edits (modeling, UV, sculpt commits)
    case setMultires(meshID: MeshID, sculpt: MultiresSculpt?)
    case replaceMesh(meshID: MeshID, newMesh: MeshHandle, label: String, newSelection: SelectionState? = nil)

    // Camera / Light / Environment / Render
    case updateCamera(objectID: ObjectID, camera: CameraData)
    case updateLight(objectID: ObjectID, light: LightData)
    case updateEnvironment(EnvironmentSettings)
    case setSequenceTimeline(SequenceTimeline?)
    case updateRenderSettings(RenderSettings)
    case setActiveCamera(ObjectID?)

    // Animation
    case createClip(clip: AnimationClip)
    case setAction(clipID: ClipID, settings: ActionSettings?)
    /// Edit keys, curves or what surrounds them in one step.
    case editCurves(clipID: ClipID, edit: KeyCurveEdit)
    case setMarkers(clipID: ClipID, markers: [ActionMarker])
    case deleteClip(clipID: ClipID)
    case updateClipRange(
        clipID: ClipID,
        fps: Int? = nil,
        startFrame: Int? = nil,
        endFrame: Int? = nil,
        terminalKeyFrame: Int?? = nil,
        name: String? = nil,
        /// The feet that stand on block heels afterwards. It goes with the keys that were moved for them.
        blockHeels: [BlockHeel]? = nil
    )
    case insertKeyframe(clipID: ClipID, target: TrackTarget, keyframe: Keyframe, replaceExisting: Bool = true)
    case deleteKeyframes(clipID: ClipID, keyIDs: Set<KeyID>)
    case moveKeyframes(clipID: ClipID, keyIDs: Set<KeyID>, deltaTicks: Int64, replaceCollisions: Bool = false)
    case scaleKeyframes(clipID: ClipID, keyIDs: Set<KeyID>, pivotTick: Int64, factor: Double, replaceCollisions: Bool = false)
    case updateKeyframeTangents(
        clipID: ClipID,
        keyID: KeyID,
        interpolation: InterpolationMode? = nil,
        inTangent: [Double]?? = nil,
        outTangent: [Double]?? = nil
    )
    case addConstraint(objectID: ObjectID, constraint: ObjectConstraint)
    case updateConstraint(objectID: ObjectID, constraint: ObjectConstraint)
    case removeConstraint(objectID: ObjectID, constraintID: UUID)
    /// Attach objects to bones, detach them, or key when they are held.
    case changeAttachments(BoneAttachmentChange)
    /// Replace detail levels and collision. Nil removes them.
    case setGameAsset(objectID: ObjectID, spec: GameAssetSpec?)
    /// Remember the settings that made the hair on this object. Nil keeps the mesh and forgets them.
    case setHairStyle(objectID: ObjectID, HairStyle?)
    case setRuffle(objectID: ObjectID, Ruffle?)
    case setGarment(objectID: ObjectID, Garment?)
    case setStrap(objectID: ObjectID, Strap?)
    case setFigure(objectID: ObjectID, FigureShape?)
    /// Put generated materials on an object and remember the originals, or restore them with nil.
    case setSurfaceWear(objectID: ObjectID, wear: SurfaceWear?, materials: [MaterialResource], images: [ImageResource])
    /// Replace physics settings. Nil takes the object out of physics.
    case setObjectPhysics(settings: [ObjectID: ObjectPhysics?])
    /// Replace world settings and joints. The stored result stays with the document.
    case setScenePhysics(world: PhysicsWorld, joints: [PhysicsJoint])
    /// Store a finished run and play its clip, or remove the last one with nil.
    case setPhysicsResult(PhysicsBake?)
    /// Replace particle settings of mesh objects. Nil stops an object from giving off particles.
    case setParticles(settings: [ObjectID: ParticleEmitter?])
    /// Replace the forces of empty objects. Nil leaves a plain empty object.
    case setForceField(settings: [ObjectID: ForceField?])
    /// Add the pieces of a shattered object and hide the original.
    case shatter(ShatterResult)
    /// Newtons per square metre that the bonds of one shattered object withstand.
    case setShatterStrength(group: UUID, strength: Double)
    /// Kilograms of all pieces of one shattered object together. Their bonds change along, so its strength still feels the same.
    case setShatterMass(group: UUID, mass: Double)
    /// Turn an empty object into smoke, fire or fog, or change it. Nil makes it an ordinary empty again and drops its bake.
    case setVolume(objectID: ObjectID, SceneVolume?)
    /// Store baked smoke or fire, or clear it with nil.
    case setVolumeBake(objectID: ObjectID, VolumeBake?)
    /// Give meshes recorded points for every frame. Nil takes them away.
    case setMeshCaches([ObjectID: MeshCache?])
    case applyTrackEasing(clipID: ClipID, trackID: TrackID, preset: FCurveEasingPreset)
    /// Gives each target exactly these keys in one clip, in place of what it had there.
    case setMotionKeys(clipID: ClipID, tracks: [AnimationTrack])
    case setTrackExtrapolation(clipID: ClipID, trackID: TrackID, extrapolation: TrackExtrapolation)

    // Character Rigging, Skinning, IK & Shape Keys (V1.5 / Track A)
    case createSkeleton(skeleton: SkeletonResource)
    case updateSkeleton(skeleton: SkeletonResource)
    case deleteSkeleton(skeletonID: SkeletonID)
    case bindMeshToSkeleton(objectID: ObjectID, binding: MeshSkinBinding?)
    /// Prepared by `BoneReducer`: fewer bones, with the weights and keys that go with them.
    case removeBones(BoneRemoval)
    case setVertexGroups(objectID: ObjectID, groups: [VertexGroup], label: String = "Edit Vertex Groups")
    case poseJoint(skeletonID: SkeletonID, jointID: JointID, transform: Transform)
    case setIKConstraint(skeletonID: SkeletonID, constraint: IKConstraint)
    case removeIKConstraint(skeletonID: SkeletonID, constraintID: UUID)
    case addShapeKey(objectID: ObjectID, shapeKey: ShapeKey)
    case setShapeKeyWeight(objectID: ObjectID, shapeKeyID: ShapeKeyID, weight: Double)
    case removeShapeKey(objectID: ObjectID, shapeKeyID: ShapeKeyID)
    /// Prepared by `DocumentSnapshot.prepareShapeKeys` or by editing a key on the canvas.
    case setShapeKeys(objectID: ObjectID, keys: [ShapeKey], label: String, newSelection: SelectionState? = nil)
    case setFaceControls(objectID: ObjectID, controls: [FaceControl], label: String)
    case setBlinking(objectID: ObjectID, blinking: Blinking?)

    // Procedural Geometry & Shader Node Graphs (V1.6 / Track C)
    case setGeometryGraph(objectID: ObjectID, graph: GeometryNodeGraph?)
    case setShaderGraph(materialID: MaterialID, graph: ShaderNodeGraph?)
    /// The material with its nodes and the images made from them. Images of the previous result go when nothing shows them.
    case setMaterialNodes(material: MaterialResource, images: [ImageResource], label: String = "Edit Material Nodes")

    // Atomic multi-command transaction (V2.2)
    /// Preserve an explicit final selection in the same undo step as its edits.
    case selectObjects(ids: [ObjectID])
    /// Recheck the prepared revision inside the reducer on the document owner.
    case requireRevision(documentID: DocumentID, revision: UInt64)
    case batch(commands: [DocumentCommand], label: String)

    public var undoLabel: String {
        switch self {
        case .addGeometry(let obj, _): return "Add \(obj.name)"
        case .reviseGeometry: return "Edit Geometry Source"
        case .convertGeometry(_, let duplicate): return duplicate ? "Convert Copy to Mesh" : "Convert to Mesh"
        case .addObject(let obj, _, _): return "Add \(obj.name)"
        case .addPrimitive(let name, let kind, _, _, _, _, _): return "Add \(name ?? kind.defaultName)"
        case .renameObject: return "Rename Object"
        case .deleteObjects: return "Delete Objects"
        case .duplicateObjects(_, let linked, _): return linked ? "Duplicate Linked" : "Duplicate Objects"
        case .setTransform: return "Transform Object"
        case .transformObjects(_, let label): return label
        case .reparentObject: return "Reparent Object"
        case .setOrigin: return "Set Origin"
        case .applyObjectTransform: return "Apply Transform"
        case .makeMeshUnique: return "Make Mesh Unique"
        case .setVisibility(_, let v): return v ? "Show Objects" : "Hide Objects"
        case .setIsolation(let ids): return ids == nil ? "Show All Objects" : "Isolate Objects"
        case .setRenderIncluded(_, let r): return r ? "Include in Render" : "Exclude from Render"
        case .setLocked(_, let l): return l ? "Lock Objects" : "Unlock Objects"
        case .createCollection: return "Create Collection"
        case .moveObjectToCollection: return "Move to Collection"
        case .arrangeScene: return "Arrange Scene List"
        case .setCollectionFlags: return "Update Collection"
        case .applyLibrary(let transition): return transition.label
        case .setSceneLayout: return "Update Scenes and View Layers"
        case .setTextBlocks: return "Edit Text Blocks"
        case .setReferencePictures: return "Edit Reference Pictures"
        case .setAssets: return "Edit Assets"
        case .setDrawing: return "Edit Drawing"
        case .setShaderAOVs: return "Change Separate Layers"
        case .setFilmColor: return "Set Film Color"
        case .setCalibratedLighting: return "Change Lighting Units"
        case .setRealisticSurfaces: return "Change Realistic Surfaces"
        case .setCompositeGraph: return "Edit Compositor"
        case .setPropertyAnimation: return "Edit Properties and Drivers"
        case .setTracking: return "Edit Tracking and Masks"
        case .setGroom: return "Edit Groom"
        case .reparentCollection: return "Move Collection"
        case .renameCollection: return "Rename Collection"
        case .setDisplayUnit: return "Change Display Unit"
        case .createMaterial: return "Create Material"
        case .updateMaterial: return "Edit Material"
        case .renameMaterial: return "Rename Material"
        case .duplicateMaterial: return "Duplicate Material"
        case .deleteMaterial: return "Delete Material"
        case .assignMaterial: return "Assign Material"
        case .addImage: return "Add Image"
        case .relinkImage: return "Relink Image"
        case .setPaintLayers(let change): return change.label
        case .paintTiles: return "Paint Texture"
        case .applyMaterialTexture(_, _, _, _, _, _, let label): return label
        case .removeUnusedResources: return "Remove Unused Resources"
        case .setImageLinks: return "Edit Image Links"
        case .addModifier(_, let mod, _): return "Add \(mod.name) Modifier"
        case .updateModifier(_, let mod): return "Edit \(mod.name) Modifier"
        case .reorderModifier: return "Reorder Modifier"
        case .duplicateModifier: return "Duplicate Modifier"
        case .removeModifier: return "Remove Modifier"
        case .applyModifiersThrough: return "Apply Modifiers"
        case .setMultires: return "Edit Sculpt Levels"
        case .replaceMesh(_, _, let label, _): return label
        case .updateCamera: return "Edit Camera"
        case .updateLight: return "Edit Light"
        case .updateEnvironment: return "Edit Environment"
        case .setSequenceTimeline: return "Edit Sequence"
        case .updateRenderSettings: return "Edit Render Settings"
        case .setActiveCamera: return "Set Active Camera"
        case .setAction: return "Edit Action Layers"
        case .editCurves(_, let edit): return edit.undoLabel
        case .setMarkers: return "Edit Markers"
        case .createClip: return "Create Animation Clip"
        case .deleteClip: return "Delete Animation Clip"
        case .updateClipRange: return "Update Clip Range"
        case .insertKeyframe: return "Insert Keyframe"
        case .deleteKeyframes: return "Delete Keyframes"
        case .moveKeyframes: return "Move Keyframes"
        case .scaleKeyframes: return "Scale Keyframes"
        case .updateKeyframeTangents: return "Edit Keyframe Tangents"
        case .addConstraint: return "Add Constraint"
        case .updateConstraint: return "Update Constraint"
        case .removeConstraint: return "Remove Constraint"
        case .changeAttachments(let change): return change.label
        case .setGameAsset: return "Edit Game Asset"
        case .setHairStyle(_, let style): return style == nil ? "Keep Hair as Mesh" : "Edit Hair"
        case .setRuffle(_, let ruffle): return ruffle == nil ? "Keep Ruffle as Mesh" : "Edit Ruffle"
        case .setGarment(_, let garment): return garment == nil ? "Keep Clothes as Mesh" : "Edit Clothes"
        case .setStrap(_, let strap): return strap == nil ? "Keep Strap as Mesh" : "Edit Strap"
        case .setFigure(_, let figure): return figure == nil ? "Keep Figure as Mesh" : "Shape Face"
        case .setSurfaceWear(_, let wear, _, _): return wear == nil ? "Remove Wear and Dirt" : "Wear and Dirt"
        case .setObjectPhysics: return "Edit Physics"
        case .setScenePhysics: return "Edit Physics Scene"
        case .setMeshCaches(let caches): return caches.values.contains { $0 != nil } ? "Set Motion Cache" : "Remove Motion Cache"
        case .setPhysicsResult(let bake): return bake == nil ? "Remove Physics Result" : "Simulate Physics"
        case .setParticles: return "Edit Particles"
        case .setForceField: return "Edit Force"
        case .shatter: return "Shatter"
        case .setShatterStrength: return "Edit Shatter Strength"
        case .setShatterMass: return "Set Mass of Pieces"
        case .setVolume(_, let volume): return volume == nil ? "Remove Volume" : "Edit Volume"
        case .setVolumeBake(_, let bake): return bake == nil ? "Clear Smoke Bake" : "Bake Smoke"
        case .applyTrackEasing: return "Apply F-Curve Easing"
        case .setMotionKeys: return "Set Motion Keys"
        case .setTrackExtrapolation: return "Set Track Extrapolation"
        case .createSkeleton(let skel): return "Create Armature \(skel.name)"
        case .updateSkeleton: return "Update Armature"
        case .deleteSkeleton: return "Delete Armature"
        case .bindMeshToSkeleton: return "Bind Mesh to Armature"
        case .removeBones: return "Use Fewer Bones"
        case .setVertexGroups(_, _, let label): return label
        case .poseJoint: return "Pose Joint"
        case .setIKConstraint: return "Set IK Constraint"
        case .removeIKConstraint: return "Remove IK Constraint"
        case .addShapeKey(_, let key): return "Add Shape Key \(key.name)"
        case .setShapeKeyWeight: return "Adjust Shape Key"
        case .removeShapeKey: return "Remove Shape Key"
        case .setShapeKeys(_, _, let label, _), .setFaceControls(_, _, let label): return label
        case .setBlinking(_, let blinking): return blinking == nil ? "Stop Blinking" : "Blink by Itself"
        case .setGeometryGraph(_, let g): return g == nil ? "Remove Geometry Nodes" : "Edit Geometry Nodes"
        case .setShaderGraph(_, let g): return g == nil ? "Remove Shader Nodes" : "Edit Shader Nodes"
        case .setMaterialNodes(_, _, let label): return label
        case .selectObjects: return "Select Objects"
        case .requireRevision: return "Verify Document Revision"
        case .batch(_, let label): return label
        }
    }
}

// MARK: - Inverse Patch & Transaction Outcome

/// A scene kept by reference. A scene takes more than 1.5 KB, and debug builds keep the result of every commit in a function on its stack.
private indirect enum KeptScene: Sendable {
    case scene(DocumentSnapshot)

    var value: DocumentSnapshot {
        switch self { case .scene(let scene): return scene }
    }
}

public struct InversePatch: Sendable {
    public let label: String
    public var previousSnapshot: DocumentSnapshot { previous.value }
    private let previous: KeptScene
    public let previousSelection: SelectionState
    public let affectedObjectIDs: [ObjectID]

    public init(
        label: String,
        previousSnapshot: DocumentSnapshot,
        previousSelection: SelectionState,
        affectedObjectIDs: [ObjectID]
    ) {
        self.label = label
        self.previous = .scene(previousSnapshot)
        self.previousSelection = previousSelection
        self.affectedObjectIDs = affectedObjectIDs
    }
}

public struct TransactionOutcome: Sendable {
    public let changes: DocumentChangeSet
    public var snapshot: DocumentSnapshot { kept.value }
    private let kept: KeptScene
    public let selection: SelectionState
    public let inversePatch: InversePatch
    public let label: String
    public let estimatedDeltaBytes: Int
    public let diagnostics: [DiagnosticItem]
    public let createdObjectIDs: [ObjectID]

    public init(
        snapshot: DocumentSnapshot,
        selection: SelectionState,
        inversePatch: InversePatch,
        label: String,
        estimatedDeltaBytes: Int,
        diagnostics: [DiagnosticItem] = [],
        createdObjectIDs: [ObjectID] = []
    ) {
        self.kept = .scene(snapshot)
        self.selection = selection
        self.changes = DocumentChangeSet(from: inversePatch.previousSnapshot, to: snapshot, bytes: estimatedDeltaBytes)
        self.inversePatch = inversePatch
        self.label = label
        self.estimatedDeltaBytes = estimatedDeltaBytes
        self.diagnostics = diagnostics
        self.createdObjectIDs = createdObjectIDs
    }
}

// MARK: - Pure Validated Document Reducer

public enum DocumentReducer {
    public static func apply(
        command: DocumentCommand,
        to snapshot: DocumentSnapshot,
        selection: SelectionState,
        nextRevision: UInt64? = nil
    ) -> Result<TransactionOutcome, PolyCoreError> {
        guard nextRevision != nil || snapshot.revision < UInt64.max else {
            return .failure(.invalidOperation("Document revision cannot advance."))
        }
        guard case .batch(let commands, let label) = command else {
            return applyOne(command: command, to: snapshot, selection: selection, nextRevision: nextRevision)
        }
        guard !snapshot.isReadOnly else { return .failure(.readOnlyDocument) }
        // The single-command reducer has large Debug stack frames. Flatten
        // nested groups here so a cooperative worker never nests those frames.
        var pending = Array(commands.reversed())
        var next = snapshot, current = selection
        var diagnostics = [DiagnosticItem](), affected = [ObjectID](), created = [ObjectID]()
        while let operation = pending.popLast() {
            if case .batch(let children, _) = operation {
                pending.append(contentsOf: children.reversed())
                continue
            }
            switch applyOne(command: operation, to: next, selection: current, nextRevision: snapshot.revision, isPart: true) {
            case .failure(let error): return .failure(error)
            case .success(let applied):
                next = applied.snapshot
                current = applied.selection
                diagnostics.append(contentsOf: applied.diagnostics)
                affected.append(contentsOf: applied.inversePatch.affectedObjectIDs)
                created.append(contentsOf: applied.createdObjectIDs)
            }
        }
        next.settleLinkedColors(since: snapshot)
        next.bringBackSkin(since: snapshot)
        next.revision = nextRevision ?? (snapshot.revision + 1)
        let inverse = InversePatch(label: label, previousSnapshot: snapshot, previousSelection: selection,
                                   affectedObjectIDs: orderedUnique(affected))
        return .success(TransactionOutcome(snapshot: next, selection: current, inversePatch: inverse, label: label,
            estimatedDeltaBytes: estimateDeltaBytes(from: snapshot, to: next), diagnostics: diagnostics,
            createdObjectIDs: orderedUnique(created)))
    }

    @inline(never)
    private static func applyOne(
        command: DocumentCommand, to snapshot: DocumentSnapshot, selection: SelectionState, nextRevision: UInt64?, isPart: Bool = false
    ) -> Result<TransactionOutcome, PolyCoreError> {
        if snapshot.isReadOnly {
            return .failure(.readOnlyDocument)
        }

        do {
            var next = snapshot
            var nextSelection = selection
            var diagnostics: [DiagnosticItem] = []
            var affectedObjectIDs: [ObjectID] = []
            var createdObjectIDs: [ObjectID] = []

            // Compose edits in one transaction. Recursing into the entire reducer
            // can exhaust the smaller worker-thread stack in Debug builds.
            func addObject(_ object: SceneObject, _ mesh: MeshHandle?, _ meshName: String?) throws {
                guard next.objects[object.id] == nil else {
                    throw PolyCoreError.duplicateIdentifier("Object \(object.id.uuidString)")
                }
                guard next.collections[object.collectionID] != nil else {
                    throw PolyCoreError.collectionNotFound(object.collectionID)
                }
                if let parentID = object.parentID, next.objects[parentID] == nil {
                    throw PolyCoreError.objectNotFound(parentID)
                }
                var normalizedObj = object
                normalizedObj.transform = try validateTransform(object.transform)
                if case .mesh(let mData) = normalizedObj.kind {
                    if let mesh {
                        guard !mesh.isReadOnlyPreview else {
                            throw PolyCoreError.invalidOperation("Cannot author with a read-only preview mesh.")
                        }
                        let val = mesh.validate()
                        guard val.isValid else {
                            throw PolyCoreError.geometryFailure(status: val.status, message: val.diagnostics.first?.message ?? "Mesh validation failed", diagnostics: val.diagnostics)
                        }
                        try requireMeshConversion(mData.meshID, in: next)
                        next.meshes[mData.meshID] = mesh
                        next.meshNames[mData.meshID] = meshName ?? normalizedObj.name
                    } else if next.meshes[mData.meshID] == nil {
                        throw PolyCoreError.meshNotFound(mData.meshID)
                    }
                    for slot in mData.materialSlots {
                        if let matID = slot, next.materials[matID] == nil {
                            throw PolyCoreError.materialNotFound(matID)
                        }
                    }
                }
                next.objects[normalizedObj.id] = normalizedObj
                next.objectOrder.append(normalizedObj.id)
                next.collections[normalizedObj.collectionID]?.objectIDs.append(normalizedObj.id)
                nextSelection.selectSingleObject(normalizedObj.id)
                affectedObjectIDs = [normalizedObj.id]
                createdObjectIDs = [normalizedObj.id]
            }

            func duplicateObjects(_ objectIDs: [ObjectID], _ linked: Bool, _ offset: SIMD3<Double>) throws {
                guard !objectIDs.isEmpty else {
                    throw PolyCoreError.invalidOperation("No objects selected to duplicate.")
                }
                guard offset.isFinite else {
                    throw PolyCoreError.invalidTransform(.nonFiniteValues("offset"))
                }
                let chosen = orderedUnique(objectIDs)
                for oid in chosen {
                    guard next.objects[oid] != nil else { throw PolyCoreError.objectNotFound(oid) }
                }
                // A figure that carries its armature is copied whole: with bones, moves and goals of its own, and all it wears and holds.
                let companions = snapshot.companions(of: chosen), uniqueOrdered = chosen + snapshot.objectOrder.filter { companions[$0] != nil }
                let figures = snapshot.figures(among: Set(uniqueOrdered))
                let newRigs = figures.mapValues { _ in SkeletonID() }

                var oldToNewObject: [ObjectID: ObjectID] = [:]
                for oid in uniqueOrdered {
                    oldToNewObject[oid] = ObjectID()
                }
                var oldToNewMesh: [MeshID: MeshID] = [:], newShapes: [ObjectID: [ShapeKeyID: ShapeKeyID]] = [:]

                for oid in uniqueOrdered {
                    let src = snapshot.objects[oid]!
                    let newOID = oldToNewObject[oid]!
                    next.grooms[newOID] = snapshot.grooms[oid]
                    if let cache = snapshot.meshCaches[oid] { next.meshCaches[newOID] = cache }
                    var newKind = src.kind
                    if case .mesh(var mData) = src.kind, !linked {
                        if let existingNewMeshID = oldToNewMesh[mData.meshID] {
                            mData.meshID = existingNewMeshID
                        } else if let srcMesh = snapshot.meshes[mData.meshID] {
                            let newMeshID = MeshID()
                            let cloned = srcMesh.clone(withNewID: newMeshID)
                            next.meshes[newMeshID] = cloned
                            next.sculpts[newMeshID] = snapshot.sculpts[mData.meshID]
                            next.geometrySources[newMeshID] = snapshot.geometrySources[mData.meshID]
                            next.meshNames[newMeshID] = (snapshot.meshNames[mData.meshID] ?? src.name) + " Copy"
                            oldToNewMesh[mData.meshID] = newMeshID
                            mData.meshID = newMeshID
                        }
                        newKind = .mesh(mData)
                    }

                    if case .mesh(var data) = newKind {
                        for i in data.modifiers.indices { data.modifiers[i] = data.modifiers[i].retargeting(oldToNewObject) }
                        data.geometryGraph = data.geometryGraph?.remappingReferences(objects: oldToNewObject)
                        let renewed = data.renewShapeKeys()
                        newShapes[oid] = renewed
                        // A rig that is copied too takes the new keys along itself.
                        for id in next.skeletons.keys where newRigs[id] == nil { next.skeletons[id]?.copyCorrectives(renewed) }
                        if let rig = data.skinBinding.flatMap({ newRigs[$0.skeletonID] }) { data.skinBinding?.skeletonID = rig }
                        newKind = .mesh(data)
                    }

                    if case .camera(var camera) = newKind, let target = camera.optics.focus?.objectID,
                       let copy = oldToNewObject[target] {
                        camera.optics.focus?.objectID = copy
                        newKind = .camera(camera)
                    }

                    let mappedParent: ObjectID?
                    if let p = src.parentID, let mapped = oldToNewObject[p] {
                        mappedParent = mapped
                    } else {
                        mappedParent = src.parentID
                    }

                    var newTransform = src.transform
                    if mappedParent == src.parentID || mappedParent == nil {
                        var way = offset
                        // What goes along steps as far as its figure, whatever it hangs from itself.
                        if offset != .zero, let figure = companions[oid].flatMap({ snapshot.objects[$0] }), figure.parentID != src.parentID {
                            if let parent = figure.parentID { way = snapshot.worldMatrix(objectID: parent).transformDirection(way) }
                            if let parent = src.parentID { way = snapshot.worldMatrix(objectID: parent).inverse.transformDirection(way) }
                            if !way.isFinite { way = offset }
                        }
                        newTransform.translation += way
                    }

                    let constraints = src.constraints.map { original -> ObjectConstraint in
                        var kind = original.kind
                        if case .childOf(let id, let inverse) = kind {
                            kind = .childOf(targetObjectID: oldToNewObject[id] ?? id, inverse: inverse)
                        }
                        if case .followCurve(let id, let speed, let phase, let align) = kind {
                            kind = .followCurve(targetObjectID: oldToNewObject[id] ?? id, speed: speed,
                                                phase: phase, alignToTangent: align)
                        }
                        kind = kind.ruleRemapped(oldToNewObject)
                        return ObjectConstraint(name: original.name, enabled: original.enabled,
                                                influence: original.influence, kind: kind, targetBone: original.targetBone)
                    }
                    let dupObj = SceneObject(
                        id: newOID,
                        name: makeUniqueObjectName(base: src.name, in: next),
                        collectionID: src.collectionID,
                        parentID: mappedParent,
                        childOrder: next.objectOrder.count,
                        transform: newTransform,
                        viewportVisible: src.viewportVisible,
                        renderVisible: src.renderVisible,
                        locked: false,
                        kind: newKind, constraints: constraints,
                        gameAsset: src.gameAsset?.remappingSources(oldToNewObject),
                        surfaceWear: src.surfaceWear,
                        physics: src.physics.map { physics in
                            var copy = physics
                            copy.fabric.pinTarget = physics.fabric.pinTarget.map { oldToNewObject[$0] ?? $0 }
                            return copy
                        },
                        volume: src.volume?.remapping { oldToNewObject[$0] ?? $0 },
                        particles: src.particles?.remapping(oldToNewObject),
                        forceField: src.forceField,
                        hair: src.hair,
                        garment: src.garment,
                        strap: src.strap,
                        importSource: src.importSource,
                        figure: src.figure,
                        ruffle: src.ruffle
                    )
                    next.objects[newOID] = dupObj
                    // A copy that no longer fits the project starts without its bake.
                    if let bake = next.volumeBakes[src.id], next.volumeBytes + bake.byteCount <= VolumeBake.maximumBytes { next.volumeBakes[newOID] = bake }
                    next.objectOrder.append(newOID)
                    next.collections[dupObj.collectionID]?.objectIDs.append(newOID)
                    createdObjectIDs.append(newOID)
                }

                var figureCopies = FigureCopies(), ns = LibraryNamespace(UUID())
                ns.kept = Set(snapshot.objects.keys.filter { oldToNewObject[$0] == nil }.map(\.rawValue))
                for (old, new) in oldToNewObject { ns.chosen[old.rawValue] = new.rawValue }
                for (old, new) in newRigs { ns.chosen[old.rawValue] = new.rawValue }
                // Shapes that are driven by bones: those of the figure count if another copy has the same.
                let skins = Set(figures.values)
                for oid in uniqueOrdered.filter({ !skins.contains($0) }) + uniqueOrdered.filter(skins.contains) {
                    for (old, new) in newShapes[oid] ?? [:] { ns.chosen[old.rawValue] = new.rawValue }
                }
                for (rig, figure) in figures.sorted(by: { $0.key < $1.key }) {
                    figureCopies.rigs[rig] = try next.copyRig(rig, of: figure, through: ns, from: snapshot)
                }
                next.copyMoves(of: &figureCopies, objects: oldToNewObject, from: snapshot)
                next.copyFaceMotion(of: figureCopies, from: snapshot)
                try next.linkAttachments(copies: oldToNewObject, figures: figureCopies, from: snapshot)
                next.retargetCurveLinks(oldToNewMesh)
                // A joint is copied when everything it holds is copied.
                for var joint in next.physics?.joints ?? [] {
                    guard let first = oldToNewObject[joint.first], joint.second.map({ oldToNewObject[$0] != nil }) ?? true else { continue }
                    joint.id = UUID()
                    joint.first = first
                    joint.second = joint.second.flatMap { oldToNewObject[$0] }
                    next.physics?.joints.append(joint)
                }
                // Copied pieces hold on to each other as the first ones do.
                for group in next.shatterGroups {
                    guard var copy = group.copied({ oldToNewObject[$0] }) else { continue }
                    copy.id = UUID()
                    // Copies of the pieces alone still belong to the first original.
                    if copy.original == nil { (copy.original, copy.before) = (group.original, group.before) }
                    next.shatterGroups.append(copy)
                }

                nextSelection.selectedObjectIDs = chosen.compactMap { oldToNewObject[$0] }
                nextSelection.activeObjectID = nextSelection.selectedObjectIDs.last
                nextSelection.clearComponentSelection()
                affectedObjectIDs = createdObjectIDs + next.copyLightReach(oldToNewObject).filter { !createdObjectIDs.contains($0) }
            }

            func makeMeshUnique(_ objectID: ObjectID, _ newMeshID: MeshID = MeshID(), _ sharedWith: [ObjectID] = []) throws {
                guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                try ensureUnlocked(objectID, in: next)
                guard case .mesh(var mData) = obj.kind else {
                    throw PolyCoreError.invalidOperation("Make Unique requires a mesh object.")
                }
                guard let existingMesh = next.meshes[mData.meshID] else {
                    throw PolyCoreError.meshNotFound(mData.meshID)
                }
                guard next.meshes[newMeshID] == nil else { throw PolyCoreError.duplicateIdentifier("Mesh \(newMeshID.uuidString)") }
                let oldMeshID = mData.meshID
                let cloned = existingMesh.clone(withNewID: newMeshID)
                next.meshes[newMeshID] = cloned
                next.sculpts[newMeshID] = snapshot.sculpts[mData.meshID]
                next.geometrySources[newMeshID] = snapshot.geometrySources[mData.meshID]
                next.meshNames[newMeshID] = (next.meshNames[mData.meshID] ?? obj.name) + " Unique"
                mData.meshID = newMeshID
                obj.kind = .mesh(mData)
                next.objects[objectID] = obj
                for id in sharedWith {
                    try ensureUnlocked(id, in: next)
                    guard var data = next.objects[id]?.kind.meshData, data.meshID == oldMeshID else {
                        throw PolyCoreError.invalidOperation("Only objects on the same mesh can move to the new one together.")
                    }
                    data.meshID = newMeshID
                    next.objects[id]?.kind = .mesh(data)
                }
                affectedObjectIDs = [objectID] + sharedWith
            }

            // Each family has a separate stack frame. In Debug, a single exhaustive
            // switch with all payload bindings leaves too little stack for downstream
            // validation on cooperative workers. Only dispatch and finalization are shared.
            @inline(never)
            func editObjects() throws {
                switch command {
                case .addGeometry(let object, let source):
                    guard let data = object.kind.meshData, data.skinBinding == nil, data.shapeKeys.isEmpty,
                          next.meshes[data.meshID] == nil else {
                        throw PolyCoreError.invalidOperation("New authored geometry needs a unique mesh without skinning or shape keys.")
                    }
                    let mesh = try source.generateMesh(id: data.meshID)
                    try addObject(object, mesh, nil)
                    next.geometrySources[data.meshID] = source
                    diagnostics += source.diagnostics

                case .reviseGeometry(let objectID, let source):
                    guard let id = next.objects[objectID]?.kind.meshData?.meshID, next.geometrySources[id] != nil else {
                        throw PolyCoreError.invalidOperation("Select an object with editable geometry.")
                    }
                    let instances = next.objectsUsingMesh(id)
                    for instance in instances {
                        try ensureUnlocked(instance, in: next)
                        guard let data = next.objects[instance]?.kind.meshData,
                              data.shapeKeys.isEmpty, data.skinBinding == nil else {
                            throw PolyCoreError.invalidOperation("Convert a copy to mesh before editing vertex bindings.")
                        }
                    }
                    let mesh = try source.generateMesh(id: id)
                    guard mesh.validateForModifierApplication().isValid else { throw PolyCoreError.invalidOperation("Invalid generated mesh.") }
                    next.meshes[id] = mesh
                    next.geometrySources[id] = source
                    nextSelection.clearComponentSelection()
                    affectedObjectIDs = instances
                    diagnostics += source.diagnostics

                case .convertGeometry(let objectID, let duplicate):
                    guard let id = next.objects[objectID]?.kind.meshData?.meshID, next.geometrySources[id] != nil else {
                        throw PolyCoreError.invalidOperation("Select an object with editable geometry.")
                    }
                    try ensureUnlocked(objectID, in: next)
                    var target = objectID
                    if duplicate || next.meshInstanceCount(meshID: id) > 1 {
                        if duplicate { try duplicateObjects([objectID], false, .zero) }
                        else { try makeMeshUnique(objectID) }
                        target = createdObjectIDs.first ?? objectID
                    }
                    guard let targetMesh = next.objects[target]?.kind.meshData?.meshID else {
                        throw PolyCoreError.objectNotFound(target)
                    }
                    next.geometrySources.removeValue(forKey: targetMesh)
                    nextSelection.selectSingleObject(target)
                    affectedObjectIDs = [target]

                case .addObject(let object, let mesh, let meshName):
                    try addObject(object, mesh, meshName)

                case .addPrimitive(let name, let kind, let transform, let collectionID, let materialID, let objectID, let meshID):
                    let targetCollection = collectionID ?? next.sceneLayout?.activeScene?.placements.keys.sorted().first
                        ?? next.rootCollectionID
                    guard next.collections[targetCollection] != nil else {
                        throw PolyCoreError.collectionNotFound(targetCollection)
                    }
                    guard next.objects[objectID] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Object \(objectID.uuidString)")
                    }
                    if let matID = materialID, next.materials[matID] == nil {
                        throw PolyCoreError.materialNotFound(matID)
                    }
                    let validTransform = try validateTransform(transform)
                    try requireMeshConversion(meshID, in: next)
                    let mesh = try kind.makeMesh(id: meshID)
                    let objName = name ?? makeUniqueObjectName(base: kind.defaultName, in: next)
                    let obj = SceneObject(
                        id: objectID,
                        name: objName,
                        collectionID: targetCollection,
                        parentID: nil,
                        childOrder: next.objectOrder.count,
                        transform: validTransform,
                        kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID], modifiers: []))
                    )
                    next.meshes[meshID] = mesh
                    next.meshNames[meshID] = objName
                    next.objects[objectID] = obj
                    next.objectOrder.append(objectID)
                    next.collections[targetCollection]?.objectIDs.append(objectID)
                    nextSelection.selectSingleObject(objectID)
                    affectedObjectIDs = [objectID]
                    createdObjectIDs = [objectID]

                case .renameObject(let objectID, let newName):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw PolyCoreError.invalidOperation("Object name cannot be empty.")
                    }
                    obj.name = trimmed
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .deleteObjects(let objectIDs, let keepChildren):
                    guard !objectIDs.isEmpty else {
                        throw PolyCoreError.invalidOperation("No objects specified for deletion.")
                    }
                    var toDelete = Set<ObjectID>()
                    for oid in objectIDs {
                        guard next.objects[oid] != nil else { throw PolyCoreError.objectNotFound(oid) }
                        toDelete.insert(oid)
                    }
                    if !keepChildren {
                        toDelete = next.objectSubtrees(rootedAt: toDelete)
                    }
                    if let locked = next.objectOrder.first(where: { toDelete.contains($0) && next.effectiveLocked(objectID: $0) }) {
                        throw PolyCoreError.invalidOperation("‘\(next.objects[locked]?.name ?? "")’ is locked. Unlock it or its collection, then delete it.")
                    }
                    try next.checkStillCarried(deleting: toDelete)

                    if keepChildren {
                        // Reparent surviving children whose parent is being deleted up to nearest surviving ancestor
                        for (oid, obj) in next.objects where !toDelete.contains(oid) {
                            guard let parentID = obj.parentID, toDelete.contains(parentID) else { continue }
                            try ensureUnlocked(oid, in: next)
                            if next.isPlacedByAnimation(oid) {
                                throw PolyCoreError.invalidOperation("Keys or a driver place ‘\(obj.name)’, so it cannot stay in place without ‘\(next.objects[parentID]?.name ?? "")’. Delete it too, or remove those keys first.")
                            }
                            var ancestor = next.objects[parentID]?.parentID
                            while let a = ancestor, toDelete.contains(a) {
                                ancestor = next.objects[a]?.parentID
                            }
                            let childWorld = snapshot.worldMatrix(objectID: oid)
                            let newParentWorld = ancestor.map { snapshot.worldMatrix(objectID: $0) }
                                ?? snapshot.placementTransform(for: obj.collectionID)?.matrix ?? matrix_identity_double4x4
                            let newLocal: Transform
                            do {
                                newLocal = try Transform.reparent(worldMatrix: childWorld, newParentWorld: newParentWorld)
                            } catch let err as TransformError {
                                throw PolyCoreError.invalidTransform(err)
                            }
                            var updated = obj
                            updated.parentID = ancestor
                            updated.transform = newLocal
                            next.objects[oid] = updated
                        }
                    }

                    let links = next.removeLinks(to: toDelete)
                    if !links.isEmpty {
                        diagnostics.append(.init(code: LostObjectLink.code, severity: .info, message: DocumentSnapshot.sentences(about: links).joined(separator: " ")))
                    }
                    for oid in toDelete {
                        if let groom = next.grooms.removeValue(forKey: oid) {
                            diagnostics.append(.init(code: "GROOM_SURFACE_DELETED", severity: .warning,
                                message: "Deleted the surface and its \(groom.guides.count) bound guides. Undo to restore both.",
                                targetEntity: oid.uuidString))
                        }
                        if let obj = next.objects.removeValue(forKey: oid) {
                            next.collections[obj.collectionID]?.objectIDs.removeAll { $0 == oid }
                        }
                    }
                    var dependents = Set(links.map { ObjectID(rawValue: $0.owner) }).filter { next.objects[$0] != nil }.sorted()
                    for (id, object) in next.objects {
                        guard let spec = object.gameAsset, !toDelete.isDisjoint(with: spec.sourceObjectIDs) else { continue }
                        try ensureUnlocked(id, in: next)
                        next.objects[id]?.gameAsset = spec.removingSources(toDelete)
                        dependents.append(id)
                        diagnostics.append(.init(code: "GAME_ASSET_SOURCE_DELETED", severity: .warning,
                            message: "Removed the detail levels or collision that ‘\(object.name)’ took from deleted objects. Undo to restore them.",
                            targetEntity: id.uuidString))
                    }
                    next.releaseRigs(from: toDelete, before: snapshot)
                    try next.keepAttachments(on: toDelete, before: snapshot)
                    next.objectOrder.removeAll { toDelete.contains($0) }
                    if let activeCam = next.renderSettings.activeCameraID, toDelete.contains(activeCam) {
                        next.renderSettings.activeCameraID = nil
                    }
                    dependents += next.removeFromLightReach(toDelete)
                    // Cameras that focused on a deleted object keep their focus distance
                    for (id, object) in next.objects {
                        guard case .camera(var camera) = object.kind, let target = camera.optics.focus?.objectID,
                              toDelete.contains(target) else { continue }
                        camera.optics.focus?.objectID = nil
                        next.objects[id]?.kind = .camera(camera)
                        dependents.append(id)
                    }
                    next.clearMarkerCameras(toDelete)
                    // A joint track reports its skeleton UUID as objectID. Only object tracks belong to this deletion.
                    for cid in next.clips.keys {
                        next.clips[cid]?.tracks.removeAll { $0.target.joint == nil && toDelete.contains($0.target.objectID) }
                    }
                    let owners = Set(toDelete.map(AnimatedPath.Owner.object))
                    try snapshot.checkDriversStillRead(deleting: owners, with: links)
                    next.propertyAnimation = next.propertyAnimation?.removingOwners(owners, with: links)
                    nextSelection.prune(validObjectIDs: Set(next.objects.keys))
                    affectedObjectIDs = Array(toDelete) + Set(dependents).sorted()

                case .duplicateObjects(let objectIDs, let linked, let offset):
                    try duplicateObjects(objectIDs, linked, offset)

                case .setTransform(let objectID, let transform):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    obj.transform = try validateTransform(transform, previous: obj.transform)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .transformObjects(let transforms, _):
                    guard !transforms.isEmpty else {
                        throw PolyCoreError.invalidOperation("No object transforms provided.")
                    }
                    for (oid, t) in transforms {
                        guard var obj = next.objects[oid] else { throw PolyCoreError.objectNotFound(oid) }
                        try ensureUnlocked(oid, in: next)
                        obj.transform = try validateTransform(t, previous: obj.transform)
                        next.objects[oid] = obj
                        affectedObjectIDs.append(oid)
                    }

                case .reparentObject(let objectID, let newParentID, let preserveWorld):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    if let targetParent = newParentID {
                        guard next.objects[targetParent] != nil else { throw PolyCoreError.objectNotFound(targetParent) }
                        if next.isAncestor(objectID, of: targetParent) {
                            throw PolyCoreError.hierarchyCycle(objectID: objectID, proposedParentID: targetParent)
                        }
                    }
                    if next.hasTransformAnimationTracks(for: objectID) {
                        throw obj.keyedParentProblem
                    }
                    if let newParentID { try next.checkParents([objectID: newParentID]) }

                    if preserveWorld {
                        let objWorld = snapshot.worldMatrix(objectID: objectID)
                        let parentWorld = newParentID.map { snapshot.worldMatrix(objectID: $0) }
                            ?? snapshot.placementTransform(for: obj.collectionID)?.matrix ?? matrix_identity_double4x4
                        do {
                            try obj.rebase(to: Transform.reparent(worldMatrix: objWorld, newParentWorld: parentWorld))
                        } catch let err as TransformError {
                            throw PolyCoreError.invalidTransform(err)
                        }
                    }
                    obj.parentID = newParentID
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editObjects.")
                }
            }

            @inline(never)
            func editScene() throws {
                switch command {
                case .setOrigin(let objectID, let newWorldOrigin, let makeUniqueIfShared):
                    if let id = next.objects[objectID]?.kind.meshData?.meshID {
                        try requireMeshConversion(id, in: next)
                        if next.sculpts[id] != nil {
                            throw PolyCoreError.invalidOperation(MultiresSculpt.keepsFaces)
                        }
                    }
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard newWorldOrigin.isFinite else {
                        throw PolyCoreError.invalidTransform(.nonFiniteValues("newWorldOrigin"))
                    }
                    if next.hasTransformAnimationTracks(for: objectID) {
                        throw PolyCoreError.stackDependentOperationRejected(objectID, reason: "Set Origin cannot be applied to an animated object.")
                    }

                    let oldWorld = snapshot.worldMatrix(objectID: objectID)
                    var newWorld = oldWorld
                    newWorld.columns.3 = SIMD4<Double>(newWorldOrigin.x, newWorldOrigin.y, newWorldOrigin.z, 1.0)

                    let parentWorld = obj.parentID.map { snapshot.worldMatrix(objectID: $0) }
                        ?? snapshot.placementTransform(for: obj.collectionID)?.matrix ?? matrix_identity_double4x4
                    let newLocal: Transform
                    do {
                        newLocal = try Transform.reparent(worldMatrix: newWorld, newParentWorld: parentWorld)
                    } catch let err as TransformError {
                        throw PolyCoreError.invalidTransform(err)
                    }

                    let meshDelta = newWorld.inverse * oldWorld
                    if case .mesh(var mData) = obj.kind {
                        if !mData.modifiers.isEmpty {
                            throw PolyCoreError.stackDependentOperationRejected(objectID, reason: "Apply or remove modifiers before moving the object origin.")
                        }
                        guard let baseMesh = next.meshes[mData.meshID] else { throw PolyCoreError.meshNotFound(mData.meshID) }
                        guard !baseMesh.isReadOnlyPreview else {
                            throw PolyCoreError.invalidOperation("Cannot modify a read-only preview mesh.")
                        }
                        let sharedCount = next.meshInstanceCount(meshID: mData.meshID)
                        var workingMesh = baseMesh
                        var targetMeshID = mData.meshID
                        if sharedCount > 1 {
                            guard makeUniqueIfShared else {
                                throw PolyCoreError.invalidOperation("Mesh is shared by \(sharedCount) instances. Make Unique before setting origin.")
                            }
                            targetMeshID = MeshID()
                            next.sculpts[targetMeshID] = snapshot.sculpts[mData.meshID]
                            workingMesh = baseMesh.clone(withNewID: targetMeshID)
                            next.meshNames[targetMeshID] = (next.meshNames[mData.meshID] ?? obj.name) + " Unique"
                            mData.meshID = targetMeshID
                        }
                        let applied = try workingMesh.applyTransform(meshDelta).get()
                        next.meshes[targetMeshID] = applied.mesh
                        diagnostics.append(contentsOf: applied.diagnostics)
                        obj.kind = .mesh(mData)
                    }

                    // Preserve world placement of direct children
                    for childID in next.childObjectIDs(of: objectID) {
                        guard var child = next.objects[childID] else { continue }
                        try ensureUnlocked(childID, in: next)
                        let childWorld = snapshot.worldMatrix(objectID: childID)
                        do {
                            child.transform = try Transform.reparent(worldMatrix: childWorld, newParentWorld: newWorld)
                        } catch let err as TransformError {
                            throw PolyCoreError.invalidTransform(err)
                        }
                        next.objects[childID] = child
                        affectedObjectIDs.append(childID)
                    }

                    obj.transform = newLocal
                    next.objects[objectID] = obj
                    try next.keepRigs(on: objectID, from: oldWorld)
                    try next.keepAttachments(on: [objectID], before: snapshot)
                    affectedObjectIDs.append(objectID)

                case .applyObjectTransform(let objectID, let applyRot, let applyScale, let makeUniqueIfShared):
                    if let id = next.objects[objectID]?.kind.meshData?.meshID {
                        try requireMeshConversion(id, in: next)
                    }
                    guard applyRot || applyScale else {
                        throw PolyCoreError.invalidOperation("Select at least Rotation or Scale to apply.")
                    }
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    if next.hasTransformAnimationTracks(for: objectID) {
                        throw PolyCoreError.stackDependentOperationRejected(objectID, reason: "Apply Transform is rejected on animated objects.")
                    }
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Apply Transform requires a mesh object.")
                    }
                    if !mData.modifiers.isEmpty {
                        throw PolyCoreError.stackDependentOperationRejected(objectID, reason: "Apply or remove modifiers before baking object transforms into base geometry.")
                    }
                    guard let baseMesh = next.meshes[mData.meshID] else { throw PolyCoreError.meshNotFound(mData.meshID) }
                    guard !baseMesh.isReadOnlyPreview else {
                        throw PolyCoreError.invalidOperation("Cannot modify a read-only preview mesh.")
                    }

                    let s = obj.transform.scale
                    if applyRot && !applyScale {
                        let maxDiff = max(abs(s.x - s.y), max(abs(s.y - s.z), abs(s.x - s.z)))
                        if maxDiff > Transform.shearTolerance {
                            throw PolyCoreError.invalidTransform(.unrepresentableShear(maxOrthogonalityError: maxDiff, tolerance: Transform.shearTolerance))
                        }
                    }

                    let rotMat = applyRot ? obj.transform.rotation.toMatrix4x4() : matrix_identity_double4x4
                    let scaleMat = applyScale
                        ? simd_double4x4(diagonal: SIMD4<Double>(s.x, s.y, s.z, 1.0))
                        : matrix_identity_double4x4
                    let bakeMat = rotMat * scaleMat

                    let sharedCount = next.meshInstanceCount(meshID: mData.meshID)
                    var workingMesh = baseMesh
                    var targetMeshID = mData.meshID
                    if sharedCount > 1 {
                        guard makeUniqueIfShared else {
                            throw PolyCoreError.invalidOperation("Mesh is shared by \(sharedCount) instances. Make Unique before applying transform.")
                        }
                        targetMeshID = MeshID()
                        next.sculpts[targetMeshID] = snapshot.sculpts[mData.meshID]
                        workingMesh = baseMesh.clone(withNewID: targetMeshID)
                        next.meshNames[targetMeshID] = (next.meshNames[mData.meshID] ?? obj.name) + " Unique"
                        mData.meshID = targetMeshID
                    }

                    let applied = try workingMesh.applyTransform(bakeMat).get()
                    next.meshes[targetMeshID] = applied.mesh
                    diagnostics.append(contentsOf: applied.diagnostics)
                    obj.kind = .mesh(mData)
                    if applyRot { obj.transform.rotation = .identity }
                    if applyScale { obj.transform.scale = SIMD3<Double>(1, 1, 1) }
                    next.objects[objectID] = obj

                    try next.keepRigs(on: objectID, from: snapshot.worldMatrix(objectID: objectID))
                    try next.keepAttachments(on: [objectID], before: snapshot)
                    let newWorld = next.worldMatrix(objectID: objectID)
                    for childID in next.childObjectIDs(of: objectID) {
                        guard var child = next.objects[childID] else { continue }
                        try ensureUnlocked(childID, in: next)
                        let childWorld = snapshot.worldMatrix(objectID: childID)
                        do {
                            child.transform = try Transform.reparent(worldMatrix: childWorld, newParentWorld: newWorld)
                        } catch let err as TransformError {
                            throw PolyCoreError.invalidTransform(err)
                        }
                        next.objects[childID] = child
                        affectedObjectIDs.append(childID)
                    }
                    affectedObjectIDs.append(objectID)

                case .makeMeshUnique(let objectID, let newMeshID, let sharedWith):
                    try makeMeshUnique(objectID, newMeshID, sharedWith)

                case .setVisibility(let objectIDs, let viewportVisible):
                    for oid in objectIDs {
                        guard var obj = next.objects[oid] else { throw PolyCoreError.objectNotFound(oid) }
                        obj.viewportVisible = viewportVisible
                        next.objects[oid] = obj
                    }
                    affectedObjectIDs = objectIDs

                case .setIsolation(let ids):
                    for id in ids ?? [] where next.objects[id] == nil { throw PolyCoreError.objectNotFound(id) }
                    guard ids?.isEmpty != true else { throw PolyCoreError.invalidOperation("Select objects to isolate.") }
                    next.isolatedObjectIDs = ids
                    if ids != nil, nextSelection.mode == .object {
                        nextSelection.prune(validObjectIDs: Set(nextSelection.selectedObjectIDs.filter { next.effectiveViewportVisible(objectID: $0) }))
                    }

                case .setRenderIncluded(let objectIDs, let renderVisible):
                    for oid in objectIDs {
                        guard var obj = next.objects[oid] else { throw PolyCoreError.objectNotFound(oid) }
                        obj.renderVisible = renderVisible
                        next.objects[oid] = obj
                    }
                    affectedObjectIDs = objectIDs

                case .setLocked(let objectIDs, let locked):
                    for oid in objectIDs {
                        guard var obj = next.objects[oid] else { throw PolyCoreError.objectNotFound(oid) }
                        obj.locked = locked
                        next.objects[oid] = obj
                    }
                    affectedObjectIDs = objectIDs

                case .createCollection(let name, let parentID, let id):
                    guard next.collections[id] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Collection \(id.uuidString)")
                    }
                    let parent = parentID ?? next.sceneLayout?.activeScene?.placements.keys.sorted().first
                        ?? next.rootCollectionID
                    guard next.collections[parent] != nil else {
                        throw PolyCoreError.collectionNotFound(parent)
                    }
                    guard !next.collectionChainLocked(parent) else {
                        throw PolyCoreError.invalidOperation("Unlock the parent collection before adding a child.")
                    }
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw PolyCoreError.invalidOperation("Collection name cannot be empty.")
                    }
                    let node = CollectionNode(id: id, name: trimmed, parentID: parent)
                    next.collections[id] = node
                    next.collections[parent]?.childCollectionIDs.append(id)

                case .setTextBlocks(let blocks):
                    try TextBlock.validate(blocks)
                    next.textBlocks = blocks
                case .setReferencePictures(let pictures):
                    let old = next.referencePictures
                    try ReferencePicture.validate(change: old, to: pictures, images: next.images)
                    next.referencePictures = pictures
                    next.releaseImages(of: old)
                case .setAssets(let marks):
                    try AssetMark.validate(marks, in: next)
                    next.replaceAssets(with: marks)

                case .setDrawing(let drawing):
                    _ = try drawing?.encoded()
                    next.drawing = drawing

                case .setShaderAOVs(let outputs):
                    next.shaderAOVs = outputs

                case .setFilmColor(let color):
                    try color?.validate()
                    next.filmColor = color

                case .setCalibratedLighting(let enabled):
                    next.calibratedLighting = enabled

                case .setRealisticSurfaces(let enabled):
                    next.realisticSurfaces = enabled

                case .setCompositeGraph(let graph):
                    try graph?.validateStructure()
                    if let gone = graph?.imageIDs.first(where: { next.images[$0] == nil }) {
                        throw CompositeError("The compositing graph uses a picture that is not in the project (\(gone.uuidString)). Import it first or choose another one.")
                    }
                    next.compositeGraph = graph

                case .setPropertyAnimation(let animation):
                    try next.refuseSolvedCurves(in: animation)
                    next.propertyAnimation = animation?.isEmpty == true ? nil : animation?.droppingSettings(ofKeysRemovedFrom: next.propertyAnimation)
                    affectedObjectIDs = next.objectOrder

                case .setTracking(let project):
                    try project?.validate()
                    next.tracking = project

                case .setGroom(let id, let groom):
                    try ensureUnlocked(id, in: next)
                    guard let meshID = next.objects[id]?.kind.meshData?.meshID, next.meshes[meshID] != nil else {
                        throw PolyCoreError.invalidOperation("The groom needs a live mesh surface.")
                    }
                    next.grooms[id] = groom
                    affectedObjectIDs = [id]

                case .applyLibrary(let transition):
                    guard transition.before == next else {
                        throw LibraryError("The shot changed after preflight. Review the library again.")
                    }
                    try transition.after.validateLibraryClosure()
                    next = transition.after
                    affectedObjectIDs = orderedUnique(snapshot.objectOrder + next.objectOrder)
                    createdObjectIDs = next.objectOrder.filter { snapshot.objects[$0] == nil }
                    nextSelection.prune(validObjectIDs:Set(next.objectOrder))
                case .setSceneLayout(let layout):
                    next.sceneLayout = layout
                    affectedObjectIDs = next.objectOrder

                case .renameCollection(let id, let name):
                    guard next.collections[id] != nil else { throw PolyCoreError.collectionNotFound(id) }
                    guard !next.collectionChainLocked(id) else {
                        throw PolyCoreError.invalidOperation("Unlock this collection before renaming it.")
                    }
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty, trimmed.count <= 256 else {
                        throw PolyCoreError.invalidOperation("Enter a collection name of 1 to 256 characters.")
                    }
                    next.collections[id]?.name = trimmed

                case .reparentCollection(let id, let parentID):
                    guard let node = next.collections[id] else { throw PolyCoreError.collectionNotFound(id) }
                    guard next.collections[parentID] != nil else { throw PolyCoreError.collectionNotFound(parentID) }
                    guard id != next.rootCollectionID, let oldParent = node.parentID,
                          !next.isCollection(parentID, inside: id) else {
                        throw PolyCoreError.invalidOperation("Cannot move the scene root or create a collection cycle.")
                    }
                    guard !next.collectionChainLocked(id), !next.collectionChainLocked(parentID) else {
                        throw PolyCoreError.invalidOperation("Unlock the source and destination collections before moving.")
                    }
                    next.collections[oldParent]?.childCollectionIDs.removeAll { $0 == id }
                    next.collections[parentID]?.childCollectionIDs.append(id)
                    next.collections[id]?.parentID = parentID
                    affectedObjectIDs = next.objectOrder.filter { oid in
                        guard let obj = next.objects[oid] else { return false }
                        return next.isCollection(obj.collectionID, inside: id)
                    }

                case .arrangeScene(let items, let place):
                    next = try next.arranging(items, at: place)
                    affectedObjectIDs = next.objectOrder.filter { next.objects[$0] != snapshot.objects[$0] }
                case .moveObjectToCollection(let objectIDs, let targetCollectionID):
                    guard next.collections[targetCollectionID] != nil else {
                        throw PolyCoreError.collectionNotFound(targetCollectionID)
                    }
                    guard !next.collectionChainLocked(targetCollectionID) else {
                        throw PolyCoreError.invalidOperation("Unlock the destination collection before moving objects.")
                    }
                    for oid in objectIDs {
                        guard var obj = next.objects[oid] else { throw PolyCoreError.objectNotFound(oid) }
                        if obj.collectionID == targetCollectionID { continue }
                        try ensureUnlocked(oid, in: next)
                        next.collections[obj.collectionID]?.objectIDs.removeAll { $0 == oid }
                        obj.collectionID = targetCollectionID
                        next.objects[oid] = obj
                        next.collections[targetCollectionID]?.objectIDs.append(oid)
                    }
                    affectedObjectIDs = objectIDs

                case .setCollectionFlags(let collectionID, let viewportVisible, let renderVisible, let locked):
                    guard var col = next.collections[collectionID] else {
                        throw PolyCoreError.collectionNotFound(collectionID)
                    }
                    if let v = viewportVisible { col.viewportVisible = v }
                    if let r = renderVisible { col.renderVisible = r }
                    if let l = locked { col.locked = l }
                    next.collections[collectionID] = col

                case .setDisplayUnit(let unit):
                    next.displayUnit = unit
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editScene.")
                }
            }

            @inline(never)
            func editResources() throws {
                switch command {
                // MARK: Resources

                case .createMaterial(let material):
                    guard next.materials[material.id] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Material \(material.id.uuidString)")
                    }
                    try validateMaterial(material, in: next)
                    next.materials[material.id] = material

                case .updateMaterial(let material):
                    guard next.materials[material.id] != nil else {
                        throw PolyCoreError.materialNotFound(material.id)
                    }
                    try validateMaterial(material, in: next)
                    next.materials[material.id] = material

                case .renameMaterial(let materialID, let newName):
                    guard var mat = next.materials[materialID] else {
                        throw PolyCoreError.materialNotFound(materialID)
                    }
                    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        throw PolyCoreError.invalidOperation("Material name cannot be empty.")
                    }
                    mat.name = trimmed
                    next.materials[materialID] = mat

                case .duplicateMaterial(let materialID, let newID, let newName):
                    guard let src = next.materials[materialID] else {
                        throw PolyCoreError.materialNotFound(materialID)
                    }
                    guard next.materials[newID] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Material \(newID.uuidString)")
                    }
                    let copy = src.copy(id: newID, name: newName ?? "\(src.name) Copy")
                    next.materials[newID] = copy
                    next.duplicatePaintLayers(from: materialID, to: newID)

                case .deleteMaterial(let materialID):
                    guard next.materials[materialID] != nil else {
                        throw PolyCoreError.materialNotFound(materialID)
                    }
                    let users = next.objectsUsingMaterial(materialID)
                    if !users.isEmpty {
                        throw PolyCoreError.resourceInUse(kind: "Material", id: materialID.uuidString, userCount: users.count)
                    }
                    next.materials.removeValue(forKey: materialID)

                case .assignMaterial(let objectID, let slotIndex, let materialID):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Materials can only be assigned to mesh objects.")
                    }
                    if let matID = materialID, next.materials[matID] == nil {
                        throw PolyCoreError.materialNotFound(matID)
                    }
                    if let matID = materialID, let mat = next.materials[matID] {
                        try next.meshes[mData.meshID]?.requireLayerReferences(mat)
                    }
                    try mData.extendMaterialSlots(toInclude: slotIndex)
                    mData.materialSlots[slotIndex] = materialID
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .addImage(let image):
                    guard next.images[image.id] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Image \(image.id.uuidString)")
                    }
                    next.images[image.id] = image

                case .relinkImage(let imageID, let newImage):
                    guard next.images[imageID] != nil else {
                        throw PolyCoreError.imageNotFound(imageID)
                    }
                    let updated = ImageResource(
                        id: imageID,
                        name: newImage.name,
                        sha256: newImage.sha256,
                        format: newImage.format,
                        width: newImage.width,
                        height: newImage.height,
                        encodedBytes: newImage.encodedBytes,
                        isMissingOrCorrupt: newImage.isMissingOrCorrupt,
                        originalRelativePath: newImage.originalRelativePath
                    )
                    next.images[imageID] = updated
                    next.repairIssues.removeAll { $0.targetEntity == imageID.uuidString }

                case .paintTiles(let objectID, let patches):
                    try ensureUnlocked(objectID, in: next)
                    guard let obj = next.objects[objectID], case .mesh(let data) = obj.kind,
                          let material = data.materialSlots.first ?? nil,
                          let binding = next.materials[material]?.baseColorTexture,
                          !patches.isEmpty, Set(patches.map(\.id)).count == patches.count else {
                        throw PolyCoreError.invalidOperation("No editable paint target or empty stroke.")
                    }
                    var valid = Set((binding.udimTiles ?? [:]).values)
                    valid.insert(binding.imageID)
                    for patch in patches {
                        guard valid.contains(patch.id) else { throw PolyCoreError.invalidOperation("Paint binding changed.") }
                        next.images[patch.id] = try patch.applying(to: next.images[patch.id], forward: true)
                    }
                    affectedObjectIDs = [objectID]

                case .applyMaterialTexture(let objectID, let slotIndex, let channel, let image, let uvLayerID, let tiles, _):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Material textures can only be applied to mesh objects.")
                    }
                    // Upsert the image resource atomically
                    next.images[image.id] = image
                    next.repairIssues.removeAll { $0.targetEntity == image.id.uuidString }

                    try mData.extendMaterialSlots(toInclude: slotIndex)

                    if let layer = uvLayerID, next.meshes[mData.meshID]?.uvLayers.contains(where: { $0.id == layer }) != true {
                        throw PolyCoreError.invalidOperation("The requested UV layer is unavailable.")
                    }
                    if let tiles {
                        guard Set(tiles.values.map(\.id) + [image.id]).count == tiles.count + 1 else {
                            throw PolyCoreError.invalidOperation("Use separate image resources for each tile.")
                        }
                        for (tile, extra) in tiles {
                            guard (1002...2000).contains(tile), extra.width == image.width, extra.height == image.height,
                                  !extra.isMissingOrCorrupt, !extra.encodedBytes.isEmpty else {
                                throw PolyCoreError.invalidOperation("Check UDIM index, resolution and image data.")
                            }
                            next.images[extra.id] = extra
                            next.repairIssues.removeAll { $0.targetEntity == extra.id.uuidString }
                        }
                    }
                    let binding = TextureBinding(imageID: image.id, uvLayerID: uvLayerID, udimTiles: tiles?.mapValues(\.id))
                    var material: MaterialResource
                    var hadExistingBaseColorTexture = false
                    if let existingMatID = mData.materialSlots[slotIndex], let existingMat = next.materials[existingMatID] {
                        material = existingMat
                        hadExistingBaseColorTexture = (existingMat.baseColorTexture != nil)
                    } else {
                        material = MaterialResource(
                            name: "\(obj.name) Material",
                            baseColorFactor: SIMD4<Double>(1.0, 1.0, 1.0, 1.0)
                        )
                        mData.materialSlots[slotIndex] = material.id
                    }

                    switch channel {
                    case .baseColor:
                        material.baseColorTexture = binding
                        if !hadExistingBaseColorTexture {
                            material.baseColorFactor = SIMD4<Double>(1.0, 1.0, 1.0, 1.0)
                        }
                    case .normal:
                        material.normalTexture = binding
                    case .occlusion:
                        material.occlusionTexture = binding
                    case .metallicRoughness:
                        material.metallicRoughnessTexture = binding
                    case .emissive:
                        material.emissiveTexture = binding
                    }

                    try validateMaterial(material, in: next)
                    next.materials[material.id] = material
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .setImageLinks(let inventory):
                    next.unknownOptionalJSON["manifest:sourceInventory"] = inventory

                case .removeUnusedResources:
                    let usedMeshes = next.referencedMeshes()
                    for mid in Array(next.meshes.keys) where !usedMeshes.contains(mid) {
                        next.meshes.removeValue(forKey: mid)
                        next.meshNames.removeValue(forKey: mid)
                        next.sculpts.removeValue(forKey: mid)
                        next.geometrySources.removeValue(forKey: mid)
                    }
                    let usedMats = next.referencedMaterials().union(next.assets.filter { $0.target.kind == .material }.map { MaterialID($0.target.id) })
                    for matID in Array(next.materials.keys) where !usedMats.contains(matID) {
                        next.materials.removeValue(forKey: matID)
                    }
                    for id in next.paintStacks.keys where next.materials[id] == nil { next.paintStacks[id] = nil }
                    let usedImages = next.usedImageIDs
                    for imgID in Array(next.images.keys) where !usedImages.contains(imgID) {
                        next.images.removeValue(forKey: imgID)
                    }
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editResources.")
                }
            }

            @inline(never)
            func editModifiersAndCamera() throws {
                switch command {
                // MARK: Modifiers

                case .addModifier(let objectID, let modifier, let index):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Modifiers can only be added to mesh objects.")
                    }
                    try validateModifier(modifier)
                    try mData.validateReach(of: modifier, skeletons: next.skeletons)
                    try next.validateSources(of: modifier, on: objectID)
                    if mData.modifiers.contains(where: { $0.id == modifier.id }) {
                        throw PolyCoreError.duplicateIdentifier("Modifier \(modifier.id.uuidString)")
                    }
                    if let idx = index, idx >= 0 && idx <= mData.modifiers.count {
                        mData.modifiers.insert(modifier, at: idx)
                    } else {
                        mData.modifiers.append(modifier)
                    }
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .updateModifier(let objectID, let modifier):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object is not a mesh.")
                    }
                    try validateModifier(modifier)
                    try mData.validateReach(of: modifier, skeletons: next.skeletons)
                    try next.validateSources(of: modifier, on: objectID)
                    guard let idx = mData.modifiers.firstIndex(where: { $0.id == modifier.id }) else {
                        throw PolyCoreError.modifierNotFound(modifier.id)
                    }
                    mData.modifiers[idx] = modifier
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .reorderModifier(let objectID, let modifierID, let toIndex):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object is not a mesh.")
                    }
                    guard let fromIndex = mData.modifiers.firstIndex(where: { $0.id == modifierID }) else {
                        throw PolyCoreError.modifierNotFound(modifierID)
                    }
                    let clamped = min(max(toIndex, 0), max(0, mData.modifiers.count - 1))
                    let mod = mData.modifiers.remove(at: fromIndex)
                    mData.modifiers.insert(mod, at: clamped)
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .duplicateModifier(let objectID, let modifierID, let newID):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object is not a mesh.")
                    }
                    guard let idx = mData.modifiers.firstIndex(where: { $0.id == modifierID }) else {
                        throw PolyCoreError.modifierNotFound(modifierID)
                    }
                    let src = mData.modifiers[idx]
                    let copy = ModifierSpec(id: newID, name: "\(src.name) Copy", enabled: src.enabled, kind: src.kind,
                                            reach: src.reach, hiddenIn: src.hiddenIn)
                    mData.modifiers.insert(copy, at: idx + 1)
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .removeModifier(let objectID, let modifierID):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object is not a mesh.")
                    }
                    guard let idx = mData.modifiers.firstIndex(where: { $0.id == modifierID }) else {
                        throw PolyCoreError.modifierNotFound(modifierID)
                    }
                    mData.modifiers.remove(at: idx)
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .applyModifiersThrough(let objectID, let modifierID, let evaluatedMesh):
                    if let id = next.objects[objectID]?.kind.meshData?.meshID {
                        try requireMeshConversion(id, in: next)
                        if next.sculpts[id] != nil {
                            throw PolyCoreError.invalidOperation(MultiresSculpt.keepsFaces)
                        }
                    }
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object is not a mesh.")
                    }
                    guard let idx = mData.modifiers.firstIndex(where: { $0.id == modifierID }) else {
                        throw PolyCoreError.modifierNotFound(modifierID)
                    }
                    guard !evaluatedMesh.isReadOnlyPreview else {
                        throw PolyCoreError.invalidOperation("Evaluated mesh is read-only and cannot be applied.")
                    }
                    if let source = next.meshes[mData.meshID] {
                        try evaluatedMesh.requireLayerTransfer(from: source)
                    }
                    let validation = evaluatedMesh.validateForModifierApplication()
                    guard validation.isValid else {
                        throw PolyCoreError.geometryFailure(
                            status: validation.status,
                            message: validation.diagnostics.first?.message ?? "Evaluated mesh failed validation.",
                            diagnostics: validation.diagnostics
                        )
                    }
                    // Create a unique mesh ID so linked copies retain the original shared base mesh (`GEO-03`)
                    // Keep a fresh ID chosen while planning, so later commands in the same batch can name this mesh.
                    let newMeshID = next.meshes[evaluatedMesh.meshID] == nil ? evaluatedMesh.meshID : MeshID()
                    let bakedMesh = evaluatedMesh.clone(withNewID: newMeshID)
                    next.meshes[newMeshID] = bakedMesh
                    next.meshNames[newMeshID] = (next.meshNames[mData.meshID] ?? obj.name) + " Applied"
                    if let source = next.meshes[mData.meshID] { try mData.carryVertexGroups(from: source, to: bakedMesh) }
                    mData.meshID = newMeshID
                    mData.modifiers = Array(mData.modifiers[(idx + 1)...])
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                // MARK: Mesh Edits

                case .setMultires(let meshID, let sculpt):
                    guard let cage = next.meshes[meshID] else { throw PolyCoreError.meshNotFound(meshID) }
                    try requireMeshConversion(meshID, in: next)
                    let users = next.objectsUsingMesh(meshID)
                    for oid in users { try ensureUnlocked(oid, in: next) }
                    if let sculpt, sculpt.cageHash != cage.contentHashHex {
                        throw PolyCoreError.invalidOperation("The sculpt was prepared for a different cage.")
                    }
                    next.sculpts[meshID] = sculpt
                    affectedObjectIDs = users

                case .replaceMesh(let meshID, let newMesh, _, let updatedSelection):
                    guard next.meshes[meshID] != nil else { throw PolyCoreError.meshNotFound(meshID) }
                    try requireMeshConversion(meshID, in: next)
                    if let source = next.meshes[meshID] { try newMesh.requireLayerTransfer(from: source) }
                    let users = next.objectsUsingMesh(meshID)
                    for oid in users {
                        try ensureUnlocked(oid, in: next)
                        for id in next.objects[oid]?.referencedMaterialIDs ?? [] {
                            if let mat = next.materials[id] { try newMesh.requireLayerReferences(mat) }
                        }
                    }
                    guard !newMesh.isReadOnlyPreview else {
                        throw PolyCoreError.invalidOperation("Cannot commit a read-only preview mesh.")
                    }
                    let validation = newMesh.validate()
                    guard validation.isValid else {
                        throw PolyCoreError.geometryFailure(
                            status: validation.status,
                            message: validation.diagnostics.first?.message ?? "Edited mesh failed topology validation.",
                            diagnostics: validation.diagnostics
                        )
                    }
                    if let source = next.meshes[meshID] { try next.carryVertexGroups(of: users, from: source, to: newMesh) }
                    next.meshes[meshID] = newMesh
                    if let updatedSelection {
                        nextSelection = updatedSelection
                    }
                    affectedObjectIDs = users

                // MARK: Camera / Light / Env / Render

                case .updateCamera(let objectID, let camera):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .camera = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object \(obj.name) is not a camera.")
                    }
                    try validateCamera(camera)
                    if let target = camera.optics.focus?.objectID {
                        guard target != objectID, next.objects[target] != nil else {
                            throw PolyCoreError.invalidOperation("Choose another object in the scene to focus on.")
                        }
                    }
                    for case let id? in camera.viewfinder.backdrops.map(\.imageID) where next.images[id] == nil {
                        throw PolyCoreError.imageNotFound(id)
                    }
                    obj.kind = .camera(camera)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .updateLight(let objectID, let light):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    try ensureUnlocked(objectID, in: next)
                    guard case .light = obj.kind else {
                        throw PolyCoreError.invalidOperation("Object \(obj.name) is not a light.")
                    }
                    try validateLight(light)
                    if let picture = light.shaping.pattern?.pictureID, next.images[picture] == nil { throw PolyCoreError.imageNotFound(picture) }
                    if let missing = light.shaping.reach.objects.first(where: { next.objects[$0] == nil }) {
                        throw PolyCoreError.objectNotFound(missing)
                    }
                    obj.kind = .light(light)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .updateEnvironment(let env):
                    guard env.backgroundColor.isFinite, env.exposureStops.isFinite, env.ambientIntensity.isFinite, env.ambientIntensity >= 0 else {
                        throw PolyCoreError.invalidOperation("Environment settings contain invalid or non-finite values.")
                    }
                    var env = env
                    // Choosing a preset or a picture puts the calculated sky away.
                    if env.sunSky == next.environment.sunSky, env.preset != next.environment.preset || (env.hdriImageID != nil && env.hdriImageID != next.environment.hdriImageID) {
                        env.sunSky = nil
                    }
                    if let sky = env.sunSky {
                        try sky.validate()
                        if let sun = sky.sunLightID {
                            guard case .directional? = next.objects[sun]?.kind.lightData?.kind else {
                                throw PolyCoreError.invalidOperation("Choose a sun light from the scene to follow the sky.")
                            }
                        }
                    }
                    next.environment = env

                case .setSequenceTimeline(let timeline):
                    try timeline?.validate()
                    next.sequenceTimeline = timeline

                case .updateRenderSettings(let settings):
                    try settings.validate()
                    if let camID = settings.activeCameraID {
                        guard case .camera = next.objects[camID]?.kind else {
                            throw PolyCoreError.invalidOperation("Active camera \(camID.uuidString) does not refer to a camera object.")
                        }
                    }
                    if let clipID = settings.activeClipID, next.clips[clipID] == nil {
                        throw PolyCoreError.clipNotFound(clipID)
                    }
                    let shown = next.renderSettings.activeClipID
                    next.renderSettings = settings
                    if settings.activeClipID != shown { next.rememberClip(settings.activeClipID) }

                case .setActiveCamera(let camID):
                    if let camID {
                        guard case .camera = next.objects[camID]?.kind else {
                            throw PolyCoreError.invalidOperation("Object \(camID.uuidString) is not a camera.")
                        }
                    }
                    next.renderSettings.activeCameraID = camID
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editModifiersAndCamera.")
                }
            }

            @inline(never)
            func editAnimation() throws {
                switch command {
                case .insertKeyframe(let id, _, _, _), .deleteKeyframes(let id, _), .moveKeyframes(let id, _, _, _),
                     .scaleKeyframes(let id, _, _, _, _), .updateKeyframeTangents(let id, _, _, _, _),
                     .applyTrackEasing(let id, _, _), .setTrackExtrapolation(let id, _, _), .setMotionKeys(let id, _):
                    if let reason = next.keyEditRefusal(clipID: id) { throw PolyCoreError.invalidOperation(reason) }
                default: break
                }
                switch command {
                // MARK: Animation

                case .createClip(var clip):
                    guard next.clips[clip.id] == nil else {
                        throw PolyCoreError.duplicateIdentifier("Clip \(clip.id.uuidString)")
                    }
                    try validateClip(clip)
                    if let heels = clip.blockHeels { clip.setBlockHeels(try checkedHeels(heels, in: next)) }
                    for rig in Set(next.skeletons.keys) where clip.moves(rig, in: next) { next.offerClip(clip, to: rig) }
                    next.clips[clip.id] = clip
                    if next.renderSettings.activeClipID == nil {
                        next.renderSettings.activeClipID = clip.id
                    }

                case .setAction(let clipID, let settings):
                    next = try next.settingAction(settings, clipID: clipID)

                case .editCurves(let clipID, let edit):
                    next = try next.applying(edit, clipID: clipID)
                    if case .paste(let clipboard, _, let object) = edit {
                        let skipped = snapshot.channelsSkipped(pasting: clipboard, onto: object)
                        if !skipped.isEmpty {
                            diagnostics.append(.init(code: "ANIM_PASTE_SKIPPED", severity: .warning,
                                message: "Left out \(skipped.count) of \(clipboard.channels.count) copied channels. \(skipped.prefix(8).joined(separator: ". ")).",
                                targetEntity: clipID.uuidString))
                        }
                    }

                case .setMarkers(let clipID, let markers):
                    next = try next.settingMarkers(markers, clipID: clipID)

                case .deleteClip(let clipID):
                    guard next.clips.removeValue(forKey: clipID) != nil else {
                        throw PolyCoreError.clipNotFound(clipID)
                    }
                    if next.renderSettings.activeClipID == clipID {
                        next.renderSettings.activeClipID = next.clips.keys.sorted().first
                    }

                case .updateClipRange(let clipID, let fps, let startFrame, let endFrame, let terminalKeyFrame, let name, let blockHeels):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    let heels = try blockHeels.map { try checkedHeels($0, in: next, beside: clip.blockHeels ?? []) }
                    if let fps { clip.fps = fps; clip.action?.frameRate = nil }
                    if let startFrame { clip.startFrame = startFrame }
                    if let endFrame { clip.endFrame = endFrame }
                    if let terminalKeyFrame { clip.terminalKeyFrame = terminalKeyFrame }
                    if let name {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { throw PolyCoreError.invalidAnimationParameter("Clip name cannot be empty.") }
                        clip.name = trimmed
                    }
                    if let heels { clip.setBlockHeels(heels) }
                    // The note alone changes nothing that is checked here, so boots still go on in a file whose loop ends too early, which can be opened as well.
                    if blockHeels == nil || fps != nil || startFrame != nil || endFrame != nil || terminalKeyFrame != nil || name != nil { try validateClip(clip) }
                    next.clips[clipID] = clip

                case .insertKeyframe(let clipID, let target, let rawKey, let replaceExisting):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    switch target {
                    case .jointTranslation(let skelID, let jointID), .jointRotation(let skelID, let jointID), .jointScale(let skelID, let jointID):
                        guard let skel = next.skeletons[skelID], skel.joints.contains(where: { $0.id == jointID }) else {
                            throw PolyCoreError.invalidOperation("Target skeleton/joint not found.")
                        }
                    default:
                        guard next.objects[target.objectID] != nil else { throw PolyCoreError.objectNotFound(target.objectID) }
                        try ensureUnlocked(target.objectID, in: next)
                    }
                    var key = try validateAndNormalizeKeyframe(rawKey, for: target)

                    let trackIndex: Int
                    if let existingIdx = clip.tracks.firstIndex(where: { $0.target == target }) {
                        trackIndex = existingIdx
                    } else {
                        clip.tracks.append(AnimationTrack(target: target))
                        trackIndex = clip.tracks.count - 1
                    }

                    var track = clip.tracks[trackIndex]
                    if let collidingIdx = track.keyframes.firstIndex(where: { $0.tick == key.tick }) {
                        guard replaceExisting else {
                            throw PolyCoreError.keyframeCollision(trackID: track.id, tick: key.tick)
                        }
                        track.keyframes[collidingIdx] = key
                    } else {
                        track.keyframes.append(key)
                        track.keyframes.sort { $0.tick < $1.tick }
                    }

                    // Enforce quaternion sign continuity across the track
                    if case .objectRotation = target {
                        track.keyframes = enforceQuaternionContinuity(track.keyframes)
                        if let updated = track.keyframes.first(where: { $0.id == key.id }) {
                            key = updated
                        }
                    }
                    // Reject scale keys crossing zero between adjacent keys (`ANIM-02`)
                    if case .objectScale = target {
                        try validateNoZeroCrossingScale(track)
                    }

                    clip.tracks[trackIndex] = track
                    next.clips[clipID] = clip
                    affectedObjectIDs = [target.objectID]
                    switch target {
                    case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): next.offerClip(clip, to: rig)
                    default: break
                    }

                case .setMotionKeys(let clipID, let tracks):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard !tracks.isEmpty, Set(tracks.map(\.target)).count == tracks.count else {
                        throw PolyCoreError.invalidAnimationParameter("Give each value its keys once.")
                    }
                    for track in tracks {
                        try requireKeyTarget(track.target, in: next)
                        var keys = try track.keyframes.map { try validateAndNormalizeKeyframe($0, for: track.target) }.sorted { $0.tick < $1.tick }
                        guard !keys.isEmpty, zip(keys, keys.dropFirst()).allSatisfy({ $0.tick < $1.tick }), Set(keys.map(\.id)).count == keys.count else {
                            throw PolyCoreError.invalidAnimationParameter("Every value needs keys, at most one at a time.")
                        }
                        if track.target.expectedComponentCount == 4 { keys = enforceQuaternionContinuity(keys) }
                        let old = clip.tracks.first { $0.target == track.target }
                        let new = AnimationTrack(id: old?.id ?? track.id, target: track.target, keyframes: keys, extrapolation: track.extrapolation)
                        if case .objectScale = track.target { try validateNoZeroCrossingScale(new) }
                        let gone = Set(clip.tracks.filter { $0.target == track.target }.map(\.id))
                        clip.action?.channels.removeAll { gone.contains($0.trackID) }
                        if let index = clip.tracks.firstIndex(where: { $0.target == track.target }) { clip.tracks[index] = new } else { clip.tracks.append(new) }
                        clip.tracks.removeAll { $0.target == track.target && $0.id != new.id }
                    }
                    next.clips[clipID] = clip
                    affectedObjectIDs = Array(Set(tracks.map(\.target.objectID))).sorted()

                case .deleteKeyframes(let clipID, let keyIDs):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard !keyIDs.isEmpty else {
                        throw PolyCoreError.invalidAnimationParameter("No keyframes specified to delete.")
                    }
                    var removedAny = false
                    for i in clip.tracks.indices {
                        let beforeCount = clip.tracks[i].keyframes.count
                        clip.tracks[i].keyframes.removeAll { keyIDs.contains($0.id) }
                        if clip.tracks[i].keyframes.count != beforeCount {
                            removedAny = true
                            if case .objectScale = clip.tracks[i].target {
                                try validateNoZeroCrossingScale(clip.tracks[i])
                            }
                            if case .objectRotation = clip.tracks[i].target {
                                clip.tracks[i].keyframes = enforceQuaternionContinuity(clip.tracks[i].keyframes)
                            }
                        }
                    }
                    guard removedAny else {
                        throw PolyCoreError.keyframeNotFound(keyIDs.first!)
                    }
                    clip.tracks.removeAll { $0.keyframes.isEmpty }
                    next.clips[clipID] = clip

                case .moveKeyframes(let clipID, let keyIDs, let deltaTicks, let replaceCollisions):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard !keyIDs.isEmpty else {
                        throw PolyCoreError.invalidAnimationParameter("No keyframes specified to move.")
                    }
                    try retimeKeyframes(keyIDs, in: &clip, replaceCollisions: replaceCollisions) { tick in
                        let (moved, overflow) = tick.addingReportingOverflow(deltaTicks)
                        return overflow ? nil : moved
                    }
                    next.clips[clipID] = clip

                case .scaleKeyframes(let clipID, let keyIDs, let pivotTick, let factor, let replaceCollisions):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard !keyIDs.isEmpty else {
                        throw PolyCoreError.invalidAnimationParameter("No keyframes specified to scale.")
                    }
                    guard factor.isFinite && factor > 0.0 else {
                        throw PolyCoreError.invalidAnimationParameter("Keyframe time scale factor must be finite and positive.")
                    }
                    try retimeKeyframes(keyIDs, in: &clip, replaceCollisions: replaceCollisions) { tick in
                        let (offset, tooFar) = tick.subtractingReportingOverflow(pivotTick)
                        guard !tooFar, let scaled = Int64(exactly: (Double(offset) * factor).rounded(.toNearestOrEven)) else { return nil }
                        let (moved, overflow) = pivotTick.addingReportingOverflow(scaled)
                        return overflow ? nil : moved
                    }
                    next.clips[clipID] = clip

                case .updateKeyframeTangents(let clipID, let keyID, let interpolation, let inTangent, let outTangent):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    var found = false
                    for i in clip.tracks.indices {
                        if let kIdx = clip.tracks[i].keyframes.firstIndex(where: { $0.id == keyID }) {
                            found = true
                            var k = clip.tracks[i].keyframes[kIdx]
                            if let interp = interpolation {
                                k.interpolation = interp
                            }
                            if let tIn = inTangent {
                                if let arr = tIn, !arr.allSatisfy(\.isFinite) {
                                    throw PolyCoreError.invalidAnimationParameter("In-tangent contains non-finite values.")
                                }
                                k.inTangent = tIn
                            }
                            if let tOut = outTangent {
                                if let arr = tOut, !arr.allSatisfy(\.isFinite) {
                                    throw PolyCoreError.invalidAnimationParameter("Out-tangent contains non-finite values.")
                                }
                                k.outTangent = tOut
                            }
                            if case .quat = k.value { try validateRotationCurve(k) }
                            clip.tracks[i].keyframes[kIdx] = k
                            break
                        }
                    }
                    guard found else { throw PolyCoreError.keyframeNotFound(keyID) }
                    next.clips[clipID] = clip

                case .addConstraint(let objectID, let constraint):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    guard !obj.locked else { throw PolyCoreError.objectLocked(objectID) }
                    obj.constraints.append(constraint)
                    next.objects[objectID] = obj

                case .updateConstraint(let objectID, let constraint):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    guard !obj.locked else { throw PolyCoreError.objectLocked(objectID) }
                    guard let idx = obj.constraints.firstIndex(where: { $0.id == constraint.id }) else {
                        throw PolyCoreError.invalidOperation("Constraint not found on object '\(obj.name)'.")
                    }
                    obj.constraints[idx] = constraint
                    next.objects[objectID] = obj

                case .removeConstraint(let objectID, let constraintID):
                    guard var obj = next.objects[objectID] else { throw PolyCoreError.objectNotFound(objectID) }
                    guard !obj.locked else { throw PolyCoreError.objectLocked(objectID) }
                    obj.constraints.removeAll { $0.id == constraintID }
                    next.objects[objectID] = obj

                case .changeAttachments(let change):
                    try next.apply(change)
                    affectedObjectIDs = change.placements.map(\.objectID)
                    diagnostics += change.notes.map { .init(code: "BONE_ATTACHMENT", severity: .info, message: $0, targetEntity: affectedObjectIDs.first?.uuidString) }

                case .setTrackExtrapolation(let clipID, let trackID, let extrapolation):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard let tIdx = clip.tracks.firstIndex(where: { $0.id == trackID }) else {
                        throw PolyCoreError.invalidAnimationParameter("Animation track \(trackID.uuidString) not found.")
                    }
                    guard extrapolation.worksOnRotation || clip.tracks[tIdx].target.expectedComponentCount != 4 else {
                        throw PolyCoreError.invalidAnimationParameter("Rotation cannot use \(extrapolation.displayName). Choose Constant, Cycle or Ping-Pong.")
                    }
                    clip.tracks[tIdx].extrapolation = extrapolation
                    next.clips[clipID] = clip

                case .applyTrackEasing(let clipID, let trackID, let preset):
                    guard var clip = next.clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
                    guard let tIdx = clip.tracks.firstIndex(where: { $0.id == trackID }) else {
                        throw PolyCoreError.invalidAnimationParameter("Animation track \(trackID.uuidString) not found.")
                    }
                    var track = clip.tracks[tIdx]
                    let isQuat: Bool
                    switch track.target {
                    case .objectRotation, .jointRotation: isQuat = true
                    default: isQuat = false
                    }
                    let compCount = track.target.expectedComponentCount
                    func valueComponents(_ v: KeyframeValue) -> [Double] {
                        switch v {
                        case .scalar(let s): return [s]
                        case .vec3(let vec): return [vec.x, vec.y, vec.z]
                        case .quat(let q): return [q.x, q.y, q.z, q.w]
                        }
                    }
                    for i in track.keyframes.indices {
                        if isQuat {
                            track.keyframes[i].interpolation = (preset == .step) ? .step : .linear
                            track.keyframes[i].inTangent = nil
                            track.keyframes[i].outTangent = nil
                            continue
                        }
                        switch preset {
                        case .step:
                            track.keyframes[i].interpolation = .step
                            track.keyframes[i].inTangent = nil
                            track.keyframes[i].outTangent = nil
                        case .linear:
                            track.keyframes[i].interpolation = .linear
                            track.keyframes[i].inTangent = nil
                            track.keyframes[i].outTangent = nil
                        case .easeInOut:
                            track.keyframes[i].interpolation = .cubicHermite
                            track.keyframes[i].inTangent = Array(repeating: 0.0, count: compCount)
                            track.keyframes[i].outTangent = Array(repeating: 0.0, count: compCount)
                        case .easeIn, .easeOut, .overshoot:
                            track.keyframes[i].interpolation = .cubicHermite
                            let curV = valueComponents(track.keyframes[i].value)
                            var inSlope = Array(repeating: 0.0, count: compCount)
                            var outSlope = Array(repeating: 0.0, count: compCount)
                            if i > 0 {
                                let prevV = valueComponents(track.keyframes[i - 1].value)
                                let dt = max(1e-4, TimeClock.ticksToSeconds(track.keyframes[i].tick - track.keyframes[i - 1].tick))
                                let mult = (preset == .easeIn) ? 2.2 : (preset == .overshoot ? -1.4 : 0.0)
                                for c in 0..<min(compCount, min(curV.count, prevV.count)) {
                                    inSlope[c] = ((curV[c] - prevV[c]) / dt) * mult
                                }
                            }
                            if i + 1 < track.keyframes.count {
                                let nextV = valueComponents(track.keyframes[i + 1].value)
                                let dt = max(1e-4, TimeClock.ticksToSeconds(track.keyframes[i + 1].tick - track.keyframes[i].tick))
                                let mult = (preset == .easeOut) ? 2.2 : (preset == .overshoot ? 2.6 : 0.0)
                                for c in 0..<min(compCount, min(curV.count, nextV.count)) {
                                    outSlope[c] = ((nextV[c] - curV[c]) / dt) * mult
                                }
                            }
                            track.keyframes[i].inTangent = inSlope
                            track.keyframes[i].outTangent = outSlope
                        }
                    }
                    clip.tracks[tIdx] = track
                    if let at = clip.action?.channels.firstIndex(where: { $0.trackID == trackID }) { clip.action?.channels[at].eases = nil }
                    next.clips[clipID] = clip
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editAnimation.")
                }
            }

            @inline(never)
            func editRig() throws {
                switch command {
                case .createSkeleton(let skeleton):
                    var normalized = skeleton
                    normalized.recomputeInverseBindMatrices()
                    guard next.skeletons[normalized.id] == nil else {
                        throw PolyCoreError.invalidOperation("An armature with this ID already exists.")
                    }
                    try normalized.validateRig()
                    next.skeletons[normalized.id] = normalized

                case .updateSkeleton(let skeleton):
                    guard next.skeletons[skeleton.id] != nil else {
                        throw PolyCoreError.invalidOperation("Skeleton not found: \(skeleton.id.uuidString)")
                    }
                    try skeleton.validateRig()
                    if let old = next.skeletons[skeleton.id],
                       !skeleton.joints.map(\.id).starts(with: old.joints.map(\.id)),
                       next.objects.values.contains(where: { $0.kind.meshData?.skinBinding?.skeletonID == skeleton.id }) {
                        throw PolyCoreError.invalidOperation("Reordering or deleting joints would invalidate skin indices. Unbind first.")
                    }
                    // An edit of the bones may have started before the figure got its clip.
                    let before = next.skeletons.filter { $0.key == skeleton.id }, clip = before[skeleton.id]?.carrier?.clipID
                    next.skeletons[skeleton.id] = skeleton
                    if skeleton.carrier?.clipID == nil { next.skeletons[skeleton.id]?.carrier?.clipID = clip }
                    next.forgetHeels(ofFeetGoneFrom: before)

                case .deleteSkeleton(let skeletonID):
                    guard next.skeletons[skeletonID] != nil else {
                        throw PolyCoreError.invalidOperation("Skeleton not found: \(skeletonID.uuidString)")
                    }
                    for (oid, obj) in next.objects {
                        if case .mesh(var mData) = obj.kind, mData.skinBinding?.skeletonID == skeletonID {
                            mData.skinBinding = nil
                            var updated = obj
                            updated.kind = .mesh(mData)
                            next.objects[oid] = updated
                        }
                    }
                    next.skeletons.removeValue(forKey: skeletonID)
                    // A clip that also moves something else stays, without the keys of these bones.
                    let owner = AnimatedPath.Owner.skeleton(skeletonID)
                    try snapshot.checkDriversStillRead(deleting: [owner])
                    for cid in next.clips.keys {
                        next.clips[cid]?.tracks.removeAll { $0.target.joint?.rig == skeletonID }
                        if let heels = next.clips[cid]?.blockHeels { next.clips[cid]?.setBlockHeels(heels.filter { $0.rig != skeletonID }) }
                    }
                    next.propertyAnimation = next.propertyAnimation?.removingOwners([owner])

                case .bindMeshToSkeleton(let objectID, let binding):
                    if let id = next.objects[objectID]?.kind.meshData?.meshID {
                        try requireMeshConversion(id, in: next)
                    }
                    try ensureUnlocked(objectID, in: next)
                    guard var obj = next.objects[objectID], case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.objectNotFound(objectID)
                    }
                    if let binding, next.skeletons[binding.skeletonID] == nil {
                        throw PolyCoreError.invalidOperation("Skeleton not found: \(binding.skeletonID.uuidString)")
                    }
                    mData.skinBinding = binding
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .removeBones(let removal):
                    for id in removal.objectIDs { try ensureUnlocked(id, in: next) }
                    let before = next.skeletons
                    try removal.apply(to: &next)
                    next.forgetHeels(ofFeetGoneFrom: before)
                    affectedObjectIDs = removal.objectIDs

                case .setVertexGroups(let objectID, let groups, _):
                    try ensureUnlocked(objectID, in: next)
                    guard var data = next.objects[objectID]?.kind.meshData else { throw PolyCoreError.objectNotFound(objectID) }
                    try VertexGroup.validate(groups)
                    let left = Set(groups.map(\.id))
                    for modifier in data.modifiers {
                        guard case .group(let id)? = modifier.reach?.source, !left.contains(id) else { continue }
                        throw PolyCoreError.invalidOperation("\(modifier.name) works on this vertex group. Choose another area for it first.")
                    }
                    if let key = data.shapeKeys.first(where: { key in key.area.map { !left.contains($0.group) } ?? false }) {
                        throw PolyCoreError.invalidOperation("‘\(key.name)’ is limited to this vertex group. Choose another area for it first.")
                    }
                    data.vertexGroups = groups
                    next.objects[objectID]?.kind = .mesh(data)
                    affectedObjectIDs = [objectID]

                case .poseJoint(let skeletonID, let jointID, let transform):
                    guard var skel = next.skeletons[skeletonID] else {
                        throw PolyCoreError.invalidOperation("Skeleton not found: \(skeletonID.uuidString)")
                    }
                    guard skel.joints.contains(where: { $0.id == jointID }) else {
                        throw PolyCoreError.invalidOperation("Joint not found: \(jointID.uuidString)")
                    }
                    if skel.isConnected(jointID),
                       skel.joints.first(where: { $0.id == jointID })?.restLocalTransform.translation != transform.translation {
                        throw PolyCoreError.invalidOperation("Disconnect the bone in Edit mode before translating its head.")
                    }
                    skel.poseOverrides[jointID] = try validateTransform(transform)
                    next.skeletons[skeletonID] = skel

                case .setIKConstraint(let skeletonID, let constraint):
                    guard var skel = next.skeletons[skeletonID] else {
                        throw PolyCoreError.invalidOperation("Skeleton not found: \(skeletonID.uuidString)")
                    }
                    guard skel.joints.contains(where: { $0.id == constraint.endEffectorJointID }) else {
                        throw PolyCoreError.invalidOperation("End effector joint not found.")
                    }
                    guard constraint.flatTurn.map({ $0.normalized() != nil }) != false else {
                        throw PolyCoreError.invalidOperation("The turn at which the foot stands flat is not a rotation.")
                    }
                    if let idx = skel.ikConstraints.firstIndex(where: { $0.id == constraint.id }) {
                        skel.ikConstraints[idx] = constraint
                    } else {
                        skel.ikConstraints.append(constraint)
                    }
                    next.skeletons[skeletonID] = skel

                case .removeIKConstraint(let skeletonID, let constraintID):
                    guard var skel = next.skeletons[skeletonID] else {
                        throw PolyCoreError.invalidOperation("Skeleton not found.")
                    }
                    skel.ikConstraints.removeAll { $0.id == constraintID }
                    next.skeletons[skeletonID] = skel

                case .addShapeKey(let objectID, let shapeKey):
                    if let id = next.objects[objectID]?.kind.meshData?.meshID {
                        try requireMeshConversion(id, in: next)
                    }
                    try ensureUnlocked(objectID, in: next)
                    guard var obj = next.objects[objectID], case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.objectNotFound(objectID)
                    }
                    // A known ID takes the place of its key, so that an edit can update it.
                    if let index = mData.shapeKeys.firstIndex(where: { $0.id == shapeKey.id }) { mData.shapeKeys[index] = shapeKey }
                    else { mData.shapeKeys.append(shapeKey) }
                    try mData.validateShapeAreas()
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .setShapeKeyWeight(let objectID, let shapeKeyID, let weight):
                    try ensureUnlocked(objectID, in: next)
                    guard var obj = next.objects[objectID], case .mesh(var mData) = obj.kind else {
                        throw PolyCoreError.objectNotFound(objectID)
                    }
                    guard let idx = mData.shapeKeys.firstIndex(where: { $0.id == shapeKeyID }) else {
                        throw PolyCoreError.invalidOperation("Shape key not found.")
                    }
                    mData.shapeKeys[idx].weight = mData.shapeKeys[idx].limited(weight)
                    obj.kind = .mesh(mData)
                    next.objects[objectID] = obj
                    affectedObjectIDs = [objectID]

                case .removeShapeKey(let objectID, let shapeKeyID):
                    guard next.objects[objectID]?.kind.meshData?.shapeKeys.key(shapeKeyID) != nil else { break }
                    guard case .setShapeKeys(_, let keys, _, _) = try next.prepareShapeKeys(.remove([shapeKeyID]), on: objectID).command else { break }
                    try ensureUnlocked(objectID, in: next)
                    try next.replaceShapeKeys(on: objectID, with: keys)
                    affectedObjectIDs = [objectID]

                case .setShapeKeys(let objectID, let keys, _, let updatedSelection):
                    try ensureUnlocked(objectID, in: next)
                    if let id = next.objects[objectID]?.kind.meshData?.meshID { try requireMeshConversion(id, in: next) }
                    try next.replaceShapeKeys(on: objectID, with: keys)
                    if let updatedSelection { nextSelection = updatedSelection }
                    affectedObjectIDs = [objectID]

                case .setFaceControls(let objectID, let controls, _):
                    try ensureUnlocked(objectID, in: next)
                    try next.replaceFaceControls(on: objectID, with: controls)
                    affectedObjectIDs = [objectID]

                case .setBlinking(let objectID, let blinking):
                    try ensureUnlocked(objectID, in: next)
                    guard var object = next.objects[objectID], var data = object.kind.meshData else { throw PolyCoreError.objectNotFound(objectID) }
                    data.blinking = blinking
                    try data.validateBlinking()
                    object.kind = .mesh(data)
                    next.objects[objectID] = object
                    affectedObjectIDs = [objectID]
                default:
                    throw PolyCoreError.invalidOperation("Unexpected command in editRig.")
                }
            }

            switch command {
            case .addGeometry, .reviseGeometry, .convertGeometry, .addObject, .addPrimitive, .renameObject,
                 .deleteObjects, .duplicateObjects, .setTransform, .transformObjects, .reparentObject:
                try editObjects()
            case .setOrigin, .applyObjectTransform, .makeMeshUnique, .setVisibility, .setIsolation, .setRenderIncluded,
                 .setLocked, .createCollection, .setTextBlocks, .setReferencePictures, .setAssets, .setDrawing, .setShaderAOVs, .setFilmColor, .setCalibratedLighting, .setRealisticSurfaces,
                 .setCompositeGraph, .setPropertyAnimation, .setTracking, .setGroom, .applyLibrary,
                 .setSceneLayout, .renameCollection, .reparentCollection, .moveObjectToCollection, .arrangeScene,
                 .setCollectionFlags, .setDisplayUnit:
                try editScene()
            case .createMaterial, .updateMaterial, .renameMaterial, .duplicateMaterial, .deleteMaterial,
                 .assignMaterial, .addImage, .relinkImage, .paintTiles, .applyMaterialTexture, .setImageLinks,
                 .removeUnusedResources:
                try editResources()
            case .addModifier, .updateModifier, .reorderModifier, .duplicateModifier, .removeModifier,
                 .applyModifiersThrough, .setMultires, .replaceMesh, .updateCamera, .updateLight,
                 .updateEnvironment, .setSequenceTimeline, .updateRenderSettings, .setActiveCamera:
                try editModifiersAndCamera()
            case .createClip, .setAction, .editCurves, .setMarkers, .deleteClip, .updateClipRange, .insertKeyframe, .deleteKeyframes,
                 .moveKeyframes, .scaleKeyframes, .updateKeyframeTangents, .addConstraint, .updateConstraint,
                 .removeConstraint, .changeAttachments, .setTrackExtrapolation, .applyTrackEasing, .setMotionKeys:
                try editAnimation()
            case .createSkeleton, .updateSkeleton, .deleteSkeleton, .bindMeshToSkeleton, .removeBones, .setVertexGroups, .poseJoint,
                 .setIKConstraint, .removeIKConstraint, .addShapeKey, .setShapeKeyWeight, .removeShapeKey,
                 .setShapeKeys, .setFaceControls, .setBlinking:
                try editRig()
            case .setGameAsset(let objectID, let spec):
                guard next.objects[objectID] != nil else { throw PolyCoreError.objectNotFound(objectID) }
                try ensureUnlocked(objectID, in: next)
                next.objects[objectID]?.gameAsset = spec.flatMap { $0.isEmpty ? nil : $0 }
                affectedObjectIDs = [objectID]

            case .setHairStyle(let objectID, let style):
                guard next.objects[objectID]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("A hairstyle needs a mesh.") }
                try ensureUnlocked(objectID, in: next)
                if let problem = style?.problem { throw PolyCoreError.invalidOperation(problem) }
                next.objects[objectID]?.hair = style
                affectedObjectIDs = [objectID]

            case .setRuffle(let objectID, let ruffle):
                guard next.objects[objectID]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("A ruffle needs a mesh.") }
                try ensureUnlocked(objectID, in: next)
                if let problem = ruffle?.problem { throw PolyCoreError.invalidOperation(problem) }
                next.objects[objectID]?.ruffle = ruffle
                affectedObjectIDs = [objectID]

            case .setGarment(let objectID, let garment):
                guard next.objects[objectID]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("Clothes need a mesh.") }
                try ensureUnlocked(objectID, in: next)
                if let problem = garment?.problem { throw PolyCoreError.invalidOperation(problem) }
                next.objects[objectID]?.garment = garment
                affectedObjectIDs = [objectID]

            case .setStrap(let objectID, let strap):
                guard next.objects[objectID]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("A strap needs a mesh.") }
                try ensureUnlocked(objectID, in: next)
                if let problem = strap?.problem { throw PolyCoreError.invalidOperation(problem) }
                next.objects[objectID]?.strap = strap
                affectedObjectIDs = [objectID]

            case .setFigure(let objectID, let figure):
                guard next.objects[objectID]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("A figure needs a mesh.") }
                try ensureUnlocked(objectID, in: next)
                if let problem = figure?.problem { throw PolyCoreError.invalidOperation(problem) }
                next.objects[objectID]?.figure = figure
                affectedObjectIDs = [objectID]

            case .setObjectPhysics(let settings):
                for (id, physics) in settings {
                    guard next.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
                    try ensureUnlocked(id, in: next)
                    next.objects[id]?.physics = physics
                }
                try next.validatePhysics()
                affectedObjectIDs = settings.keys.sorted()
            case .setScenePhysics(let world, let joints):
                next.physics = ScenePhysics(world: world, joints: joints, result: next.physics?.result)
                // Later pruning is for objects that go away. A new reference to nothing is a mistake.
                try next.validatePhysics()
            case .setPhysicsResult(let bake):
                try next.setPhysicsResult(bake)
                affectedObjectIDs = Set(snapshot.meshMotions.keys).union(next.meshMotions.keys).sorted()

            case .setParticles(let settings):
                for (id, particles) in settings {
                    guard next.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
                    try ensureUnlocked(id, in: next)
                    next.objects[id]?.particles = particles
                }
                // Later pruning is for objects that go away. A new reference to nothing is a mistake.
                try next.validateEffects()
                affectedObjectIDs = settings.keys.sorted()
            case .setForceField(let settings):
                for (id, force) in settings {
                    guard next.objects[id] != nil else { throw PolyCoreError.objectNotFound(id) }
                    try ensureUnlocked(id, in: next)
                    next.objects[id]?.forceField = force
                }
                try next.validateEffects()
                affectedObjectIDs = settings.keys.sorted()
            case .shatter(let result):
                try ensureUnlocked(result.original, in: next)
                var result = result
                for index in result.pieces.indices {
                    result.pieces[index].transform = try validateTransform(result.pieces[index].transform)
                }
                try next.applyShatter(result)
                if let material = result.insideMaterial { try validateMaterial(material, in: next) }
                try next.validateEffects()
                try next.validatePhysics()
                createdObjectIDs = result.pieces.map(\.id)
                affectedObjectIDs = [result.original] + createdObjectIDs
                nextSelection = SelectionState(selectedObjectIDs: createdObjectIDs, activeObjectID: createdObjectIDs.last)
            case .setShatterStrength(let group, let strength):
                affectedObjectIDs = try next.setShatterStrength(strength, of: group)
                for id in affectedObjectIDs { try ensureUnlocked(id, in: next) }
                try next.validateEffects()
            case .setShatterMass(let group, let mass):
                affectedObjectIDs = try next.setShatterMass(mass, of: group)
                for id in affectedObjectIDs { try ensureUnlocked(id, in: next) }
                try next.validateEffects()
                try next.validatePhysics()

            case .setVolume(let objectID, let volume):
                guard next.objects[objectID] != nil else { throw PolyCoreError.objectNotFound(objectID) }
                try ensureUnlocked(objectID, in: next)
                // An object that was deleted may stay listed. A new reference to nothing is a mistake.
                let known = Set(next.objects[objectID]?.volume?.sourceIDs ?? [])
                if let missing = volume?.sourceIDs.first(where: { next.objects[$0] == nil && !known.contains($0) }) { throw PolyCoreError.objectNotFound(missing) }
                next.objects[objectID]?.volume = volume
                next.pruneVolumes(before: snapshot)
                try next.validateVolumes()
                affectedObjectIDs = [objectID]
            case .setVolumeBake(let objectID, let bake):
                guard next.objects[objectID] != nil else { throw PolyCoreError.objectNotFound(objectID) }
                try ensureUnlocked(objectID, in: next)
                next.volumeBakes[objectID] = bake
                try next.validateVolumes()
                affectedObjectIDs = [objectID]
            case .setMeshCaches(let caches):
                for id in caches.keys { try ensureUnlocked(id, in: next) }
                try next.setMeshCaches(caches)
                affectedObjectIDs = caches.keys.sorted()

            case .setSurfaceWear(let objectID, let wear, let materials, let images):
                try ensureUnlocked(objectID, in: next)
                try next.replaceSurfaceWear(on: objectID, with: wear, materials: materials, images: images)
                for material in materials { try validateMaterial(material, in: next) }
                affectedObjectIDs = [objectID]

            case .setPaintLayers(let change):
                if let id = change.objectID {
                    try ensureUnlocked(id, in: next)
                    affectedObjectIDs = [id]
                }
                try next.applyPaintLayers(change)
                if let material = next.materials[change.materialID] { try validateMaterial(material, in: next) }

            case .setGeometryGraph(let objectID, let graph):
                try ensureUnlocked(objectID, in: next)
                guard var obj = next.objects[objectID], case .mesh(var mData) = obj.kind else {
                    throw PolyCoreError.objectNotFound(objectID)
                }
                try graph?.validateForEvaluation()
                let graph = graph.map { next.separatingGroups(of: $0, for: objectID) }
                let changes = next.followingGroupEdits([(objectID, graph)])
                if let lost = next.geometryKeysLost(to: changes) {
                    throw PolyCoreError.invalidOperation("This change would leave keys or drivers without a value to move: \(lost.names.joined(separator: ", ")). Remove them first, or in the same step.")
                }
                try next.followGroupEdits(from: mData.geometryGraph, to: graph)
                mData.geometryGraph = graph
                obj.kind = .mesh(mData)
                next.objects[objectID] = obj
                affectedObjectIDs = changes.map(\.id)
                try next.apply(groupEdits: Array(changes.dropFirst()))

            case .setShaderGraph(let materialID, let graph):
                guard var mat = next.materials[materialID] else {
                    throw PolyCoreError.materialNotFound(materialID)
                }
                if let graph, case .failure(let cyc) = graph.topologicalOrder() {
                    throw PolyCoreError.invalidOperation(cyc.message)
                }
                mat.shaderGraph = graph
                try validateMaterial(mat, in: next)
                next.materials[materialID] = mat

            case .setMaterialNodes(let material, let images, _):
                try next.replaceMaterialNodes(with: material, images: images)
                try validateMaterial(material, in: next)

            case .requireRevision(let document, let revision):
                guard next.documentID == document, next.revision == revision else {
                    throw PolyCoreError.invalidOperation("The document changed. Review this request against the current revision.")
                }
            case .selectObjects(let ids):
                guard Set(ids).count == ids.count, ids.allSatisfy({ next.objects[$0] != nil }) else {
                    throw PolyCoreError.invalidOperation("Selection contains a missing or repeated object.")
                }
                nextSelection = SelectionState(selectedObjectIDs: ids, activeObjectID: ids.last)

            case .batch:
                throw PolyCoreError.invalidOperation("Expected an individual document command.")
            }

            diagnostics += next.reconcileCurveLinks(from: snapshot)

            if let data = next.unknownOptionalJSON["manifest:sourceInventory"],
               snapshot.unknownOptionalJSON["manifest:sourceInventory"] != data || snapshot.images != next.images {
                struct Links: Decodable {
                    struct Entry: Decodable { let imageID: ImageID; let sha256: String }
                    let images: [Entry]
                }
                guard let links = try? JSONDecoder().decode(Links.self, from: data),
                      !links.images.isEmpty,
                      links.images.allSatisfy({ next.images[$0.imageID]?.sha256 == $0.sha256 }) else {
                    throw PolyCoreError.invalidOperation("Make linked images local before replacing or removing them.")
                }
            }
            switch command {
            case .addObject(let object, _, _), .addGeometry(let object, _):
                if !object.constraints.isEmpty {
                    try next.validateCurveTargets()
                    try next.validateChildOf()
                }
            case .addConstraint(_, let c), .updateConstraint(_, let c):
                if case .followCurve = c.kind { try next.validateCurveTargets() }
            case .convertGeometry, .reviseGeometry, .deleteObjects:
                if !snapshot.geometrySources.isEmpty { try next.validateCurveTargets() }
            default: break
            }
            switch command {
            case .createSkeleton, .updateSkeleton, .deleteObjects, .convertGeometry, .reviseGeometry: try next.validateRigTargets()
            default: break
            }
            switch command {
            case .addConstraint, .updateConstraint, .removeConstraint, .changeAttachments, .deleteObjects, .reparentObject, .arrangeScene, .duplicateObjects:
                try next.validateChildOf()
            default: break
            }
            switch command {
            case .addObject, .addGeometry, .addConstraint, .updateConstraint, .removeConstraint, .changeAttachments, .deleteObjects, .reparentObject, .arrangeScene,
                 .duplicateObjects, .updateSkeleton, .deleteSkeleton, .setIKConstraint, .applyLibrary:
                try next.validateBoneAttachments()
            default: break
            }
            switch command {
            case .setSceneLayout, .addObject, .addGeometry, .convertGeometry, .moveObjectToCollection, .arrangeScene, .reparentCollection, .reparentObject, .changeAttachments, .deleteObjects:
                try next.sceneLayout?.validate(collections: next.collections, objects: next.objects)
            default: break
            }
            if snapshot.sceneLayout != next.sceneLayout || (next.sceneLayout != nil && snapshot.collections != next.collections) {
                nextSelection.prune(validObjectIDs: Set(nextSelection.selectedObjectIDs.filter {
                    next.effectiveViewportVisible(objectID: $0) && !next.effectiveLocked(objectID: $0)
                }))
            }
            if next.clips.values.contains(where: { $0.action != nil }) {
                switch command {
                case .deleteObjects, .deleteSkeleton, .deleteKeyframes, .insertKeyframe, .moveKeyframes, .scaleKeyframes, .updateKeyframeTangents:
                    for id in next.clips.keys { next.clips[id]?.pruneDeletedHandles() }
                default: break
                }
                try next.validateActions()
            }
            if !next.sculpts.isEmpty {
                for (id, sculpt) in next.sculpts {
                    if let cage = next.meshes[id], cage.contentHashHex != sculpt.cageHash {
                        next.sculpts[id] = try MultiresSculpt(cage: cage, record: sculpt.record)
                    }
                }
                try next.validateSculpts()
            }
            if !next.shaderAOVs.isEmpty {
                try ShaderAOV.validate(next.shaderAOVs, materials: next.materials)
            }
            if next.objects.values.contains(where: { $0.gameAsset != nil }) { try next.validateGameAssets() }
            next.reconcileNodeGroups()
            next.pruneAssets()
            next.pruneKeySets()
            next.separateGroupsOfNewObjects(since: snapshot)
            if next.usesPhysics {
                next.prunePhysics()
                try next.validatePhysics()
            }
            if next.usesEffects {
                next.pruneEffects()
                try next.validateEffects()
            }
            if next.usesVolumes {
                next.pruneVolumes(before: snapshot)
                try next.validateVolumes()
            }
            if !next.meshCaches.isEmpty { next.meshCaches = next.meshCaches.filter { next.objects[$0.key]?.kind.meshData != nil } }
            if next.reconcileSurfaceWear() { try next.validateSurfaceWear() }
            if !next.paintStacks.isEmpty { try next.reconcilePaintLayers(from: snapshot, command: command) }
            if let animation = next.propertyAnimation {
                let followed = next.followingGeometryInputs(animation)
                if followed != animation { next.propertyAnimation = followed }
            }
            try next.propertyAnimation?.validate(in: next)
            try next.protectCADParts(from: snapshot)
            next.keepIsolation(from: snapshot)
            nextSelection.dropHiddenComponents(in: next)
            if !isPart { next.settleLinkedColors(since: snapshot) }
            if !isPart { next.bringBackSkin(since: snapshot) }
            next.revision = nextRevision ?? (snapshot.revision + 1)
            let deltaBytes: Int
            if case .paintTiles(_, let patches) = command {
                deltaBytes = patches.reduce(0) { $0 + $1.estimatedBytes }
            } else if case .setPaintLayers(let change) = command {
                deltaBytes = PaintLayersDelta(change: change, before: snapshot, after: next).estimatedBytes
            } else if case .editCurves(let id, _) = command {
                deltaBytes = next.curveEditBytes(from: snapshot, clipID: id)
            } else {
                deltaBytes = estimateDeltaBytes(from: snapshot, to: next)
            }
            let label = command.undoLabel
            let inverse = InversePatch(
                label: label,
                previousSnapshot: snapshot,
                previousSelection: selection,
                affectedObjectIDs: affectedObjectIDs
            )
            return .success(TransactionOutcome(
                snapshot: next,
                selection: nextSelection,
                inversePatch: inverse,
                label: label,
                estimatedDeltaBytes: deltaBytes,
                diagnostics: diagnostics,
                createdObjectIDs: createdObjectIDs
            ))
        } catch let error as PolyCoreError {
            return .failure(error)
        } catch let error as TransformError {
            return .failure(.invalidTransform(error))
        } catch {
            return .failure(.invalidOperation(error.localizedDescription))
        }
    }

    // MARK: - Validation Helpers

    private static func requireMeshConversion(_ id: MeshID, in scene: DocumentSnapshot) throws {
        guard scene.geometrySources[id] == nil else {
            throw PolyCoreError.invalidOperation("Convert a copy to mesh before baking or editing vertices.")
        }
    }

    private static func ensureUnlocked(_ objectID: ObjectID, in snapshot: DocumentSnapshot) throws {
        if snapshot.effectiveLocked(objectID: objectID) {
            throw PolyCoreError.objectLocked(objectID)
        }
    }

    private static func validateTransform(_ transform: Transform, previous: Transform? = nil) throws -> Transform {
        do {
            // Normalizing an already unit-length quaternion again can perturb it
            // by an ulp on every unrelated position or scale edit.
            if previous?.rotation == transform.rotation, abs(transform.rotation.length - 1) <= 8 * Double.ulpOfOne {
                try transform.validate()
                return transform
            }
            return try transform.normalized()
        } catch let err as TransformError {
            throw PolyCoreError.invalidTransform(err)
        }
    }

    private static func validateMaterial(_ mat: MaterialResource, in snapshot: DocumentSnapshot) throws {
        try mat.validateSurface()
        guard mat.baseColorFactor.isFinite,
              mat.metallicFactor.isFinite, (0.0...1.0).contains(mat.metallicFactor),
              mat.roughnessFactor.isFinite, (0.0...1.0).contains(mat.roughnessFactor),
              mat.normalScale.isFinite, mat.normalScale >= 0.0,
              mat.occlusionStrength.isFinite, (0.0...1.0).contains(mat.occlusionStrength),
              mat.emissiveFactor.isFinite
        else {
            throw PolyCoreError.invalidOperation("Material factors must be finite and within valid ranges.")
        }
        if case .mask(let cutoff) = mat.alphaMode {
            guard cutoff.isFinite, (0.0...1.0).contains(cutoff) else {
                throw PolyCoreError.invalidOperation("Alpha mask cutoff must be in [0, 1].")
            }
        }
        if mat.allTextureBindings.contains(where: { $0.uvLayerID != nil }) {
            for obj in snapshot.objects.values {
                if let mesh = obj.kind.meshData, mesh.materialSlots.contains(mat.id) {
                    try snapshot.meshes[mesh.meshID]?.requireLayerReferences(mat)
                }
            }
        }
        for imgID in mat.referencedImageIDs where snapshot.images[imgID] == nil {
            throw PolyCoreError.imageNotFound(imgID)
        }
    }

    private static func validateModifier(_ mod: ModifierSpec) throws {
        switch mod.kind {
        case .mirror(_, _, let tol, _):
            guard tol.isFinite && tol >= 0.0 else {
                throw PolyCoreError.invalidOperation("Mirror weld tolerance must be finite and non-negative.")
            }
        case .array(let count, let offset, let rot, let scale, let relative):
            guard (1...MeshBudget.arrayCopies).contains(count) else {
                throw PolyCoreError.invalidOperation("Array modifier count must be between 1 and \(MeshBudget.arrayCopies).")
            }
            guard offset.isFinite, relative?.isFinite != false, rot.isFinite, scale.isFinite,
                  abs(scale.x) >= Transform.minScaleMagnitude,
                  abs(scale.y) >= Transform.minScaleMagnitude,
                  abs(scale.z) >= Transform.minScaleMagnitude
            else {
                throw PolyCoreError.invalidOperation("Array modifier transform values must be finite with non-zero scale.")
            }
        case .bevel(let width, let segments, _, let angleDegrees, let shape):
            guard width.isFinite, width > 0.0, BevelShape.segmentRange.contains(segments), angleDegrees.isFinite, (0.0...180.0).contains(angleDegrees), shape.isValid else {
                throw PolyCoreError.invalidOperation("Bevel modifier requires width > 0, segments in 1...32, a profile in 0...1, and angle in 0...180°.")
            }
        case .solidify(let thickness, let offset, _):
            guard thickness.isFinite, offset.isFinite else {
                throw PolyCoreError.invalidOperation("Solidify parameters must be finite.")
            }
        case .subdivide(let levels, let viewportLevels, _, _):
            guard (0...MeshBudget.subdivisionLevels).contains(levels) else {
                throw PolyCoreError.invalidOperation("Subdivide levels must be in 0...\(MeshBudget.subdivisionLevels).")
            }
            if let vp = viewportLevels, !(0...MeshBudget.subdivisionLevels).contains(vp) {
                throw PolyCoreError.invalidOperation("Subdivide viewport levels must be in 0...\(MeshBudget.subdivisionLevels).")
            }
        case .simpleDeform(_, _, let angleDegrees, let factor):
            guard angleDegrees.isFinite, (-720.0...720.0).contains(angleDegrees) else {
                throw PolyCoreError.invalidOperation("SimpleDeform angle must be finite in -720...720°.")
            }
            guard factor.isFinite, (-0.95...4.0).contains(factor) else {
                throw PolyCoreError.invalidOperation("SimpleDeform taper factor must be finite in -0.95...4.0.")
            }
        case .displace(let strength, let scale, let octaves, _):
            guard strength.isFinite, abs(strength) <= 20.0 else {
                throw PolyCoreError.invalidOperation("Displace strength must be finite and within [-20, 20] m.")
            }
            guard scale.isFinite, scale > 1e-4, scale <= 1000.0 else {
                throw PolyCoreError.invalidOperation("Displace noise scale must be finite in (1e-4, 1000].")
            }
            guard (1...8).contains(octaves) else {
                throw PolyCoreError.invalidOperation("Displace octaves must be in 1...8.")
            }
        case .surface(let operation):
            try operation.validate()
        case .boolean:
            break
        case .remesh(let voxelSize, let maxResolution):
            guard voxelSize.isFinite, voxelSize > 1e-4, voxelSize <= 10.0, (16...192).contains(maxResolution) else {
                throw PolyCoreError.invalidOperation("Remesh requires voxelSize in (0.0001, 10.0] and maxResolution in 16...192.")
            }
        case .decimate(let ratio, _):
            guard ratio.isFinite, ratio >= 0.02, ratio <= 1.0 else {
                throw PolyCoreError.invalidOperation("Decimate ratio must be in [0.02, 1.0].")
            }
        case .smooth(let factor, let iterations):
            guard factor.isFinite, (0.0...1.0).contains(factor), (1...50).contains(iterations) else {
                throw PolyCoreError.invalidOperation("Smooth requires factor in [0, 1] and iterations in 1...50.")
            }
        case .wireframe(let thickness, _):
            guard thickness.isFinite, thickness > 1e-4, thickness <= 2.0 else {
                throw PolyCoreError.invalidOperation("Wireframe thickness must be in (0.0001, 2.0] m.")
            }
        case .screw(let angleDegrees, let steps, let screwOffset, _):
            guard angleDegrees.isFinite, abs(angleDegrees) <= 3600.0, (3...128).contains(steps), screwOffset.isFinite, abs(screwOffset) <= 100.0 else {
                throw PolyCoreError.invalidOperation("Spin requires angle in [-3600, 3600]°, steps in 3...128, and finite offset.")
            }
        case .hairStrands(let count, let length, let rootRadius, let segments, let gravity, let curl, _, _):
            guard (4...2500).contains(count), length.isFinite, length > 0.01, rootRadius.isFinite, rootRadius > 0.001, (2...8).contains(segments), gravity.isFinite, curl.isFinite else {
                throw PolyCoreError.invalidOperation("Hair strands require count 4..2500, positive length/radius, and segments 2..8.")
            }
        case .particleEmitter(_, let count, let speed, let spreadDegrees, let gravity, let particleSize, let lifetime, _, _):
            guard (4...1200).contains(count), speed.isFinite, spreadDegrees.isFinite, gravity.isFinite, particleSize.isFinite, particleSize > 0.002, lifetime.isFinite, lifetime > 0.1 else {
                throw PolyCoreError.invalidOperation("Particle emitter requires count 4..1200, positive size/lifetime, and finite physics parameters.")
            }
        }
    }

    private static func validateCamera(_ camera: CameraData) throws {
        guard camera.nearClip.isFinite, camera.farClip.isFinite, camera.nearClip > 0, camera.farClip > camera.nearClip else {
            throw PolyCoreError.invalidOperation("Camera clip planes must satisfy 0 < near < far.")
        }
        switch camera.projection {
        case .perspective(let fl):
            guard fl.isFinite && fl > 0.1 else {
                throw PolyCoreError.invalidOperation("Camera focal length must be > 0.1 mm.")
            }
        case .orthographic(let w):
            guard w.isFinite && w > 1e-4 else {
                throw PolyCoreError.invalidOperation("Orthographic camera width must be positive.")
            }
        }
        try camera.optics.validate()
        try camera.viewfinder.validate()
    }

    private static func validateLight(_ light: LightData) throws {
        guard light.color.isFinite, light.intensity.isFinite, light.intensity >= 0.0 else {
            throw PolyCoreError.invalidOperation("Light color must be finite and intensity >= 0.")
        }
        try light.shaping.validate()
        if let r = light.range, !(r.isFinite && r > 0.0) {
            throw PolyCoreError.invalidOperation("Light range must be finite and positive.")
        }
        if case .spot(let inner, let outer) = light.kind {
            guard inner.isFinite, outer.isFinite, inner >= 0.0, outer <= 90.0, inner <= outer else {
                throw PolyCoreError.invalidOperation("Spot light cones must satisfy 0 <= inner <= outer <= 90°.")
            }
        }
        if case .area(let width, let height) = light.kind {
            guard width.isFinite, height.isFinite, width > 1e-4, height > 1e-4 else {
                throw PolyCoreError.invalidOperation("Area light width and height must be finite and positive.")
            }
        }
    }

    private static func validateClip(_ clip: AnimationClip) throws {
        guard (TimeClock.minFPS...TimeClock.maxFPS).contains(clip.fps) else {
            throw PolyCoreError.invalidAnimationParameter("Clip fps must be in \(TimeClock.minFPS)...\(TimeClock.maxFPS).")
        }
        guard clip.endFrame >= clip.startFrame else {
            throw PolyCoreError.invalidAnimationParameter("Clip endFrame must be >= startFrame.")
        }
        if let terminal = clip.terminalKeyFrame, terminal < clip.endFrame {
            throw PolyCoreError.invalidAnimationParameter("Terminal key frame must be >= endFrame.")
        }
        for track in clip.tracks where track.target.expectedComponentCount == 4 && !track.extrapolation.worksOnRotation {
            throw PolyCoreError.invalidAnimationParameter("Rotation cannot use \(track.extrapolation.displayName). Choose Constant, Cycle or Ping-Pong.")
        }
    }

    /// `present` is what the clip has already. It may name a foot that is missing, so that an edit of something else does not lose it.
    private static func checkedHeels(_ heels: [BlockHeel], in snapshot: DocumentSnapshot, beside present: [BlockHeel] = []) throws -> [BlockHeel] {
        // An older version can leave an armature in here that is gone.
        let known = heels.filter { snapshot.skeletons[$0.rig] != nil }, new = known.filter { !present.contains($0) }
        guard snapshot.standing(new).count == new.count else { throw PolyCoreError.invalidOperation("What a block heel added names a foot that its armature does not have.") }
        guard BlockHeel.areValid(known) else {
            throw PolyCoreError.invalidAnimationParameter("What a block heel added has to be finite ways and turns, and the same foot, key or time cannot have two different ones.")
        }
        return known
    }

    /// What gets a key has to exist and must not be locked.
    private static func requireKeyTarget(_ target: TrackTarget, in snapshot: DocumentSnapshot) throws {
        switch target {
        case .jointTranslation(let rig, let joint), .jointRotation(let rig, let joint), .jointScale(let rig, let joint):
            guard snapshot.skeletons[rig]?.joints.contains(where: { $0.id == joint }) == true else {
                throw PolyCoreError.invalidOperation("Target skeleton/joint not found.")
            }
        default:
            guard let object = snapshot.objects[target.objectID] else { throw PolyCoreError.objectNotFound(target.objectID) }
            if case .shapeKeyWeight(_, let key) = target, object.kind.meshData?.shapeKeys.contains(where: { $0.id == key }) != true {
                throw PolyCoreError.invalidOperation("‘\(object.name)’ has no such shape key.")
            }
            try ensureUnlocked(target.objectID, in: snapshot)
        }
    }

    private static func validateRotationCurve(_ key: Keyframe) throws {
        guard key.interpolation != .cubicHermite else {
            throw PolyCoreError.invalidAnimationParameter("Quaternion rotation tracks support Step and Linear interpolation only.")
        }
        for tangent in [key.inTangent, key.outTangent].compactMap({ $0 }) {
            guard tangent.count == 4, tangent.allSatisfy(\.isFinite) else {
                throw PolyCoreError.invalidAnimationParameter("Rotation tangents need four finite components.")
            }
        }
    }

    private static func validateAndNormalizeKeyframe(_ key: Keyframe, for target: TrackTarget) throws -> Keyframe {
        guard key.value.isFinite else {
            throw PolyCoreError.invalidAnimationParameter("Keyframe value contains non-finite numbers.")
        }
        guard key.value.matches(target: target) else {
            throw PolyCoreError.invalidAnimationParameter("Keyframe value type does not match track target.")
        }
        var out = key
        switch (target, key.value) {
        case (.objectScale, .vec3(let s)), (.jointScale, .vec3(let s)):
            if abs(s.x) < Transform.minScaleMagnitude || abs(s.y) < Transform.minScaleMagnitude || abs(s.z) < Transform.minScaleMagnitude {
                throw PolyCoreError.invalidTransform(.degenerateScale(axis: "XYZ", magnitude: min(abs(s.x), min(abs(s.y), abs(s.z))), minimum: Transform.minScaleMagnitude))
            }
        case (.objectRotation, .quat(let q)), (.jointRotation, .quat(let q)):
            guard let norm = q.normalized() else {
                throw PolyCoreError.invalidTransform(.invalidRotation)
            }
            try validateRotationCurve(key)
            out.value = .quat(norm)
        case (.shapeKeyWeight, .scalar(let w)):
            guard w.isFinite && ShapeKey.limits.contains(w) else {
                throw PolyCoreError.invalidAnimationParameter("Shape key weight must be in [-10, 10].")
            }
        case (.cameraFocalLength, .scalar(let fl)):
            guard fl > 0.1 else {
                throw PolyCoreError.invalidAnimationParameter("Camera focal length key must be > 0.1 mm.")
            }
        case (.lightIntensity, .scalar(let intensity)):
            guard intensity >= 0.0 else {
                throw PolyCoreError.invalidAnimationParameter("Light intensity key must be >= 0.")
            }
        default:
            break
        }
        return out
    }

    private static func validateNoZeroCrossingScale(_ track: AnimationTrack) throws {
        let keys = track.keyframes.sorted { $0.tick < $1.tick }
        guard keys.count >= 2 else { return }
        for i in 0..<(keys.count - 1) {
            if case .vec3(let a) = keys[i].value, case .vec3(let b) = keys[i + 1].value {
                if (a.x * b.x) <= 0.0 || (a.y * b.y) <= 0.0 || (a.z * b.z) <= 0.0 {
                    throw PolyCoreError.scaleCrossesZero(trackID: track.id)
                }
            }
        }
    }

    /// Moves the chosen keyframes of every track to `newTick(oldTick)`, which returns nil when out of range.
    private static func retimeKeyframes(
        _ keyIDs: Set<KeyID>,
        in clip: inout AnimationClip,
        replaceCollisions: Bool,
        newTick: (Int64) -> Int64?
    ) throws {
        var found = false
        for i in clip.tracks.indices {
            var track = clip.tracks[i]
            var kept = track.keyframes.filter { !keyIDs.contains($0.id) }
            guard kept.count < track.keyframes.count else { continue }
            found = true
            var retimed: [Int64: Keyframe] = [:]
            for var key in track.keyframes where keyIDs.contains(key.id) {
                guard let tick = newTick(key.tick) else {
                    throw PolyCoreError.invalidAnimationParameter("Keyframe tick overflow.")
                }
                key.tick = tick
                guard retimed.updateValue(key, forKey: tick) == nil || replaceCollisions else {
                    throw PolyCoreError.keyframeCollision(trackID: track.id, tick: tick)
                }
            }
            if replaceCollisions {
                kept.removeAll { retimed[$0.tick] != nil }
            } else if let collision = kept.first(where: { retimed[$0.tick] != nil }) {
                throw PolyCoreError.keyframeCollision(trackID: track.id, tick: collision.tick)
            }
            track.keyframes = (kept + retimed.values).sorted { $0.tick < $1.tick }
            if case .objectScale = track.target {
                try validateNoZeroCrossingScale(track)
            }
            if case .objectRotation = track.target {
                track.keyframes = enforceQuaternionContinuity(track.keyframes)
            }
            clip.tracks[i] = track
        }
        guard found else { throw PolyCoreError.keyframeNotFound(keyIDs.first!) }
    }

    private static func enforceQuaternionContinuity(_ keys: [Keyframe]) -> [Keyframe] {
        var result = keys.sorted { $0.tick < $1.tick }
        var previous: Quatd?
        for i in result.indices {
            if case .quat(let q) = result[i].value {
                let norm = q.normalized() ?? .identity
                let adjusted = previous.map { norm.ensuredSignContinuity(relativeTo: $0) } ?? norm
                result[i].value = .quat(adjusted)
                previous = adjusted
            }
        }
        return result
    }

    static func makeUniqueObjectName(base: String, in snapshot: DocumentSnapshot) -> String {
        NumberedName.unused(base, among: Set(snapshot.objects.values.map(\.name)))
    }

    private static func orderedUnique<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        return items.filter { seen.insert($0).inserted }
    }

    /// What one step has to keep beyond the scene itself. What it adds is in the scene already, and once a later step
    /// takes that away or changes it, that step counts it. So only what this step replaces or removes takes extra room.
    static func estimateReplacedBytes(from before: DocumentSnapshot, to after: DocumentSnapshot) -> Int {
        var rest = after
        rest.meshes = after.meshes.filter { before.meshes[$0.key] != nil }
        rest.images = after.images.filter { before.images[$0.key] != nil }
        rest.sculpts = after.sculpts.filter { before.sculpts[$0.key] != nil }
        rest.geometrySources = after.geometrySources.filter { before.geometrySources[$0.key] != nil }
        rest.grooms = after.grooms.filter { before.grooms[$0.key] != nil }
        rest.paintStacks = after.paintStacks.filter { before.paintStacks[$0.key] != nil }
        rest.meshMotions = after.meshMotions.filter { before.meshMotions[$0.key] != nil }
        rest.volumeBakes = after.volumeBakes.filter { before.volumeBakes[$0.key] != nil }
        rest.meshCaches = after.meshCaches.filter { before.meshCaches[$0.key] != nil }
        return estimateDeltaBytes(from: before, to: rest)
    }

    static func estimateDeltaBytes(from before: DocumentSnapshot, to after: DocumentSnapshot) -> Int {
        var bytes = 512 // base snapshot struct + selection delta overhead

        if before.sequenceTimeline != after.sequenceTimeline {
            bytes += (try? before.sequenceTimeline?.encoded().count) ?? 0
            bytes += (try? after.sequenceTimeline?.encoded().count) ?? 0
        }
        for id in Set(before.sculpts.keys).union(after.sculpts.keys) where before.sculpts[id] != after.sculpts[id] {
            bytes += before.sculpts[id]?.record.memoryBytes ?? 0
            bytes += after.sculpts[id]?.record.memoryBytes ?? 0
        }
        for id in Set(before.geometrySources.keys).union(after.geometrySources.keys)
            where before.geometrySources[id] != after.geometrySources[id] {
            bytes += (before.geometrySources[id]?.estimatedBytes ?? 0) + (after.geometrySources[id]?.estimatedBytes ?? 0)
        }

        if before.textBlocks != after.textBlocks {
            bytes += before.textBlocks.reduce(0) { $0 + $1.byteCount }
            bytes += after.textBlocks.reduce(0) { $0 + $1.byteCount }
        }
        if before.referencePictures != after.referencePictures {
            bytes += (before.referencePictures.count + after.referencePictures.count) * 256
        }
        if before.palettes != after.palettes { bytes += 8192 * (before.palettes.count + after.palettes.count) }
        if before.keySets != after.keySets { bytes += (before.keySets + after.keySets).reduce(0) { $0 + 128 + $1.targets.count * 40 } }
        if before.nodeGroups != after.nodeGroups { bytes += 4096 * (before.nodeGroups.count + after.nodeGroups.count) }
        if before.assets != after.assets { bytes += (before.assets.count + after.assets.count) * 512 }
        if before.drawing != after.drawing {
            bytes += (try? before.drawing?.encoded().count) ?? 0
            bytes += (try? after.drawing?.encoded().count) ?? 0
        }
        if before.shaderAOVs != after.shaderAOVs {
            bytes += (before.shaderAOVs.count + after.shaderAOVs.count) * 320
        }
        if before.filmColor != after.filmColor {
            bytes += (before.filmColor?.cube.count ?? 0) + (after.filmColor?.cube.count ?? 0)
        }
        if before.compositeGraph != after.compositeGraph {
            bytes += (try? before.compositeGraph?.encoded().count) ?? 0
            bytes += (try? after.compositeGraph?.encoded().count) ?? 0
        }
        if before.propertyAnimation != after.propertyAnimation {
            bytes += (try? before.propertyAnimation?.encoded().count) ?? 0
            bytes += (try? after.propertyAnimation?.encoded().count) ?? 0
        }
        if before.tracking != after.tracking {
            bytes += (try? before.tracking?.encoded().count) ?? 0
            bytes += (try? after.tracking?.encoded().count) ?? 0
        }
        for id in Set(before.grooms.keys).union(after.grooms.keys) where before.grooms[id] != after.grooms[id] {
            for case let groom? in [before.grooms[id], after.grooms[id]] {
                bytes += groom.guides.count * MemoryLayout<GroomGuide>.stride
                bytes += groom.segmentCount / (groom.children + 1) * MemoryLayout<SIMD3<Float>>.stride
            }
        }
        for id in Set(before.paintStacks.keys).union(after.paintStacks.keys) where before.paintStacks[id] != after.paintStacks[id] {
            bytes += (before.paintStacks[id]?.storedBytes ?? 0) + (after.paintStacks[id]?.storedBytes ?? 0)
        }
        for id in Set(before.meshMotions.keys).union(after.meshMotions.keys) where before.meshMotions[id] != after.meshMotions[id] {
            bytes += (before.meshMotions[id]?.byteCount ?? 0) + (after.meshMotions[id]?.byteCount ?? 0)
        }
        for id in Set(before.volumeBakes.keys).union(after.volumeBakes.keys) where before.volumeBakes[id] != after.volumeBakes[id] {
            // Undo keeps one of the two. The document itself holds the other.
            bytes += max(before.volumeBakes[id]?.byteCount ?? 0, after.volumeBakes[id]?.byteCount ?? 0)
        }
        for id in Set(before.meshCaches.keys).union(after.meshCaches.keys) where before.meshCaches[id]?.motion != after.meshCaches[id]?.motion {
            bytes += (before.meshCaches[id]?.motion.byteCount ?? 0) + (after.meshCaches[id]?.motion.byteCount ?? 0)
        }
        if before.physics != after.physics {
            bytes += ((before.physics?.joints.count ?? 0) + (after.physics?.joints.count ?? 0)) * 256
        }
        if before.shatterGroups != after.shatterGroups {
            bytes += (before.shatterGroups + after.shatterGroups).reduce(0) { $0 + 64 + $1.bonds.count * MemoryLayout<ShatterGroup.Bond>.stride }
        }
        if before.libraryLinks != after.libraryLinks {
            bytes += (try? LibraryCoding.data(before.libraryLinks).count) ?? 0
            bytes += (try? LibraryCoding.data(after.libraryLinks).count) ?? 0
        }
        if before.sceneLayout != after.sceneLayout {
            bytes += (try? before.sceneLayout?.encoded().count) ?? 0
            bytes += (try? after.sceneLayout?.encoded().count) ?? 0
        }
        // Account for changed/added/removed meshes
        let allMeshIDs = Set(before.meshes.keys).union(after.meshes.keys)
        for mid in allMeshIDs {
            let bMesh = before.meshes[mid]
            let aMesh = after.meshes[mid]
            switch (bMesh, aMesh) {
            case (nil, let a?):
                bytes += max(a.estimatedMemoryBytes, 256)
            case (let b?, nil):
                bytes += max(b.estimatedMemoryBytes, 256)
            case (let b?, let a?):
                if b.rawRef != a.rawRef {
                    bytes += max(b.estimatedMemoryBytes, 256) + max(a.estimatedMemoryBytes, 256)
                }
            case (nil, nil):
                break
            }
        }

        // Account for changed/added/removed images
        let allImageIDs = Set(before.images.keys).union(after.images.keys)
        for iid in allImageIDs {
            let bImg = before.images[iid]
            let aImg = after.images[iid]
            if bImg?.sha256 != aImg?.sha256 {
                bytes += (bImg?.encodedBytes.count ?? 0) + (aImg?.encodedBytes.count ?? 0)
            }
        }

        return bytes
    }
}
