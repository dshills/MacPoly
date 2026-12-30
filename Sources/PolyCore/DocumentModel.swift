import Foundation
import CryptoKit
import simd

// MARK: - Scene Hierarchy Types (SCN-02)

public struct CollectionNode: Sendable, Hashable, Codable, Identifiable {
    public let id: CollectionID
    public var name: String
    public var parentID: CollectionID?
    public var childCollectionIDs: [CollectionID]
    public var objectIDs: [ObjectID]
    public var viewportVisible: Bool
    public var renderVisible: Bool
    public var locked: Bool

    public init(
        id: CollectionID = CollectionID(),
        name: String,
        parentID: CollectionID? = nil,
        childCollectionIDs: [CollectionID] = [],
        objectIDs: [ObjectID] = [],
        viewportVisible: Bool = true,
        renderVisible: Bool = true,
        locked: Bool = false
    ) {
        self.id = id
        self.name = name
        self.parentID = parentID
        self.childCollectionIDs = childCollectionIDs
        self.objectIDs = objectIDs
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
        self.locked = locked
    }
}

public struct MeshObjectData: Sendable, Hashable, Codable {
    public var meshID: MeshID
    public var materialSlots: [MaterialID?]
    public var modifiers: [ModifierSpec]
    /// Optional skeletal skin binding (V1.5 / Track A).
    public var skinBinding: MeshSkinBinding?
    /// Optional morph targets / shape keys (V1.5 / Track A).
    public var shapeKeys: [ShapeKey]
    /// Sliders beside a face that set several shape keys at once.
    public var faceControls: [FaceControl]
    /// Set when the face blinks by itself.
    public var blinking: Blinking?
    /// Optional procedural geometry node graph (V1.6 / Track C).
    public var geometryGraph: GeometryNodeGraph? {
        get { graphApart.value }
        set { graphApart = Apart(newValue) }
    }
    private var graphApart: Apart<GeometryNodeGraph>
    /// Named areas that modifiers and other tools can work on.
    public var vertexGroups: [VertexGroup]

    public init(
        meshID: MeshID,
        materialSlots: [MaterialID?] = [nil],
        modifiers: [ModifierSpec] = [],
        skinBinding: MeshSkinBinding? = nil,
        shapeKeys: [ShapeKey] = [],
        faceControls: [FaceControl] = [],
        blinking: Blinking? = nil,
        geometryGraph: GeometryNodeGraph? = nil,
        vertexGroups: [VertexGroup] = []
    ) {
        self.vertexGroups = vertexGroups
        self.meshID = meshID
        self.materialSlots = materialSlots
        self.modifiers = modifiers
        self.skinBinding = skinBinding
        self.shapeKeys = shapeKeys
        self.faceControls = faceControls
        self.blinking = blinking
        self.graphApart = Apart(geometryGraph)
    }

    public static let maxMaterialSlots = 4096

    /// Appends empty slots until `index` is valid.
    mutating func extendMaterialSlots(toInclude index: Int) throws {
        guard index >= 0, index < max(Self.maxMaterialSlots, materialSlots.count) else {
            throw PolyCoreError.invalidOperation("Material slot index must be in 0..<\(Self.maxMaterialSlots).")
        }
        if index >= materialSlots.count {
            materialSlots.append(contentsOf: repeatElement(nil, count: index + 1 - materialSlots.count))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case meshID, materialSlots, modifiers, skinBinding, shapeKeys, faceControls, blinking, geometryGraph, vertexGroups
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meshID = try c.decode(MeshID.self, forKey: .meshID)
        materialSlots = try c.decode([MaterialID?].self, forKey: .materialSlots)
        modifiers = try c.decode([ModifierSpec].self, forKey: .modifiers)
        skinBinding = try c.decodeIfPresent(MeshSkinBinding.self, forKey: .skinBinding)
        shapeKeys = try c.decodeIfPresent([ShapeKey].self, forKey: .shapeKeys) ?? []
        faceControls = try c.decodeIfPresent([FaceControl].self, forKey: .faceControls) ?? []
        blinking = try c.decodeIfPresent(Blinking.self, forKey: .blinking)
        graphApart = Apart(try c.decodeIfPresent(GeometryNodeGraph.self, forKey: .geometryGraph))
        vertexGroups = try c.decodeIfPresent([VertexGroup].self, forKey: .vertexGroups) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(meshID, forKey: .meshID)
        try c.encode(materialSlots, forKey: .materialSlots)
        try c.encode(modifiers, forKey: .modifiers)
        try c.encodeIfPresent(skinBinding, forKey: .skinBinding)
        try c.encode(shapeKeys, forKey: .shapeKeys)
        // Left out when empty, so older data and its hashes stay as they were.
        if !faceControls.isEmpty { try c.encode(faceControls, forKey: .faceControls) }
        try c.encodeIfPresent(blinking, forKey: .blinking)
        try c.encodeIfPresent(geometryGraph, forKey: .geometryGraph)
        if !vertexGroups.isEmpty { try c.encode(vertexGroups, forKey: .vertexGroups) }
    }
}

public enum ObjectKind: Sendable, Hashable, Codable {
    case mesh(MeshObjectData)
    case empty
    /// Kept apart, because every object is as large as the largest kind, and debug builds hold many copies on the stack.
    indirect case camera(CameraData)
    case light(LightData)

    public var meshData: MeshObjectData? {
        if case .mesh(let d) = self { return d }
        return nil
    }

    public var cameraData: CameraData? {
        if case .camera(let c) = self { return c }
        return nil
    }

    public var lightData: LightData? {
        if case .light(let l) = self { return l }
        return nil
    }
}

/// A value that few objects have, kept by reference. Every object is copied often, and debug builds hold many copies on the stack.
private indirect enum Apart<Value: Sendable & Hashable>: Sendable, Hashable {
    case none
    case some(Value)

    init(_ value: Value?) { self = value.map(Apart.some) ?? .none }

    var value: Value? {
        if case .some(let value) = self { return value }
        return nil
    }
}

/// What hardly any object has, behind one reference together, so that a plain object pays 8 bytes for all of it.
/// Something new that few objects need belongs here: a line in this list, and a property like `hair` in `SceneObject`.
private struct RareParts: Sendable, Hashable {
    // Each by its own reference as well, so that reading one never copies the others.
    var force: Apart<ForceField> = .none
    var hair: Apart<HairStyle> = .none
    var garment: Apart<Garment> = .none
    var source: Apart<ImportSource> = .none
    var figure: Apart<FigureShape> = .none
    var gameSet: Apart<GameSetMember> = .none
    var strap: Apart<Strap> = .none
    var ruffle: Apart<Ruffle> = .none
}

public struct SceneObject: Sendable, Hashable, Codable, Identifiable {
    public let id: ObjectID
    public var name: String
    public var collectionID: CollectionID
    public var parentID: ObjectID?
    public var childOrder: Int
    public var transform: Transform
    public var viewportVisible: Bool
    public var renderVisible: Bool
    public var locked: Bool
    public var kind: ObjectKind
    public var constraints: [ObjectConstraint]
    /// Detail levels and collision for game engines. Nil on ordinary objects.
    public var gameAsset: GameAssetSpec?
    /// Editable wear and dirt. The slots hold the generated materials, this holds the originals.
    public var surfaceWear: SurfaceWear? {
        get { wearApart.value }
        set { wearApart = Apart(newValue) }
    }
    private var wearApart: Apart<SurfaceWear>
    /// How the object takes part in physics. Nil on ordinary objects.
    public var physics: ObjectPhysics? {
        get { physicsApart.value }
        set { physicsApart = Apart(newValue) }
    }
    private var physicsApart: Apart<ObjectPhysics>
    /// Smoke, fire or fog around an empty object. Nil on ordinary objects.
    public var volume: SceneVolume? {
        get { volumeApart.value }
        set { volumeApart = Apart(newValue) }
    }
    private var volumeApart: Apart<SceneVolume>
    /// Particles that this mesh gives off. Nil on ordinary objects.
    public var particles: ParticleEmitter? {
        get { particlesApart.value }
        set { particlesApart = Apart(newValue) }
    }
    private var particlesApart: Apart<ParticleEmitter>
    /// The force that this empty object puts into the scene. Nil on ordinary objects.
    public var forceField: ForceField? {
        get { rare.force.value }
        set { rare.force = Apart(newValue) }
    }
    /// The settings that made this hair, so that they can be changed. Nil on everything else.
    public var hair: HairStyle? {
        get { rare.hair.value }
        set { rare.hair = Apart(newValue) }
    }
    /// The settings that made this piece of clothing, so that it can be fitted again. Nil on everything else.
    public var garment: Garment? {
        get { rare.garment.value }
        set { rare.garment = Apart(newValue) }
    }
    /// The file that this object came from, so that a changed file can replace it. Nil on everything made here.
    public var importSource: ImportSource? {
        get { rare.source.value }
        set { rare.source = Apart(newValue) }
    }
    private var rareApart: Apart<RareParts>
    /// Nothing in it is stored as nothing at all, so that an object whose hair was taken away equals one that never had any.
    private var rare: RareParts {
        get { rareApart.value ?? RareParts() }
        set { rareApart = newValue == RareParts() ? .none : .some(newValue) }
    }
    /// The settings that made this figure, so that its face can be shaped. Nil on everything else.
    public var figure: FigureShape? {
        get { rare.figure.value }
        set { rare.figure = Apart(newValue) }
    }
    /// What this piece of a game set was built from, so that another look can build it again. Nil on everything else.
    public var gameSet: GameSetMember? {
        get { rare.gameSet.value }
        set { rare.gameSet = Apart(newValue) }
    }
    /// The settings that made this strap or lacing, so that it can be laid again. Nil on everything else.
    public var strap: Strap? {
        get { rare.strap.value }
        set { rare.strap = Apart(newValue) }
    }
    /// The settings that gathered this cloth, so that it can be made again. Nil on everything else.
    public var ruffle: Ruffle? {
        get { rare.ruffle.value }
        set { rare.ruffle = Apart(newValue) }
    }

    public init(
        id: ObjectID = ObjectID(),
        name: String,
        collectionID: CollectionID,
        parentID: ObjectID? = nil,
        childOrder: Int = 0,
        transform: Transform = .identity,
        viewportVisible: Bool = true,
        renderVisible: Bool = true,
        locked: Bool = false,
        kind: ObjectKind,
        constraints: [ObjectConstraint] = [],
        gameAsset: GameAssetSpec? = nil,
        surfaceWear: SurfaceWear? = nil,
        physics: ObjectPhysics? = nil,
        volume: SceneVolume? = nil,
        particles: ParticleEmitter? = nil,
        forceField: ForceField? = nil,
        hair: HairStyle? = nil,
        garment: Garment? = nil,
        strap: Strap? = nil,
        importSource: ImportSource? = nil,
        figure: FigureShape? = nil,
        ruffle: Ruffle? = nil,
        gameSet: GameSetMember? = nil
    ) {
        self.id = id
        self.name = name
        self.collectionID = collectionID
        self.parentID = parentID
        self.childOrder = childOrder
        self.transform = transform
        self.viewportVisible = viewportVisible
        self.renderVisible = renderVisible
        self.locked = locked
        self.kind = kind
        self.constraints = constraints
        self.gameAsset = gameAsset
        self.wearApart = Apart(surfaceWear)
        self.physicsApart = Apart(physics)
        self.volumeApart = Apart(volume)
        self.particlesApart = Apart(particles)
        self.rareApart = .none
        rare = RareParts(force: Apart(forceField), hair: Apart(hair), garment: Apart(garment), source: Apart(importSource),
                         figure: Apart(figure), gameSet: Apart(gameSet), strap: Apart(strap), ruffle: Apart(ruffle))
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, collectionID, parentID, childOrder, transform
        case viewportVisible, renderVisible, locked, kind, constraints, gameAsset, surfaceWear, physics, volume
        case particles, forceField, hair, garment, strap, importSource, figure, gameSet, ruffle
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(ObjectID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.collectionID = try c.decode(CollectionID.self, forKey: .collectionID)
        self.parentID = try c.decodeIfPresent(ObjectID.self, forKey: .parentID)
        self.childOrder = try c.decodeIfPresent(Int.self, forKey: .childOrder) ?? 0
        self.transform = try c.decode(Transform.self, forKey: .transform)
        self.viewportVisible = try c.decodeIfPresent(Bool.self, forKey: .viewportVisible) ?? true
        self.renderVisible = try c.decodeIfPresent(Bool.self, forKey: .renderVisible) ?? true
        self.locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        self.kind = try c.decode(ObjectKind.self, forKey: .kind)
        self.constraints = try c.decodeIfPresent([ObjectConstraint].self, forKey: .constraints) ?? []
        self.gameAsset = try c.decodeIfPresent(GameAssetSpec.self, forKey: .gameAsset)
        wearApart = Apart(try c.decodeIfPresent(SurfaceWear.self, forKey: .surfaceWear))
        physicsApart = Apart(try c.decodeIfPresent(ObjectPhysics.self, forKey: .physics))
        volumeApart = Apart(try c.decodeIfPresent(SceneVolume.self, forKey: .volume))
        particlesApart = Apart(try c.decodeIfPresent(ParticleEmitter.self, forKey: .particles))
        rareApart = .none
        rare = RareParts(force: Apart(try c.decodeIfPresent(ForceField.self, forKey: .forceField)),
                         hair: Apart(try c.decodeIfPresent(HairStyle.self, forKey: .hair)),
                         garment: Apart(try c.decodeIfPresent(Garment.self, forKey: .garment)),
                         source: Apart(try c.decodeIfPresent(ImportSource.self, forKey: .importSource)),
                         figure: Apart(try c.decodeIfPresent(FigureShape.self, forKey: .figure)),
                         gameSet: Apart(try c.decodeIfPresent(GameSetMember.self, forKey: .gameSet)),
                         strap: Apart(try c.decodeIfPresent(Strap.self, forKey: .strap)),
                         ruffle: Apart(try c.decodeIfPresent(Ruffle.self, forKey: .ruffle)))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(collectionID, forKey: .collectionID)
        try c.encodeIfPresent(parentID, forKey: .parentID)
        try c.encode(childOrder, forKey: .childOrder)
        try c.encode(transform, forKey: .transform)
        try c.encode(viewportVisible, forKey: .viewportVisible)
        try c.encode(renderVisible, forKey: .renderVisible)
        try c.encode(locked, forKey: .locked)
        try c.encode(kind, forKey: .kind)
        try c.encode(constraints, forKey: .constraints)
        try c.encodeIfPresent(gameAsset, forKey: .gameAsset)
        try c.encodeIfPresent(surfaceWear, forKey: .surfaceWear)
        try c.encodeIfPresent(physics, forKey: .physics)
        try c.encodeIfPresent(volume, forKey: .volume)
        try c.encodeIfPresent(particles, forKey: .particles)
        try c.encodeIfPresent(forceField, forKey: .forceField)
        try c.encodeIfPresent(hair, forKey: .hair)
        try c.encodeIfPresent(garment, forKey: .garment)
        try c.encodeIfPresent(strap, forKey: .strap)
        try c.encodeIfPresent(importSource, forKey: .importSource)
        try c.encodeIfPresent(figure, forKey: .figure)
        try c.encodeIfPresent(gameSet, forKey: .gameSet)
        try c.encodeIfPresent(ruffle, forKey: .ruffle)
    }
}

// MARK: - DocumentSnapshot

public struct DocumentSnapshot: Sendable, Equatable {
    /// Session-only location for resolving relative references. Never serialized or hashed.
    public var packageURL: URL?
    public var documentID: DocumentID
    public var generation: UInt64
    public var revision: UInt64
    public var name: String
    public var displayUnit: LengthUnit
    public var rootCollectionID: CollectionID
    public var collections: [CollectionID: CollectionNode]
    /// Nil preserves the original single scene and its semantic hash.
    public var sceneLayout: SceneLayout?
    public var libraryLinks: [LibraryLink]
    public internal(set) var cadBinding: CADBinding?
    public var textBlocks: [TextBlock]
    public var referencePictures: [ReferencePicture]
    /// Colors that the whole project shares. At most one for now.
    public var palettes: [ProjectPalette] = []
    /// What Insert Keyframe records when one of these sets is picked. Made by the artist.
    public var keySets: [KeySet] = []
    /// Groups of geometry nodes that the library offers, with those inside them. Objects have copies of their own.
    public var nodeGroups: [GeometryNodeGroup] = []
    /// What other projects can use from this one.
    public var assets: [AssetMark]
    public var drawing: DrawingProject?
    public var shaderAOVs: [ShaderAOV]
    public var filmColor: FilmColorConfiguration?
    public var calibratedLighting: Bool
    /// Final pictures reflect light the physically right way. New scenes have it. Files from before keep their look.
    /// Real-world light units bring it along, whatever this says.
    public var realisticSurfaces: Bool
    public var compositeGraph: CompositeGraph?
    public var propertyAnimation: PropertyAnimation?
    public var tracking: TrackingProject?
    public var grooms: [ObjectID: GroomResource]
    /// Paint layers of materials. The materials show their flattened result.
    public var paintStacks: [MaterialID: PaintStack]
    /// Physics settings and joints. Nil until physics is first used.
    public var physics: ScenePhysics?
    /// Solved cloth and soft bodies. They play with the clip in `physics.result`.
    public var meshMotions: [ObjectID: MeshMotion]
    /// What holds the pieces of shattered objects together.
    public var shatterGroups: [ShatterGroup]
    /// Baked smoke and fire. They play at their own frames, whichever clip is active.
    public var volumeBakes: [ObjectID: VolumeBake]
    /// Recorded or imported points. They play with the timeline, whichever clip is active.
    public var meshCaches: [ObjectID: MeshCache]
    public var objects: [ObjectID: SceneObject]
    public var objectOrder: [ObjectID]
    public var meshes: [MeshID: MeshHandle]
    public var meshNames: [MeshID: String]
    public var sculpts: [MeshID: MultiresSculpt]
    public var geometrySources: [MeshID: GeometrySource]
    public var materials: [MaterialID: MaterialResource]
    public var images: [ImageID: ImageResource]
    public var clips: [ClipID: AnimationClip]
    public var skeletons: [SkeletonID: SkeletonResource]
    public var environment: EnvironmentSettings
    public var renderSettings: RenderSettings
    public var sequenceTimeline: SequenceTimeline?
    /// Unknown optional JSON members preserved round-trip per `DOC-02`.
    public var unknownOptionalJSON: [String: Data]
    public var isReadOnly: Bool
    public var repairIssues: [DiagnosticItem]
    /// Objects shown alone. Part of the session: it is undone like an edit and never written to a file.
    public var isolatedObjectIDs: Set<ObjectID>?

    public init(
        documentID: DocumentID = DocumentID(),
        generation: UInt64 = 0,
        revision: UInt64 = 0,
        name: String = "Untitled",
        displayUnit: LengthUnit = .meters,
        rootCollectionID: CollectionID,
        collections: [CollectionID: CollectionNode],
        sceneLayout: SceneLayout? = nil,
        libraryLinks: [LibraryLink] = [],
        cadBinding: CADBinding? = nil,
        textBlocks: [TextBlock] = [],
        referencePictures: [ReferencePicture] = [],
        assets: [AssetMark] = [],
        drawing: DrawingProject? = nil,
        shaderAOVs: [ShaderAOV] = [],
        filmColor: FilmColorConfiguration? = nil,
        calibratedLighting: Bool = false,
        realisticSurfaces: Bool = false,
        compositeGraph: CompositeGraph? = nil,
        propertyAnimation: PropertyAnimation? = nil,
        tracking: TrackingProject? = nil,
        grooms: [ObjectID: GroomResource] = [:],
        paintStacks: [MaterialID: PaintStack] = [:],
        physics: ScenePhysics? = nil,
        meshMotions: [ObjectID: MeshMotion] = [:],
        shatterGroups: [ShatterGroup] = [],
        volumeBakes: [ObjectID: VolumeBake] = [:],
        meshCaches: [ObjectID: MeshCache] = [:],
        objects: [ObjectID: SceneObject] = [:],
        objectOrder: [ObjectID] = [],
        meshes: [MeshID: MeshHandle] = [:],
        meshNames: [MeshID: String] = [:],
        sculpts: [MeshID: MultiresSculpt] = [:],
        geometrySources: [MeshID: GeometrySource] = [:],
        materials: [MaterialID: MaterialResource] = [:],
        images: [ImageID: ImageResource] = [:],
        clips: [ClipID: AnimationClip] = [:],
        skeletons: [SkeletonID: SkeletonResource] = [:],
        environment: EnvironmentSettings = EnvironmentSettings(),
        renderSettings: RenderSettings = RenderSettings(),
        sequenceTimeline: SequenceTimeline? = nil,
        unknownOptionalJSON: [String: Data] = [:],
        isReadOnly: Bool = false,
        repairIssues: [DiagnosticItem] = []
    ) {
        self.documentID = documentID
        self.generation = generation
        self.revision = revision
        self.name = name
        self.displayUnit = displayUnit
        self.rootCollectionID = rootCollectionID
        self.collections = collections
        self.sceneLayout = sceneLayout
        self.libraryLinks = libraryLinks
        self.cadBinding = cadBinding
        self.textBlocks = textBlocks
        self.referencePictures = referencePictures
        self.assets = assets
        self.drawing = drawing
        self.shaderAOVs = shaderAOVs
        self.filmColor = filmColor
        self.calibratedLighting = calibratedLighting
        self.realisticSurfaces = realisticSurfaces
        self.compositeGraph = compositeGraph
        self.propertyAnimation = propertyAnimation
        self.tracking = tracking
        self.grooms = grooms
        self.paintStacks = paintStacks
        self.physics = physics
        self.meshMotions = meshMotions
        self.shatterGroups = shatterGroups
        self.volumeBakes = volumeBakes
        self.meshCaches = meshCaches
        self.objects = objects
        self.objectOrder = objectOrder
        self.meshes = meshes
        self.meshNames = meshNames
        self.sculpts = sculpts
        self.geometrySources = geometrySources
        self.materials = materials
        self.images = images
        self.clips = clips
        self.skeletons = skeletons
        self.environment = environment
        self.renderSettings = renderSettings
        self.sequenceTimeline = sequenceTimeline
        self.unknownOptionalJSON = unknownOptionalJSON
        self.isReadOnly = isReadOnly
        self.repairIssues = repairIssues
    }

    // MARK: - Scene Templates (UI-01)

    /// Default scene template: 2m cube at origin, framing perspective camera, and directional key light.
    public static func makeDefault(name: String = "Untitled") -> DocumentSnapshot {
        let rootCollectionID = CollectionID()
        let cubeID = ObjectID()
        let cameraID = ObjectID()
        let lightID = ObjectID()
        let cubeMeshID = MeshID()
        let defaultMaterial = MaterialResource(name: "Default Material")

        let cubeMesh = MeshHandle.cube(id: cubeMeshID, size: SIMD3<Double>(2.0, 2.0, 2.0))

        let cubeObject = SceneObject(
            id: cubeID,
            name: "Cube",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 0,
            transform: .identity,
            kind: .mesh(MeshObjectData(meshID: cubeMeshID, materialSlots: [defaultMaterial.id], modifiers: []))
        )

        let cameraTransform = CameraMath.cameraWorldTransform(
            eye: SIMD3<Double>(4.0, 3.0, 6.0),
            target: .zero
        )
        let cameraObject = SceneObject(
            id: cameraID,
            name: "Camera",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 1,
            transform: cameraTransform,
            kind: .camera(CameraData(
                projection: .perspective(focalLengthMM: 36.0),
                nearClip: 0.05,
                farClip: 1000.0,
                showSafeFrame: true,
                lockedToView: false
            ))
        )

        let lightTransform = Transform(
            translation: SIMD3<Double>(4.0, 6.0, 4.0),
            rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-45.0, 35.0, 0.0)),
            scale: SIMD3<Double>(1, 1, 1)
        )
        let lightObject = SceneObject(
            id: lightID,
            name: "Key Light",
            collectionID: rootCollectionID,
            parentID: nil,
            childOrder: 2,
            transform: lightTransform,
            kind: .light(LightData(
                kind: .directional,
                color: SIMD3<Double>(1.0, 0.98, 0.95),
                intensity: 5.0,
                range: nil,
                castsShadows: true
            ))
        )

        let rootCollection = CollectionNode(
            id: rootCollectionID,
            name: "Scene",
            parentID: nil,
            childCollectionIDs: [],
            objectIDs: [cubeID, cameraID, lightID]
        )

        var renderSettings = RenderSettings()
        renderSettings.activeCameraID = cameraID

        return DocumentSnapshot(
            name: name,
            displayUnit: .meters,
            rootCollectionID: rootCollectionID,
            collections: [rootCollectionID: rootCollection],
            objects: [
                cubeID: cubeObject,
                cameraID: cameraObject,
                lightID: lightObject
            ],
            objectOrder: [cubeID, cameraID, lightID],
            meshes: [cubeMeshID: cubeMesh],
            meshNames: [cubeMeshID: "Cube"],
            materials: [defaultMaterial.id: defaultMaterial],
            images: [:],
            clips: [:],
            environment: EnvironmentSettings(),
            renderSettings: renderSettings
        )
    }

    /// The same scene with what every new project starts with. Tests and helpers that only need a container leave it out.
    /// An imported scene keeps its lights exactly as they came.
    public func asNewScene(imported: Bool = false) -> Self {
        var scene = self
        scene.realisticSurfaces = true
        if scene.environment.postProcess == PostProcessSettings() { scene.environment.postProcess = .newScene }
        scene.environment.waterLight = 1
        scene.environment.fullSkyLight = true
        scene.environment.sunShafts = 1
        guard !imported else { return scene }
        for (id, object) in scene.objects {
            guard let light = object.kind.lightData else { continue }
            let soft = scene.asNewLight(light)
            scene.objects[id]?.kind = .light(soft)
        }
        return scene
    }

    /// A light as people add it: large enough for soft shadows. A light that already has a shape stays, and so do lights
    /// in projects from before realistic surfaces, which earlier versions of MacPoly may still open.
    public func asNewLight(_ light: LightData) -> LightData {
        guard realisticSurfaces, light.shaping == .standard else { return light }
        var light = light
        switch light.kind {
        case .directional: light.shaping.sunAngleDegrees = LightShaping.newSunAngle
        case .point, .spot: light.shaping.sourceRadius = LightShaping.newLampRadius
        case .area: break
        }
        return light
    }

    /// Empty scene template with only a root collection.
    public static func makeEmpty(name: String = "Untitled") -> DocumentSnapshot {
        let rootCollectionID = CollectionID()
        let rootCollection = CollectionNode(id: rootCollectionID, name: "Scene")
        return DocumentSnapshot(
            name: name,
            displayUnit: .meters,
            rootCollectionID: rootCollectionID,
            collections: [rootCollectionID: rootCollection]
        )
    }

    /// Recommended initial selection (selects the starter Cube if present).
    public var defaultInitialSelection: SelectionState {
        if let firstMeshObj = objectOrder.first(where: {
            objects[$0]?.kind.meshData != nil && (sceneLayout == nil || (effectiveViewportVisible(objectID: $0) && !effectiveLocked(objectID: $0)))
        }) {
            return SelectionState(
                mode: .object,
                domain: .face,
                selectedObjectIDs: [firstMeshObj],
                activeObjectID: firstMeshObj
            )
        }
        return SelectionState()
    }

    // MARK: - Hierarchy & Visibility Helpers (SCN-02)

    public func effectiveViewportVisible(objectID: ObjectID) -> Bool {
        isolatedObjectIDs?.contains(objectID) != false && viewportVisibleIgnoringIsolation(objectID: objectID)
    }

    public func effectiveRenderVisible(objectID: ObjectID) -> Bool {
        guard let obj = objects[objectID], obj.renderVisible else { return false }
        return collectionChainRenderVisible(obj.collectionID)
    }

    public func effectiveLocked(objectID: ObjectID) -> Bool {
        guard let obj = objects[objectID] else { return false }
        if obj.locked { return true }
        return collectionChainLocked(obj.collectionID)
    }

    public func collectionChainViewportVisible(_ collectionID: CollectionID) -> Bool {
        let layer = sceneLayout?.activeScene?.activeLayer
        guard sceneLayout == nil || placementRoot(for: collectionID) != nil else { return false }
        if let isolated = layer?.isolatedCollectionID, !isCollection(collectionID, inside: isolated) { return false }
        var current: CollectionID? = collectionID
        var visited = Set<CollectionID>()
        while let cid = current, visited.insert(cid).inserted {
            guard let node = collections[cid] else { break }
            if !node.viewportVisible || layer?.collections[cid]?.viewportVisible == false { return false }
            current = node.parentID
        }
        return true
    }

    public func collectionChainRenderVisible(_ collectionID: CollectionID) -> Bool {
        let layer = sceneLayout?.activeScene?.activeLayer
        guard sceneLayout == nil || placementRoot(for: collectionID) != nil else { return false }
        var current: CollectionID? = collectionID
        var visited = Set<CollectionID>()
        while let cid = current, visited.insert(cid).inserted {
            guard let node = collections[cid] else { break }
            if !node.renderVisible || layer?.collections[cid]?.renderVisible == false { return false }
            current = node.parentID
        }
        return true
    }

    public func collectionChainLocked(_ collectionID: CollectionID) -> Bool {
        let layer = sceneLayout?.activeScene?.activeLayer
        var current: CollectionID? = collectionID
        var visited = Set<CollectionID>()
        while let cid = current, visited.insert(cid).inserted {
            guard let node = collections[cid] else { break }
            if node.locked || layer?.collections[cid]?.locked == true { return true }
            current = node.parentID
        }
        return false
    }

    public func worldMatrix(objectID: ObjectID) -> simd_double4x4 {
        var chain: [simd_double4x4] = []
        var current: ObjectID? = objectID
        var visited = Set<ObjectID>()
        while let oid = current, visited.insert(oid).inserted, let obj = objects[oid] {
            chain.append(obj.transform.matrix)
            if obj.parentID == nil, let placement = placementTransform(for: obj.collectionID) {
                chain.append(placement.matrix)
            }
            current = obj.parentID
        }
        var result = matrix_identity_double4x4
        for mat in chain.reversed() {
            result = result * mat
        }
        return result
    }

    public func worldTransform(objectID: ObjectID) throws -> Transform {
        try Transform.decompose(matrix: worldMatrix(objectID: objectID))
    }

    public func isAncestor(_ candidateAncestor: ObjectID, of objectID: ObjectID) -> Bool {
        if candidateAncestor == objectID { return true }
        var current = objects[objectID]?.parentID
        var visited = Set<ObjectID>([objectID])
        while let oid = current, visited.insert(oid).inserted {
            if oid == candidateAncestor { return true }
            current = objects[oid]?.parentID
        }
        return false
    }

    public func childObjectIDs(of parentID: ObjectID) -> [ObjectID] {
        objects.values
            .filter { $0.parentID == parentID }
            .sorted {
                if $0.childOrder != $1.childOrder { return $0.childOrder < $1.childOrder }
                return $0.id < $1.id
            }
            .map(\.id)
    }

    /// Inclusive closure in a single hierarchy walk, even for overlapping selections.
    public func objectSubtrees(rootedAt roots: Set<ObjectID>) -> Set<ObjectID> {
        var children: [ObjectID: [ObjectID]] = [:]
        for object in objects.values {
            if let parent = object.parentID { children[parent, default: []].append(object.id) }
        }
        var result = roots
        var pending = Array(roots)
        while let id = pending.popLast() {
            for child in children[id] ?? [] where result.insert(child).inserted { pending.append(child) }
        }
        return result
    }

    public func descendantObjectIDs(of parentID: ObjectID) -> [ObjectID] {
        var result: [ObjectID] = []
        var queue = childObjectIDs(of: parentID)
        var visited = Set<ObjectID>([parentID])
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard visited.insert(next).inserted else { continue }
            result.append(next)
            queue.append(contentsOf: childObjectIDs(of: next))
        }
        return result
    }

    // MARK: - Resource Reference Queries

    public func meshInstanceCount(meshID: MeshID) -> Int {
        objects.values.reduce(0) { count, obj in
            if case .mesh(let m) = obj.kind, m.meshID == meshID {
                return count + 1
            }
            return count
        }
    }

    public func objectsUsingMesh(_ meshID: MeshID) -> [ObjectID] {
        objectOrder.filter { oid in
            if case .mesh(let m) = objects[oid]?.kind {
                return m.meshID == meshID
            }
            return false
        }
    }

    public func objectsUsingMaterial(_ materialID: MaterialID) -> [ObjectID] {
        objectOrder.filter { objects[$0]?.referencedMaterialIDs.contains(materialID) == true }
    }

    public func materialsUsingImage(_ imageID: ImageID) -> [MaterialID] {
        materials.values
            .filter { $0.referencedImageIDs.contains(imageID) }
            .map(\.id)
            .sorted()
    }

    public func referencedMeshes() -> Set<MeshID> {
        var set = Set<MeshID>()
        for obj in objects.values {
            if case .mesh(let m) = obj.kind {
                set.insert(m.meshID)
            }
        }
        return set
    }

    public func referencedMaterials() -> Set<MaterialID> {
        var set = Set<MaterialID>()
        for obj in objects.values { set.formUnion(obj.referencedMaterialIDs) }
        return set
    }

    public func referencedImages() -> Set<ImageID> {
        var set = Set<ImageID>()
        for mat in materials.values {
            set.formUnion(mat.referencedImageIDs)
        }
        if let hdriID = environment.hdriImageID {
            set.insert(hdriID)
        }
        set.formUnion(objects.values.compactMap { $0.kind.lightData?.shaping.pattern?.pictureID })
        for object in objects.values { for modifier in object.kind.meshData?.modifiers ?? [] { set.formUnion(modifier.imageIDs) } }
        return set
    }

    public func hasAnimationTracks(for objectID: ObjectID) -> Bool {
        clips.values.contains { clip in
            clip.actionTargets(in: self).contains { $0.objectID == objectID }
        }
    }

    public func hasTransformAnimationTracks(for objectID: ObjectID) -> Bool {
        clips.values.contains { clip in
            clip.actionTargets(in: self).contains { $0.objectID == objectID && $0.isTransformChannel }
        }
    }

    // MARK: - Canonical Semantic Hash (DOC-01)

    /// Deterministic SHA-256 hex digest independent of `documentID`, `generation`, and `revision`.
    public func semanticHash() -> String {
        semanticHash(includingAppearance: false)
    }

    /// Render and automation comparisons need settings omitted by the original
    /// fingerprint. Keep the latter stable for stored library links and portrait
    /// kits. They agree for scenes without any additional inputs to compare.
    public func comparisonHash() -> String {
        semanticHash(includingAppearance: true)
    }

    private func semanticHash(includingAppearance: Bool) -> String {
        var hasher = SHA256()

        func feedTag(_ tag: String) {
            hasher.update(data: Data(tag.utf8))
            hasher.update(data: Data([0]))
        }

        func feedString(_ s: String) {
            var count = UInt64(s.utf8.count).littleEndian
            withUnsafeBytes(of: &count) { hasher.update(bufferPointer: $0) }
            hasher.update(data: Data(s.utf8))
        }

        func feedBool(_ b: Bool) {
            let byte: UInt8 = b ? 1 : 0
            hasher.update(data: Data([byte]))
        }

        func feedInt64(_ v: Int64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { hasher.update(bufferPointer: $0) }
        }

        func feedDouble(_ d: Double) {
            let normalized = (d == 0.0) ? 0.0 : d
            var bits = normalized.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { hasher.update(bufferPointer: $0) }
        }

        // A file keeps no sign on a zero, so the sign makes no difference here either.
        func feedJSON(_ data: Data) { hasher.update(data: data.withoutSignedZeros()) }

        func feedVec3(_ v: SIMD3<Double>) {
            feedDouble(v.x); feedDouble(v.y); feedDouble(v.z)
        }

        func feedVec4(_ v: SIMD4<Double>) {
            feedDouble(v.x); feedDouble(v.y); feedDouble(v.z); feedDouble(v.w)
        }

        func feedOptionalID<T: EntityID>(_ id: T?) {
            if let id {
                feedBool(true)
                feedString(id.uuidString)
            } else {
                feedBool(false)
            }
        }

        func feedTexture(_ binding: TextureBinding?) {
            if let b = binding {
                feedBool(true)
                feedString(b.imageID.uuidString)
                feedString(b.wrapS.rawValue)
                feedString(b.wrapT.rawValue)
                feedString(b.minFilter.rawValue)
                feedString(b.magFilter.rawValue)
                if let id = b.uvLayerID { feedTag("uvLayer"); feedString(String(id)) }
                if let tiles = b.udimTiles {
                    feedTag("udim"); feedString(String(tiles.count))
                    for tile in tiles.keys.sorted() {
                        feedString(String(tile))
                        feedString(tiles[tile]!.uuidString)
                    }
                }
            } else {
                feedBool(false)
            }
        }

        feedTag("macpoly.semantic.v1")
        feedString(name)
        feedString(displayUnit.rawValue)
        feedString(rootCollectionID.uuidString)

        for text in textBlocks {
            feedTag("text-blocks.v1")
            feedString(text.id.uuidString)
            feedString(text.name)
            feedString(text.language.rawValue)
            feedString(text.body)
        }
        for picture in referencePictures {
            feedTag("reference-pictures.v1")
            feedString(picture.id.uuidString)
            feedString(picture.name)
            feedString(picture.imageID.uuidString)
            feedVec3(picture.position)
            feedVec4(picture.rotation.xyzw)
            feedDouble(picture.size.x)
            feedDouble(picture.size.y)
            feedDouble(picture.opacity)
            for flag in [picture.flipHorizontal, picture.flipVertical, picture.isVisible, picture.isLocked, picture.onlyStraightOn] {
                feedBool(flag)
            }
            feedString(picture.depth.rawValue)
        }
        for palette in palettes {
            feedTag("palettes.v1")
            if let data = try? LibraryCoding.data(palette) { feedJSON(data) }
        }
        for set in keySets {
            feedTag("key-sets.v1")
            if let data = try? LibraryCoding.data(set) { hasher.update(data: data) }
        }
        for group in nodeGroups {
            feedTag("node-groups.v1")
            if let data = try? LibraryCoding.data(group) { feedJSON(data) }
        }
        for mark in assets {
            feedTag("asset-marks.v1")
            feedString(mark.id.uuidString)
            feedString(mark.target.kind.rawValue)
            feedString(mark.target.id.uuidString)
            feedString(mark.catalog)
            feedString(String(mark.tags.count))
            for tag in mark.tags { feedString(tag) }
            feedString(mark.author)
            feedString(mark.summary)
            feedOptionalID(mark.previewID)
        }
        if let drawing {
            feedTag("drawing.v1")
            feedString(drawing.digest)
        }
        if !shaderAOVs.isEmpty {
            feedTag("shader-aovs.v1")
            feedString(String(shaderAOVs.count))
            for output in shaderAOVs {
                feedString(output.name)
                feedString(output.kind.rawValue)
                feedString(output.source.rawValue)
                feedString(output.materialID?.uuidString ?? "")
                feedString(output.nodeID ?? "")
            }
        }
        if calibratedLighting { feedTag("calibrated-lighting.v1") }
        if realisticSurfaces { feedTag("realistic-surfaces.v1") }
        if let filmColor {
            feedTag("film-color.v1")
            for (key, value) in filmColor.metadata.sorted(by: { $0.key < $1.key }) {
                feedString(key)
                feedString(value)
            }
            feedString(filmColor.cubeDigest)
            feedString(String(filmColor.exposure))
        }
        if let compositeGraph {
            feedTag("composite-graph.v1")
            feedString((try? compositeGraph.encoded().base64EncodedString()) ?? "invalid")
        }
        if let propertyAnimation {
            feedTag("property-animation.v1")
            feedString((try? propertyAnimation.encoded().base64EncodedString()) ?? "invalid")
        }
        if let tracking {
            feedTag("tracking.v1")
            feedString((try? tracking.encoded().base64EncodedString()) ?? "invalid")
        }
        if let physics {
            feedTag("physics.v1")
            if let data = try? LibraryCoding.data(physics) { feedJSON(data) }
        }
        for id in meshMotions.keys.sorted() {
            feedTag("mesh-motion.v1")
            feedString(id.uuidString)
            feedString(meshMotions[id]!.digest)
        }
        for group in shatterGroups {
            feedTag("shatter-group.v1")
            if let data = try? LibraryCoding.data(group) { feedJSON(data) }
        }
        for id in volumeBakes.keys.sorted() {
            feedTag("volume-bake.v1")
            feedString(id.uuidString)
            feedString(volumeBakes[id]!.digest)
        }
        for id in meshCaches.keys.sorted() {
            let cache = meshCaches[id]!
            feedTag("mesh-cache.v1")
            feedString(id.uuidString)
            feedString("\(cache.motion.digest)/\(cache.isPlaying)/\(cache.delay)/\(cache.speed)/\(cache.repeats)")
            feedString(cache.name)
        }
        for host in grooms.keys.sorted() {
            feedTag("groom.v1")
            feedString(host.uuidString)
            feedString(grooms[host]!.contentHash)
        }
        for id in paintStacks.keys.sorted() {
            feedTag("paint-layers.v1")
            feedString(id.uuidString)
            paintStacks[id]!.digest(into: &hasher)
        }

        if let cadBinding {
            feedTag("cad-link.v1")
            feedString((try? cadBinding.encoded().base64EncodedString()) ?? "invalid")
        }
        for link in libraryLinks.sorted(by:{ $0.id.uuidString < $1.id.uuidString }) {
            feedTag("asset-libraries.v1")
            feedString((try? link.encoded().base64EncodedString()) ?? "invalid")
        }
        if let layout = sceneLayout {
            feedTag("scene-layout.v1")
            feedInt64(Int64(layout.scenes.count))
            for scene in layout.scenes {
                feedString(scene.id.uuidString)
                feedString(scene.name)
                feedString(scene.activeLayerID.uuidString)
                feedInt64(Int64(scene.placements.count))
                for id in scene.placements.keys.sorted() {
                    let t = scene.placements[id]!
                    feedString(id.uuidString)
                    feedVec3(t.translation)
                    feedDouble(t.rotation.x); feedDouble(t.rotation.y)
                    feedDouble(t.rotation.z); feedDouble(t.rotation.w)
                    feedVec3(t.scale)
                }
                feedInt64(Int64(scene.layers.count))
                for layer in scene.layers {
                    feedString(layer.id.uuidString)
                    feedString(layer.name)
                    feedOptionalID(layer.isolatedCollectionID)
                    feedInt64(Int64(layer.collections.count))
                    for id in layer.collections.keys.sorted() {
                        let state = layer.collections[id]!
                        feedString(id.uuidString)
                        feedBool(state.viewportVisible)
                        feedBool(state.renderVisible)
                        feedBool(state.locked)
                    }
                }
            }
            feedString(layout.activeSceneID.uuidString)
        }

        // Collections sorted by ID
        feedTag("collections")
        for cid in collections.keys.sorted() {
            let c = collections[cid]!
            feedString(c.id.uuidString)
            feedString(c.name)
            feedOptionalID(c.parentID)
            feedInt64(Int64(c.childCollectionIDs.count))
            for child in c.childCollectionIDs { feedString(child.uuidString) }
            feedInt64(Int64(c.objectIDs.count))
            for oid in c.objectIDs { feedString(oid.uuidString) }
            feedBool(c.viewportVisible)
            feedBool(c.renderVisible)
            feedBool(c.locked)
        }

        for id in skeletons.keys.sorted() {
            guard var rig = skeletons[id] else { continue }
            feedTag("armature")
            // EntityID-keyed maps encode as alternating arrays. Sort keys before hashing.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            for key in rig.poseOverrides.keys.sorted() {
                feedString(key.uuidString)
                if let data = try? encoder.encode(rig.poseOverrides[key]) { feedJSON(data) }
            }
            rig.poseOverrides = [:]
            if let data = try? encoder.encode(rig) { feedJSON(data) }
        }

        // Object order (authored order)
        feedTag("objectOrder")
        feedInt64(Int64(objectOrder.count))
        for oid in objectOrder { feedString(oid.uuidString) }

        // Objects sorted by ID
        feedTag("objects")
        for oid in objects.keys.sorted() {
            let o = objects[oid]!
            feedString(o.id.uuidString)
            feedString(o.name)
            feedString(o.collectionID.uuidString)
            feedOptionalID(o.parentID)
            feedInt64(Int64(o.childOrder))
            feedVec3(o.transform.translation)
            feedDouble(o.transform.rotation.x)
            feedDouble(o.transform.rotation.y)
            feedDouble(o.transform.rotation.z)
            feedDouble(o.transform.rotation.w)
            feedVec3(o.transform.scale)
            feedBool(o.viewportVisible)
            feedBool(o.renderVisible)
            feedBool(o.locked)
            if !o.constraints.isEmpty {
                feedTag("constraints")
                feedInt64(Int64(o.constraints.count))
                for c in o.constraints {
                    feedString(c.id.uuidString)
                    feedString(c.name)
                    feedBool(c.enabled)
                    feedDouble(c.influence)
                    feedString(c.kind.schemaName)
                    // These constraints originally recorded only their kind. Reusing
                    // a frame after changing their target or motion can put the
                    // subject in the wrong place even with an unchanged transform.
                    if includingAppearance {
                        switch c.kind {
                        case .trackTo(let target, let aim, let up):
                            feedOptionalID(target); feedString(aim.rawValue); feedString(up.rawValue)
                        case .copyLocation(let target, let x, let y, let z, let offset):
                            feedOptionalID(target); feedBool(x); feedBool(y); feedBool(z); feedVec3(offset)
                        case .copyRotation(let target, let x, let y, let z), .copyScale(let target, let x, let y, let z):
                            feedOptionalID(target); feedBool(x); feedBool(y); feedBool(z)
                        case .limitLocation(let low, let high), .limitRotation(let low, let high):
                            feedBool(low != nil); if let low { feedVec3(low) }
                            feedBool(high != nil); if let high { feedVec3(high) }
                        case .orbitAround(let target, let radius, let speed, let axis, let phase):
                            feedOptionalID(target); feedDouble(radius); feedDouble(speed)
                            feedString(axis.rawValue); feedDouble(phase)
                        case .followPath(let points, let cyclic, let speed, let phase, let align):
                            feedInt64(Int64(points.count))
                            for point in points { feedVec3(point) }
                            feedBool(cyclic); feedDouble(speed); feedDouble(phase); feedBool(align)
                        case .childOf, .attachToBone, .rule, .followCurve:
                            break // Already included below in both fingerprints.
                        }
                    }
                    if case .childOf(let target, let inverse) = c.kind {
                        feedString(target.uuidString)
                        for value in inverse.values { feedDouble(value) }
                    }
                    if case .attachToBone(let attachment) = c.kind {
                        feedString(attachment.bone.skeletonID.uuidString)
                        feedString(attachment.bone.jointID.uuidString)
                        feedOptionalID(attachment.bone.characterID)
                        for value in attachment.offset.values { feedDouble(value) }
                    }
                    if let bone = c.targetBone {
                        feedTag("targetBone")
                        feedString(bone.skeletonID.uuidString)
                        feedString(bone.jointID.uuidString)
                        feedOptionalID(bone.characterID)
                    }
                    if let rule = c.kind.rule {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.sortedKeys]
                        if let data = try? encoder.encode(rule) { hasher.update(data: data) }
                    }
                    if case .followCurve(let id, let speed, let phase, let align) = c.kind {
                        feedString(id.uuidString)
                        feedDouble(speed)
                        feedDouble(phase)
                        feedBool(align)
                    }
                }
            }

            if let spec = o.gameAsset {
                feedTag("gameAsset")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                if let data = try? encoder.encode(spec) { feedJSON(data) }
            }

            if let wear = o.surfaceWear {
                feedTag("surfaceWear")
                if let data = try? LibraryCoding.data(wear) { feedJSON(data) }
            }

            if let physics = o.physics {
                feedTag("objectPhysics")
                if let data = try? LibraryCoding.data(physics) { feedJSON(data) }
            }
            if let particles = o.particles {
                feedTag("objectParticles")
                if let data = try? LibraryCoding.data(particles) { feedJSON(data) }
            }
            if let force = o.forceField {
                feedTag("objectForceField")
                if let data = try? LibraryCoding.data(force) { feedJSON(data) }
            }

            if let volume = o.volume {
                feedTag("sceneVolume")
                if let data = try? LibraryCoding.data(volume) { feedJSON(data) }
            }

            if let hair = o.hair {
                feedTag("hairStyle")
                if let data = try? LibraryCoding.data(hair) { feedJSON(data) }
            }

            if let figure = o.figure {
                feedTag("figure")
                if let data = try? LibraryCoding.data(figure) { feedJSON(data) }
            }
            if let piece = o.gameSet {
                feedTag("gameSet")
                if let data = try? LibraryCoding.data(piece) { feedJSON(data) }
            }
            if let ruffle = o.ruffle {
                feedTag("ruffle")
                if let data = try? LibraryCoding.data(ruffle) { feedJSON(data) }
            }
            if let garment = o.garment {
                feedTag("garment")
                if let data = try? LibraryCoding.data(garment) { feedJSON(data) }
            }

            if let strap = o.strap {
                feedTag("strap")
                if let data = try? LibraryCoding.data(strap) { feedJSON(data) }
            }
            if let source = o.importSource {
                feedTag("importSource")
                if let data = try? LibraryCoding.data(source) { feedJSON(data) }
            }

            switch o.kind {
            case .empty:
                feedTag("empty")
            case .mesh(let m):
                if let graph = m.geometryGraph, graph.formatVersion >= 2 {
                    feedTag("geometryGraph")
                    if let bytes = try? graph.canonicalData() { hasher.update(data: bytes) }
                }
                feedTag("mesh")
                feedString(m.meshID.uuidString)
                if let binding = m.skinBinding {
                    feedTag("skin")
                    feedString(binding.skeletonID.uuidString)
                    feedBool(binding.useDualQuaternion)
                    feedInt64(Int64(binding.vertexWeights.count))
                    var packed = Data()
                    for id in binding.vertexWeights.keys.sorted() {
                        guard let vertex = binding.vertexWeights[id] else { continue }
                        withUnsafeBytes(of: id.littleEndian) { packed.append(contentsOf: $0) }
                        withUnsafeBytes(of: vertex.jointIndices) { packed.append(contentsOf: $0) }
                        withUnsafeBytes(of: vertex.weights) { packed.append(contentsOf: $0) }
                        if vertex.usesMore {
                            withUnsafeBytes(of: vertex.moreJoints) { packed.append(contentsOf: $0) }
                            withUnsafeBytes(of: vertex.moreWeights) { packed.append(contentsOf: $0) }
                        }
                    }
                    hasher.update(data: packed)
                }
                for group in m.vertexGroups {
                    feedTag("vertexGroup")
                    feedString(group.id.uuidString)
                    feedString(group.name)
                    feedString(group.weights.digest)
                }
                for shape in m.shapeKeys {
                    feedTag("morph")
                    feedString(shape.id.uuidString)
                    feedString(shape.name)
                    feedDouble(shape.weight)
                    feedInt64(Int64(shape.vertexDeltas.count))
                    for id in shape.vertexDeltas.keys.sorted() {
                        feedInt64(Int64(bitPattern: id))
                        feedVec3(shape.vertexDeltas[id]!)
                    }
                    if shape.usesShapeTools {
                        feedTag("morphTools"); feedDouble(shape.range.lowerBound); feedDouble(shape.range.upperBound)
                        feedBool(shape.isMuted); feedBool(shape.isSolo); feedString(shape.basis?.uuidString ?? "")
                        if let area = shape.area { feedTag("morphArea"); feedString(area.group.uuidString); feedBool(area.inverted) }
                    }
                }
                for control in m.faceControls {
                    feedTag("faceControl"); feedString(control.id.uuidString); feedString(control.name)
                    feedVec3(control.position); feedDouble(control.value.x); feedDouble(control.value.y)
                    for link in control.links { feedString(link.shapeKeyID.uuidString); feedString(link.direction.rawValue); feedDouble(link.amount) }
                }
                if let blinking = m.blinking {
                    feedTag("blinking")
                    for key in blinking.keys { feedString(key.uuidString) }
                }
                feedInt64(Int64(m.materialSlots.count))
                for slot in m.materialSlots { feedOptionalID(slot) }
                feedInt64(Int64(m.modifiers.count))
                for mod in m.modifiers {
                    feedString(mod.id.uuidString)
                    feedString(mod.name)
                    feedBool(mod.enabled)
                    if let reach = mod.reach {
                        feedTag("reach")
                        switch reach.source {
                        case .group(let id): feedTag("group"); feedString(id.uuidString)
                        case .bone(let id): feedTag("bone"); feedString(id.uuidString)
                        case .mask: feedTag("mask")
                        case .height, .near, .picture: feedString(reach.source.signature)
                        }
                        feedBool(reach.inverted)
                    }
                    if let places = mod.hiddenIn, !places.isEmpty { feedTag("hiddenIn"); feedInt64(Int64(places.rawValue)) }
                    switch mod.kind {
                    case .mirror(let axis, let weld, let tol, let bisect):
                        feedTag("mirror"); feedString(axis.rawValue); feedBool(weld); feedDouble(tol); feedBool(bisect)
                    case .array(let count, let off, let rot, let scl, let relative):
                        feedTag("array"); feedInt64(Int64(count)); feedVec3(off); feedVec3(rot); feedVec3(scl)
                        if let relative { feedTag("relative"); feedVec3(relative) }
                    case .bevel(let width, let segs, let filter, let angle, let shape):
                        feedTag("bevel"); feedDouble(width); feedInt64(Int64(segs)); feedString(filter.rawValue); feedDouble(angle)
                        if shape != .earlier { feedTag("bevel-shape"); feedBool(shape.points); feedDouble(shape.profile); feedString(shape.corner.rawValue) }
                    case .solidify(let thickness, let offset, let rim):
                        feedTag("solidify"); feedDouble(thickness); feedDouble(offset); feedBool(rim)
                    case .subdivide(let levels, let vpLevels, let preserve, let pin):
                        feedTag("subdivide"); feedInt64(Int64(levels)); feedInt64(Int64(vpLevels ?? -1)); feedBool(preserve)
                        if pin { feedTag("pinBoundaryCorners") }
                    case .simpleDeform(let mode, let axis, let angle, let factor):
                        feedTag("simpleDeform"); feedString(mode.rawValue); feedString(axis.rawValue); feedDouble(angle); feedDouble(factor)
                    case .displace(let strength, let scale, let octaves, let seed):
                        feedTag("displace"); feedDouble(strength); feedDouble(scale); feedInt64(Int64(octaves)); feedInt64(Int64(seed))
                    case .surface(let operation):
                        feedTag("surface"); feedString(operation.contentSignature)
                    case .boolean(let op, let targetID):
                        feedTag("boolean"); feedString(op.schemaName); feedOptionalID(targetID)
                    case .remesh(let voxelSize, let maxRes):
                        feedTag("remesh"); feedDouble(voxelSize); feedInt64(Int64(maxRes))
                    case .decimate(let ratio, let preserve):
                        feedTag("decimate"); feedDouble(ratio); feedBool(preserve)
                    case .smooth(let factor, let iterations):
                        feedTag("smooth"); feedDouble(factor); feedInt64(Int64(iterations))
                    case .wireframe(let thickness, let replaceOriginal):
                        feedTag("wireframe"); feedDouble(thickness); feedBool(replaceOriginal)
                    case .screw(let angle, let steps, let offset, let axis):
                        feedTag("screw"); feedDouble(angle); feedInt64(Int64(steps)); feedDouble(offset); feedString(axis.rawValue)
                    case .hairStrands(let count, let length, let rootR, let segs, let grav, let curl, let seed, let keep):
                        feedTag("hairStrands"); feedInt64(Int64(count)); feedDouble(length); feedDouble(rootR); feedInt64(Int64(segs)); feedDouble(grav); feedDouble(curl); feedInt64(Int64(bitPattern: seed)); feedBool(keep)
                    case .particleEmitter(let preset, let count, let speed, let spread, let grav, let pSize, let life, let seed, let keep):
                        feedTag("particleEmitter"); feedString(preset.rawValue); feedInt64(Int64(count)); feedDouble(speed); feedDouble(spread); feedDouble(grav); feedDouble(pSize); feedDouble(life); feedInt64(Int64(bitPattern: seed)); feedBool(keep)
                    }
                }
            case .camera(let cam):
                feedTag("camera")
                switch cam.projection {
                case .perspective(let fl): feedTag("persp"); feedDouble(fl)
                case .orthographic(let w): feedTag("ortho"); feedDouble(w)
                }
                feedDouble(cam.nearClip)
                feedDouble(cam.farClip)
                feedBool(cam.showSafeFrame)
                feedBool(cam.lockedToView)
                if cam.optics != .standard {
                    let optics = cam.optics
                    feedTag("camera-optics.v1")
                    feedDouble(optics.sensorWidthMM); feedDouble(optics.sensorHeightMM); feedString(optics.fit.rawValue)
                    feedDouble(optics.shiftX); feedDouble(optics.shiftY)
                    if optics.squeeze != 1 { feedTag("squeeze"); feedDouble(optics.squeeze) }
                    feedBool(optics.focus != nil)
                    if let focus = optics.focus {
                        feedBool(focus.isEnabled); feedDouble(focus.distance); feedOptionalID(focus.objectID)
                        feedDouble(focus.fStop); feedInt64(Int64(focus.blades)); feedDouble(focus.bladeRotationDegrees)
                        feedVec3(focus.localPoint)
                    }
                }
                if cam.viewfinder != .standard {
                    let view = cam.viewfinder
                    feedTag("camera-viewfinder.v1")
                    for guide in CameraGuide.allCases { feedBool(view.guides.contains(guide)) }
                    feedDouble(view.surround)
                    feedInt64(Int64(view.backdrops.count))
                    for item in view.backdrops {
                        feedString(item.id.uuidString); feedString(item.name)
                        switch item.source {
                        case .picture(let id): feedTag("picture"); feedString(id.uuidString)
                        case .movie(let path): feedTag("movie"); feedString(path)
                        }
                        feedDouble(item.opacity); feedBool(item.isInFront); feedString(item.fit.rawValue)
                        feedBool(item.isVisible); feedInt64(Int64(item.startFrame))
                    }
                }
            case .light(let l):
                feedTag("light")
                switch l.kind {
                case .directional: feedTag("dir")
                case .point: feedTag("point")
                case .spot(let inner, let outer): feedTag("spot"); feedDouble(inner); feedDouble(outer)
                case .area(let w, let h): feedTag("area"); feedDouble(w); feedDouble(h)
                }
                feedVec3(l.color)
                feedDouble(l.intensity)
                feedBool(l.range != nil)
                if let r = l.range { feedDouble(r) }
                feedBool(l.castsShadows)
                if l.shaping != .standard { feedTag("light-shaping.v1"); feedString(l.shaping.fingerprint) }
            }
        }

        // Meshes sorted by ID
        if !sculpts.isEmpty {
            feedTag("sculpts")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            for id in sculpts.keys.sorted() {
                feedString(id.uuidString)
                if let bytes = try? encoder.encode(sculpts[id]?.record) { feedJSON(bytes) }
            }
        }
        if !geometrySources.isEmpty {
            feedTag("geometrySources")
            for mid in geometrySources.keys.sorted() {
                feedString(mid.uuidString)
                if case .splats(let source) = geometrySources[mid] {
                    feedTag("spz-cloud.v1")
                    hasher.update(data: source.packed)
                } else if let data = try? geometrySources[mid]?.encoded() { hasher.update(data: data) }
            }
        }
        feedTag("meshes")
        for mid in meshes.keys.sorted() {
            let handle = meshes[mid]!
            feedString(mid.uuidString)
            feedString(meshNames[mid] ?? "")
            hasher.update(data: handle.contentHashData)
        }

        // Materials sorted by ID
        feedTag("materials")
        for matID in materials.keys.sorted() {
            let mat = materials[matID]!
            feedString(mat.id.uuidString)
            feedString(mat.name)
            feedVec4(mat.baseColorFactor)
            feedDouble(mat.metallicFactor)
            feedDouble(mat.roughnessFactor)
            feedDouble(mat.normalScale)
            feedDouble(mat.occlusionStrength)
            feedVec3(mat.emissiveFactor)
            feedBool(mat.doubleSided)
            switch mat.alphaMode {
            case .opaque: feedTag("opaque")
            case .mask(let c): feedTag("mask"); feedDouble(c)
            case .blend: feedTag("blend")
            }
            feedTexture(mat.baseColorTexture)
            feedTexture(mat.metallicRoughnessTexture)
            feedTexture(mat.normalTexture)
            feedTexture(mat.occlusionTexture)
            feedTexture(mat.emissiveTexture)
            if let light = mat.bakedLight {
                feedTag("bakedLight")
                feedTexture(light.texture)
                feedDouble(light.strength)
            }
            for case let record? in [mat.bakedLight?.record, mat.detailBake] {
                feedTag("bakeRecord")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(record) { feedJSON(data) }
            }
            if includingAppearance {
                // Capture each extended surface value, including stored controls
                // that do not currently affect the picture (e.g. coat roughness).
                if mat.clearcoatFactor != 0 || mat.clearcoatRoughness != 0 ||
                    mat.sheenColor != .zero || mat.sheenRoughness != 0.5 ||
                    mat.transmissionFactor != 0 || mat.ior != 1.5 || mat.dispersion != 0 ||
                    mat.iridescenceFactor != 0 || mat.iridescenceThicknessNM != 420 ||
                    mat.surfacePattern != .none || mat.patternScale != 2.5 ||
                    mat.subsurfaceFactor != 0 || mat.subsurfaceColor != [1, 0.42, 0.22] {
                    feedTag("surface.v2")
                    feedDouble(mat.clearcoatFactor)
                    feedDouble(mat.clearcoatRoughness)
                    feedVec3(mat.sheenColor)
                    feedDouble(mat.sheenRoughness)
                    feedDouble(mat.transmissionFactor)
                    feedDouble(mat.ior)
                    feedDouble(mat.dispersion)
                    feedDouble(mat.iridescenceFactor)
                    feedDouble(mat.iridescenceThicknessNM)
                    feedString(mat.surfacePattern.rawValue)
                    feedDouble(mat.patternScale)
                    feedDouble(mat.subsurfaceFactor)
                    feedVec3(mat.subsurfaceColor)
                }
            }
            if mat.anisotropy != 0 || mat.volumeDensity != 0 || mat.hairRoughness != 0 {
                feedTag("closure")
                feedDouble(mat.anisotropy)
                feedDouble(mat.volumeDensity)
                feedDouble(mat.hairRoughness)
            }
            if mat.tintDepth != 0 {
                feedTag("tint depth")
                feedDouble(mat.tintDepth)
            }
            if let skin = mat.skinProfile {
                feedTag("skin-profile.v1")
                for axis in 0..<3 { feedDouble(skin.radiusMM[axis]) }
                feedDouble(skin.detail)
                feedTag(skin.mask ? "masked" : "uniform")
                feedDouble(mat.subsurfaceFactor)
                feedVec3(mat.subsurfaceColor)
            } else if abs(mat.subsurfaceFactor) <= 1e-12 && mat.subsurfaceColor != [1, 0.42, 0.22] {
                // Only the previously omitted dormant tint needs a new hash contribution.
                // Preserve existing fingerprints for active legacy materials.
                feedTag("dormant subsurface tint")
                feedDouble(mat.subsurfaceFactor)
                feedVec3(mat.subsurfaceColor)
            }
            if mat.softEdges != 0 {
                feedTag("soft edges")
                feedDouble(mat.softEdges)
            }
            if let link = mat.colorLink {
                feedTag("color link \(link.material.uuidString)")
                feedDouble(link.shade)
            }
            if let look = mat.anime {
                feedTag("anime \(look.tones) \(look.shine.rawValue) \(look.borders)" + (look.seamLines ? " seams" : "") + (look.sharpLines ? " sharp" : "") + (look.roundFaces ? " round" : "") + (look.backLight ? " back" : ""))
                if look.illustrated { feedTag("illustrated") }
                for setting in AnimeLook.settings { feedDouble(look[keyPath: setting.path]) }
                for tint in AnimeLook.tints { for axis in 0..<3 { feedDouble(look[keyPath: tint.path][axis]) } }
            }
            if let variety = mat.copyVariety {
                feedTag("copy variety \(variety.shift)")
                feedDouble(variety.tone)
                feedDouble(variety.shine)
            }
            if let size = mat.realSize {
                feedTag("real size \(size.spread.rawValue) \(size.count) \(size.along) \(size.followsLength) \(size.covered)")
                feedDouble(size.meters)
                if let ratio = size.heightToWidth { feedTag("heightToWidth"); feedDouble(ratio) }
                feedDouble(size.turn)
                feedDouble(size.unwrapped ?? 0)
            }
            if let graph = mat.shaderGraph {
                feedTag("shader")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(graph) { feedJSON(data) }
            }
        }

        // Images sorted by ID
        feedTag("images")
        for imgID in images.keys.sorted() {
            let img = images[imgID]!
            feedString(img.id.uuidString)
            feedString(img.name)
            feedString(img.sha256)
            feedString(img.format.rawValue)
            feedInt64(Int64(img.width))
            feedInt64(Int64(img.height))
            feedBool(img.isMissingOrCorrupt)
        }

        // Clips sorted by ID
        feedTag("clips")
        for cid in clips.keys.sorted() {
            let clip = clips[cid]!
            feedString(clip.id.uuidString)
            feedString(clip.name)
            feedInt64(Int64(clip.fps))
            feedInt64(Int64(clip.startFrame))
            feedInt64(Int64(clip.endFrame))
            feedBool(clip.terminalKeyFrame != nil)
            if let tk = clip.terminalKeyFrame { feedInt64(Int64(tk)) }
            if let action = clip.action {
                feedTag("action")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                if let bytes = try? encoder.encode(action) { hasher.update(data: bytes) }
            }
            // Clips without them, also those from before, keep their hash.
            let heels = clip.storedBlockHeels
            if !heels.isEmpty {
                feedTag("blockHeels")
                feedInt64(Int64(heels.count))
                for heel in heels {
                    feedString(heel.rig.uuidString); feedString(heel.foot.uuidString); feedString(heel.goal.uuidString)
                    for shifts in [heel.ways, heel.turns] {
                        feedInt64(Int64(shifts.count))
                        for shift in shifts {
                            feedString(shift.key.uuidString)
                            feedInt64(shift.tick)
                            for values in [shift.change, shift.slope] {
                                feedBool(values != nil)
                                feedInt64(Int64(values?.count ?? 0))
                                for value in values ?? [] { feedDouble(value) }
                            }
                        }
                    }
                }
            }
            feedInt64(Int64(clip.tracks.count))
            for track in clip.tracks {
                feedString(track.id.uuidString)
                switch track.target {
                case .objectTranslation(let id): feedTag("t"); feedString(id.uuidString)
                case .objectRotation(let id): feedTag("r"); feedString(id.uuidString)
                case .objectScale(let id): feedTag("s"); feedString(id.uuidString)
                case .lightIntensity(let id): feedTag("li"); feedString(id.uuidString)
                case .cameraFocalLength(let id): feedTag("cf"); feedString(id.uuidString)
                case .jointTranslation(let skelID, let jointID): feedTag("jt"); feedString(skelID.uuidString); feedString(jointID.uuidString)
                case .jointRotation(let skelID, let jointID): feedTag("jr"); feedString(skelID.uuidString); feedString(jointID.uuidString)
                case .jointScale(let skelID, let jointID): feedTag("js"); feedString(skelID.uuidString); feedString(jointID.uuidString)
                case .shapeKeyWeight(let objID, let skID): feedTag("sk"); feedString(objID.uuidString); feedString(skID.uuidString)
                }
                if track.extrapolation != .constant { feedTag("extrapolation"); feedString(track.extrapolation.rawValue) }
                feedInt64(Int64(track.keyframes.count))
                for key in track.keyframes {
                    feedString(key.id.uuidString)
                    feedInt64(key.tick)
                    feedString(key.interpolation.rawValue)
                    switch key.value {
                    case .scalar(let s): feedTag("sc"); feedDouble(s)
                    case .vec3(let v): feedTag("v3"); feedVec3(v)
                    case .quat(let q):
                        feedTag("q4")
                        feedDouble(q.x); feedDouble(q.y); feedDouble(q.z); feedDouble(q.w)
                    }
                    if let tIn = key.inTangent {
                        feedBool(true)
                        feedInt64(Int64(tIn.count))
                        for v in tIn { feedDouble(v) }
                    } else {
                        feedBool(false)
                    }
                    if let tOut = key.outTangent {
                        feedBool(true)
                        feedInt64(Int64(tOut.count))
                        for v in tOut { feedDouble(v) }
                    } else {
                        feedBool(false)
                    }
                }
            }
        }

        // Environment & Render settings
        feedTag("environment")
        feedString(environment.preset.rawValue)
        feedVec3(environment.backgroundColor)
        feedDouble(environment.exposureStops)
        feedDouble(environment.ambientIntensity)
        feedBool(environment.studioPreviewOverride)
        if includingAppearance {
            let look = environment.postProcess
            if environment.hdriImageID != nil || environment.hdriRotationDegrees != 0 ||
                environment.hdriBackgroundBlur != 0.15 || environment.hdriVisibleInBackground {
                feedTag("hdri.v2")
                feedOptionalID(environment.hdriImageID)
                feedDouble(environment.hdriRotationDegrees)
                feedDouble(environment.hdriBackgroundBlur)
                feedBool(environment.hdriVisibleInBackground)
            }
            if look.toneMapper != .aces || look.colorLook != .neutral || look.anamorphicGlare != 0 ||
                look.chromaticAberration != 0 || look.filmGrain != 0 {
                feedTag("look.v2")
                feedString(look.toneMapper.rawValue)
                feedString(look.colorLook.rawValue)
                feedDouble(look.anamorphicGlare)
                feedDouble(look.chromaticAberration)
                feedDouble(look.filmGrain)
            }
        }
        if let sky = environment.sunSky { feedTag("sun-sky.v1"); feedString(sky.fingerprint) }
        if environment.postProcess != PostProcessSettings() {
            let pp = environment.postProcess
            feedTag("postProcess")
            feedBool(pp.ssaoEnabled); feedDouble(pp.ssaoIntensity); feedDouble(pp.ssaoRadius)
            feedBool(pp.bloomEnabled); feedDouble(pp.bloomThreshold); feedDouble(pp.bloomIntensity)
            if pp.ssaoSurroundingsOnly == pp.ssaoEnabled { feedTag(pp.ssaoEnabled ? "ssao-surroundings" : "ssao-all") }
            if pp.bloomSpread > 0 { feedTag("bloomSpread"); feedDouble(pp.bloomSpread) }
            feedBool(pp.fxaaEnabled); feedDouble(pp.vignetteIntensity)
        }
        if environment.softAurora { feedTag("soft-aurora.v1") }
        if environment.waterLight != 0 { feedTag("water-light.v1"); feedDouble(environment.waterLight) }
        if environment.fullSkyLight { feedTag("full-sky-light.v1") }
        if environment.sunShafts != 0 { feedTag("sun-shafts.v1"); feedDouble(environment.sunShafts) }
        if let weather = environment.weather { feedTag("weather.v1"); feedString(weather.fingerprint) }
        if environment.atmosphere != AtmosphereSettings() {
            let haze = environment.atmosphere
            feedTag("haze.v1")
            feedDouble(haze.fogDensity); feedVec3(haze.fogColor); feedDouble(haze.fogHeightFalloff)
            feedDouble(haze.fogBaseHeight); feedDouble(haze.fogStartDistance); feedDouble(haze.fogMaxOpacity)
        }

        if let sequenceTimeline {
            feedTag("sequence-timeline.v1")
            feedString((try? sequenceTimeline.encoded().base64EncodedString()) ?? "invalid")
        }
        feedTag("renderSettings")
        feedInt64(Int64(renderSettings.width))
        feedInt64(Int64(renderSettings.height))
        feedInt64(Int64(renderSettings.samplesPerPixel))
        feedBool(renderSettings.transparentBackground)
        feedOptionalID(renderSettings.activeCameraID)
        feedOptionalID(renderSettings.activeClipID)
        if let realistic = renderSettings.realistic {
            feedTag("realistic-settings.v1")
            feedInt64(Int64(realistic.samplesPerPixel)); feedInt64(Int64(realistic.maxBounces))
            feedBool(realistic.enableDenoiser); feedBool(realistic.enableAOVExport)
            feedDouble(realistic.apertureFStop); feedDouble(realistic.focusDistance)
            feedDouble(realistic.motionBlurShutter)
            if includingAppearance {
                if realistic.overridesCameraFStop { feedTag("override-aperture.v2") }
                if realistic.overridesCameraFocusDistance { feedTag("override-focus.v2") }
            }
            if !realistic.sceneGlow { feedTag("no-scene-glow.v1") }
            if realistic.bounceLimit > 0 { feedTag("bounce-limit.v1"); feedDouble(realistic.bounceLimit) }
        }
        if let light = renderSettings.viewLight { feedTag("view-light.v1"); feedBool(light) }

        // Unknown optional JSON members sorted by key
        feedTag("unknownOptionalJSON")
        for key in unknownOptionalJSON.keys.sorted() {
            feedString(key)
            let data = unknownOptionalJSON[key]!
            feedInt64(Int64(data.count))
            hasher.update(data: data)
        }

        let digest = hasher.finalize()
        return digest.hexText
    }
}

public extension DocumentSnapshot {
    func curveSource(for objectID: ObjectID) -> CurveSource? {
        guard let id = objects[objectID]?.kind.meshData?.meshID, case .curve(let curve) = geometrySources[id] else { return nil }
        return curve
    }

    func validateCurveTargets() throws {
        for object in objects.values {
            for constraint in object.constraints {
                guard case .followCurve(let target, let speed, let phase, _) = constraint.kind else { continue }
                guard object.id != target, curveSource(for: target) != nil, speed.isFinite, phase.isFinite else {
                    throw PolyCoreError.invalidOperation("Check the Follow a Curve target, speed and offset on “\(object.name)”. Remove the constraint before deleting or converting its target.")
                }
            }
        }
    }
}
