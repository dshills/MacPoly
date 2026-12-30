import Foundation
import Darwin
import PolyCore
import PolyGeometry

/// Registered package features are independent of the application marketing version.
/// An operation that introduces a required feature must keep a fallback and opt in here.
public enum PackageFeature: String, CaseIterable, Sendable {
    case edgeCreases = "weighted-creases.v1"
    case childOf = "child-of.v1"
    case gameAssets = "game-assets.v1"
    case surfaceWear = "surface-wear.v1"
    case bakedLight = "baked-light.v1"
    case bakeRecords = "bake-records.v1"
    case sculptTools = "sculpt-tools.v1"
    case assetLibraries = "asset-libraries.v1"
    case cadLink = "cad-link.v1"
    case textBlocks = "text-blocks.v1"
    case referencePictures = "reference-pictures.v1"
    case drawing = "drawing.v1"
    case tracking = "tracking.v1"
    case sequenceFraming = "sequence-timeline.v2"
    case sequenceTimeline = "sequence-timeline.v1"
    case compositeDenoise = "composite-denoise.v1"
    case compositeGraph = "composite-graph.v1"
    case shaderAOVs = "shader-aovs.v1"
    case filmColor = "film-color.v1"
    case calibratedLighting = "calibrated-lighting.v1"
    case realisticSurfaces = "realistic-surfaces.v1"
    case layeredActions = "layered-actions.v1"
    case connectedBones = "connected-bones.v1"
    case rigAuthoring = "rig-authoring.v1"
    case propertyAnimation = "property-animation.v1"
    case emptyGroom = "empty-groom.v1"
    case grooms = "groom-guides.v1"
    case multires = "multires-sculpt.v1"
    case rayPortal = "ray-portal.v1"
    case materialPrograms = "material-programs.v2"
    case surfaceLayers = "surface-layers.v1"
    case geometrySockets = "geometry-sockets.v1"
    case relativeArrays = "relative-arrays.v1"
    case instanceAxes = "instance-axes.v1"
    case instanceSpace = "instance-space.v1"
    case curveSampling = "curve-sampling.v1"
    case pointTransforms = "point-transforms.v1"
    case realizationFields = "realization-fields.v1"
    case geometryFields = "geometry-fields.v2"
    case sceneLayout = "scene-layout.v1"
    case surfaceModifiers = "surface-modifiers.v1"
    case spzCloud = "spz-cloud.v1"
    case geometrySources = "geometry-sources.v1"
    case extendedModifiers = "extended-modifiers.v1"
    case linkedImages = "linked-images.v1"
    case curveModifiers = "curve-modifiers.v1"
    case volumes = "scene-volumes.v1"
    case geometryScene = "geometry-scene.v1"
    case paintLayers = "paint-layers.v1"
    case boneRelations = "bone-relations.v1"
    case movingPoles = "moving-poles.v1"
    case blockHeels = "block-heels.v1"
    case tiltingFeet = "tilting-feet.v1"
    case largePictures = "large-pictures.v1"
    case riggedSculpts = "rigged-sculpts.v1"
    case carriedRigs = "carried-rigs.v1"
    case ownClips = "own-clips.v1"
    case bodyDynamics = "body-dynamics.v1"
    case animals = "animals.v1"
    case physics = "physics.v1"
    case animationEditing = "animation-editing.v1"
    case assetMarks = "asset-marks.v1"
    case geometryGroupAssets = "geometry-group-assets.v1"
    case meshCaches = "mesh-cache.v1"
    case blenderVoronoi = "blender-voronoi.v1"
    case blenderWave = "blender-wave.v1"
    case materialNodes = "material-nodes.v1"
    case materialColorGroups = "material-color-groups.v1"
    case realSize = "real-size.v1"
    case rectangularTiles = "rectangular-tiles.v1"
    case tintDepth = "tint-depth.v1"
    case skinProfile = "skin-profile.v1"
    case softEdges = "soft-edges.v1"
    case animeLook = "anime-look.v1"
    case variedCopies = "varied-copies.v1"
    case surfaceAging = "surface-aging.v1"
    case vertexGroups = "vertex-groups.v1"
    case particles = "particles.v1"
    case shapedFog = "shaped-fog.v1"
    case firelight = "firelight.v1"
    case modelingTools = "modeling-tools.v1"
    case curveTools = "curve-tools.v1"
    case shapeKeyTools = "shape-key-tools.v1"
    case blinking = "blinking.v1"
    case boneAttachments = "bone-attachments.v1"
    case geometryGroups = "geometry-groups.v1"
    case geometryValues = "geometry-values.v1"
    case cameraOptics = "camera-optics.v1"
    case grading = "color-grading.v1"
    case compositeFilter = "composite-filter.v1"
    case gaussianBlur = "gaussian-blur.v1"
    case compositeCanvas = "composite-canvas.v1"
    case lightShaping = "light-shaping.v1"
    case hollowCollision = "hollow-collision.v1"
    case followingCollision = "following-collision.v1"
    case screenSize = "screen-size.v1"
    case farPictures = "far-pictures.v1"
    case pointLight = "point-light.v1"
    case projectPalette = "project-palette.v1"
    case keySets = "key-sets.v1"
    case hairStyles = "hair-styles.v1"
    case outfits = "outfits.v1"
    case gloves = "gloves.v1"
    case shirtShapes = "shirt-shapes.v1"
    case bootShapes = "boot-shapes.v1"
    case straps = "straps.v1"
    case importSources = "import-sources.v1"
    case importFigures = "import-figures.v1"
    case faceShapes = "face-shapes.v1"
    case gameSets = "game-sets.v1"
    case ruffles = "ruffles.v1"
    case colorLinks = "color-links.v1"
    case groomShape = "groom-shape.v1"
    case hairLayers = "hair-layers.v1"
    case objectRules = "object-rules.v1"
    case viewLight = "view-light.v1"
    case bounceLimit = "bounce-limit.v1"
    case haze = "haze.v1"
    case starryNight = "starry-night.v1"
    case softAurora = "soft-aurora.v1"
    case waterLight = "water-light.v1"
    case fullSkyLight = "full-sky-light.v1"
    case sunShafts = "sun-shafts.v1"
    case weather = "weather.v1"
    case boneGroups = "bone-groups.v1"
    case portraitBreeze = "portrait-breeze.v1"
    case indexedShapes = "indexed-shape-deltas.v1"
    case compactShapeIDs = "compact-shape-ids.v1"
    case standaloneIndexedShapes = "standalone-indexed-shapes.v1"
    case rigidWeights = "rigid-weights.v1"
    case eightWeights = "eight-weights.v1"
    case quadSplits = "quad-splits.v1"

    public var minimumReader: String {
        switch self {
        case .animationEditing, .curveTools: return "1.16.0"
        case .volumes: return "1.16.0"
        case .bodyDynamics, .animals, .largePictures, .portraitBreeze, .indexedShapes, .standaloneIndexedShapes, .compactShapeIDs, .rigidWeights, .eightWeights, .quadSplits, .gameSets, .rectangularTiles: return "1.17.0"
        case .grading, .compositeFilter, .gaussianBlur, .compositeCanvas, .objectRules, .ruffles, .straps, .hairLayers, .boneGroups, .tiltingFeet, .blockHeels, .cadLink, .haze, .starryNight, .softAurora, .waterLight, .sunShafts, .fullSkyLight, .weather, .viewLight, .bounceLimit, .projectPalette, .keySets, .hairStyles, .outfits, .gloves, .bootShapes, .shirtShapes, .faceShapes, .importSources, .importFigures, .colorLinks, .groomShape, .realSize, .tintDepth, .skinProfile, .softEdges, .animeLook, .variedCopies, .realisticSurfaces, .surfaceAging, .particles, .cameraOptics, .lightShaping, .meshCaches, .assetMarks, .geometryGroupAssets, .movingPoles, .boneAttachments, .riggedSculpts, .carriedRigs, .ownClips, .bakedLight, .bakeRecords: return "1.17.0"
        case .physics: return "1.15.0"
        case .shapeKeyTools, .blinking: return "1.17.0"
        case .vertexGroups, .shapedFog, .firelight: return "1.17.0"
        case .modelingTools, .geometryGroups, .geometryValues, .hollowCollision, .followingCollision, .screenSize, .farPictures, .pointLight: return "1.17.0"
        case .geometryScene, .paintLayers, .sculptTools, .boneRelations, .materialNodes: return "1.14.0"
        case .materialColorGroups, .blenderVoronoi, .blenderWave, .relativeArrays, .curveSampling, .pointTransforms, .instanceSpace, .instanceAxes, .realizationFields: return "1.17.0"
        case .curveModifiers: return "1.13.0"
        case .surfaceWear: return "1.13.0"
        case .edgeCreases, .childOf, .gameAssets, .geometrySockets: return "1.12.0"
        case .assetLibraries, .sequenceFraming: return "1.11.0"
        case .textBlocks: return "1.12.0"
        case .referencePictures: return "1.13.0"
        case .drawing: return "1.10.0"
        case .tracking: return "1.10.0"
        case .sequenceTimeline: return "1.10.0"
        case .compositeDenoise: return "1.12.0"
        case .compositeGraph: return "1.9.0"
        case .shaderAOVs, .rayPortal: return "1.12.0"
        case .filmColor, .calibratedLighting: return "1.8.0"
        case .connectedBones: return "1.12.0"
        case .layeredActions, .rigAuthoring, .propertyAnimation: return "1.7.0"
        case .emptyGroom: return "1.12.0"
        case .grooms, .multires: return "1.6.0"
        case .materialPrograms, .surfaceLayers: return "1.5.0"
        case .geometryFields: return "1.4.0"
        case .spzCloud: return "1.12.0"
        case .geometrySources, .surfaceModifiers, .sceneLayout: return "1.3.0"
        case .extendedModifiers: return "1.2.0"
        case .linkedImages: return "1.1.0"
        }
    }

    public var reason: String {
        switch self {
        case .lightShaping: return "Keep the size, warmth, exposure, reach and group of each light, and the place of the sun in the sky."
        case .particles: return "Keep particle settings, force fields and the bonds of shattered pieces."
        case .hairStyles: return "Keep hairstyles adjustable."
        case .objectRules: return "Keep rules between objects, such as distances, ground to stand on and movements that drive others."
        case .outfits: return "Keep clothes adjustable."
        case .gloves: return "Keep gloves adjustable."
        case .shirtShapes: return "Keep the cut and button front of a blouse adjustable."
        case .bootShapes: return "Keep the shape of boots adjustable."
        case .straps: return "Keep straps and lacing adjustable."
        case .importSources: return "Remember which file an object came from."
        case .importFigures: return "Remember how the bones, shape keys and moves of an imported character came in."
        case .haze: return "Keep the haze and fog of the scene."
        case .starryNight: return "Show stars and a moon in a calculated night sky."
        case .softAurora: return "Keep the northern lights gentle."
        case .waterLight: return "Keep the light patterns under water."
        case .fullSkyLight: return "Give final pictures all the light of a sun in the sky."
        case .sunShafts: return "Keep the sunbeams in haze and fog."
        case .weather: return "Show the rain or snow of the scene."
        case .faceShapes: return "Keep faces adjustable."
        case .gameSets: return "Keep the shared style of matching game assets."
        case .ruffles: return "Keep ruffles adjustable."
        case .groomShape: return "Curl, fray and braid groomed hair."
        case .hairLayers: return "Keep hair drawn in layers of locks and braids, and its tones."
        case .viewLight: return "Keep whether pictures use the light of the view."
        case .bounceLimit: return "Tame stray bright dots in Realistic pictures."
        case .surfaceAging: return "Keep dust, drips, fingerprints and wetness settings."
        case .tintDepth: return "Color clear materials by how deep the light goes, as in honey."
        case .skinProfile: return "Scatter light over measured distances in skin."
        case .softEdges: return "Let hard edges catch light as if they were rounded."
        case .animeLook: return "Draw materials with clean tones and ink lines."
        case .variedCopies: return "Give copies that share a material slightly different looks."
        case .rectangularTiles: return "Keep rectangular material pictures at their original proportions."
        case .realSize: return "Lay material pictures over objects at their true size in meters."
        case .keySets: return "Keep the key sets that were made in the project."
        case .colorLinks: return "Keep which materials are a shade of another one, such as brows of the hair."
        case .projectPalette: return "Keep the palette of the project, its looks, and which materials and painted points follow it."
        case .cameraOptics: return "Keep the lens, focus, guides and backgrounds of each camera, and the Realistic settings."
        case .animationEditing: return "Evaluate eased keys, noise, stepped time, continued curves and camera markers."
        case .assetMarks: return "Keep what a project offers to other projects, and which asset each link brings in."
        case .boneAttachments: return "Keep objects on the bones that carry them."
        case .meshCaches: return "Keep recorded and imported points of meshes for every frame."
        case .blinking: return "Keep faces that blink by themselves."
        case .shapeKeyTools: return "Keep face sliders and shape keys with their own range, that are muted or shown alone, that build on another key, or that move sculpt levels."
        case .volumes: return "Keep smoke, fire and fog with their baked frames."
        case .geometryScene: return "Evaluate geometry nodes that use curves, other objects and object inputs."
        case .sculptTools: return "Keep face sets on meshes, folded faces on detail levels, and saved brushes with stamps or automatic protection."
        case .boneRelations: return "Evaluate bones that follow curves, objects or other bones, keyed bone scale, and saved poses with IK goals."
        case .riggedSculpts: return "Bend sculpt levels with the bones of their cage."
        case .shapedFog: return "Keep fog in the shape of a mesh."
        case .firelight: return "Keep how strongly flames light their surroundings."
        case .vertexGroups: return "Keep vertex groups, areas and visibility of modifiers, and modifiers such as waves, picture relief and build up."
        case .modelingTools: return "Keep smooth surfaces, bevel weights, and the profile, corner shape and rounded corners of bevel modifiers."
        case .largePictures: return "Render pictures of more than 4,096 pixels a side."
        case .movingPoles: return "Aim elbows and knees at objects that move."
        case .boneGroups: return "Keep the colors of bone groups, and which groups are hidden."
        case .quadSplits: return "Remember which triangles came from a four-sided face when its points moved."
        case .portraitBreeze: return "Bend fitted hair with animated portrait wind."
        case .indexedShapes: return "Index repeated components of dense shapes without rounding."
        case .compactShapeIDs: return "Read exact 32-bit vertex identifiers in dense shapes on a bound mesh."
        case .standaloneIndexedShapes: return "Read indexed shape deltas on meshes without a skin binding."
        case .rigidWeights: return "Store one joint index for a fully attached point of a large mesh."
        case .eightWeights: return "Let points of a mesh follow up to eight bones."
        case .blockHeels: return "Keep the changes to a walk when its boots are raised or lowered."
        case .tiltingFeet: return "Tilt feet with the ground they stand on."
        case .carriedRigs: return "Take bones along when their figure is moved, turned or resized."
        case .ownClips: return "Keep every figure moving with its own clip."
        case .bodyDynamics: return "Keep editable dynamic bone settings on the rig."
        case .animals: return "Keep the settings of animals, so that their shape can be changed."
        case .physics: return "Keep physics settings, joints and solved mesh motion."
        case .blenderVoronoi: return "Evaluate 3D Voronoi cells with Blender sampling."
        case .blenderWave: return "Evaluate wave bands and rings with Blender spacing."
        case .materialColorGroups: return "Edit one base color network across several materials."
        case .materialNodes: return "Keep live material nodes, their pictures and the images made from them."
        case .geometryValues: return "Keep the named values that geometry nodes store on points, faces and copies."
        case .geometryGroupAssets: return "Keep groups of geometry nodes that the library offers, also when no object uses them."
        case .geometryGroups: return "Keep groups of geometry nodes, the settings they offer and the headings of settings."
        case .curveTools: return "Keep curve handle types, swept profiles, and shapes and text that follow another curve."
        case .curveModifiers: return "Bend and repeat meshes along curve objects."
        case .edgeCreases: return "Preserve fractional subdivision crease weights."
        case .childOf: return "Preserve Child Of targets, inverse matrices and influence."
        case .hollowCollision: return "Keep the hulls that follow hollow collision shapes."
        case .followingCollision: return "Keep collision shapes that change with their mesh."
        case .screenSize: return "Keep the largest size on screen of game assets."
        case .farPictures: return "Keep how far-away pictures of game assets were drawn."
        case .gameAssets: return "Keep detail levels and collision shapes for game engines."
        case .paintLayers: return "Keep the paint layers below flattened maps and the original maps."
        case .pointLight: return "Keep light and shadow baked into the points of a mesh apart from its painted colors."
        case .bakedLight: return "Keep light and shadow baked for games."
        case .bakeRecords: return "Notice when a model changed after its textures or light were baked."
        case .surfaceWear: return "Keep wear and dirt settings and the original materials below them."
        case .cadLink: return "Keep MacCad part identities, fixed geometry and local edits."
        case .assetLibraries: return "Keep asset identities, overrides and library references."
        case .textBlocks: return "Keep inert text blocks, their names and syntax."
        case .referencePictures: return "Keep reference pictures, their placement and their size."
        case .drawing: return "Keep drawing layers, stroke timing and pressure."
        case .tracking: return "Keep calibrated markers, masks and camera tracking."
        case .sequenceFraming: return "Keep per-strip picture framing and time maps."
        case .sequenceTimeline: return "Keep source references, time maps and sound edits."
        case .compositeDenoise: return "Read denoise operations and surface guidance passes."
        case .compositeGraph: return "Evaluate the scene-linear compositor graph."
        case .grading: return "Grade linear RGB with Lift, Gamma, Gain or Offset, Power, Slope."
        case .compositeFilter: return "Keep 3 × 3 filters for edges, sharpening, smoothing and shadows."
        case .gaussianBlur: return "Apply a separable Gaussian blur in the compositor."
        case .compositeCanvas: return "Keep compositing operations, their places, sources and use in renders."
        case .shaderAOVs: return "Preserve named shader passes and their material bindings."
        case .filmColor: return "Use the pinned working space and display transform."
        case .calibratedLighting: return "Use physical light units."
        case .realisticSurfaces: return "Reflect light the physically right way in final pictures."
        case .layeredActions: return "Evaluate action strips, weighted channels and rational frame rates."
        case .connectedBones: return "Keep connected bone heads attached to their parent tails."
        case .rigAuthoring: return "Keep bone collections, constraints, corrective dependencies and pose libraries."
        case .propertyAnimation: return "Evaluate animated properties and their driver dependencies."
        case .emptyGroom: return "Keep empty groom layers and their strand settings."
        case .grooms: return "Resolve groom roots and editable guides on their deformed surfaces."
        case .multires: return "Preserve editable sculpt levels and displacement on the original quad cage."
        case .rayPortal: return "Preserve ray origins, directions and transmission tint."
        case .materialPrograms: return "Preserve typed material groups, surface closures and continuous opacity."
        case .surfaceLayers: return "Preserve corner layers, texture map identities and UDIM tile assignments."
        case .relativeArrays: return "Space array copies by the dimensions of the input mesh."
        case .instanceAxes: return "Scale and rotate shared copies around a pivot using fields."
        case .instanceSpace: return "Choose local or object space separately for each copy."
        case .curveSampling: return "Keep evaluated vertices and Blender spacing on curves."
        case .pointTransforms: return "Rotate and stretch copies directly on their source points."
        case .realizationFields: return "Choose the copies and nesting levels to realize using fields."
        case .geometrySockets: return "Preserve Poisson disk spacing and nested realization depth."
        case .geometryFields: return "Evaluate typed geometry fields and shared instance graphs."
        case .sceneLayout: return "Preserve scene membership, collection instances and layer visibility."
        case .surfaceModifiers: return "Evaluate surface-dependent modifiers."
        case .spzCloud: return "Preserve complete SPZ Gaussian clouds alongside viewport proxies."
        case .geometrySources: return "Keep editable geometry and typography alongside their derived meshes."
        case .extendedModifiers: return "Evaluate budgeted expansion and crease or corner rules."
        case .linkedImages: return "Preserve image source identities and their embedded offline copies."
        }
    }

    typealias Requirements = (minimumReader: String, features: [String])

    static func requirements(for snapshot: DocumentSnapshot, limits: StorageLimits,
                             compact: Bool = true, indexedShapes: Bool = true,
                             standaloneIndexedShapes: Bool = false, compactShapeIDs: Bool = false) throws -> Requirements {
        let links = try PackageLinks.inventory(in: snapshot, limits: limits)
        var hasCrease = false
        var weighted = false, bevelWeights = false
        for mesh in snapshot.meshes.values where !(weighted && hasCrease && bevelWeights) {
            for edge in mesh.edges where edge.flags >> 2 != 0 {
                let crease = pg_edge_crease_weight(edge.flags)
                if crease > 0 { hasCrease = true }
                if crease > 0, crease < 1 { weighted = true }
                if pg_edge_bevel_weight(edge.flags) > 0 { bevelWeights = true }
            }
        }
        let extended = hasCrease || snapshot.objects.values.contains { object in
            guard let data = object.kind.meshData else { return false }
            if data.geometryGraph?.nodes.contains(where: {
                $0.kind == .subdivide && ($0.parameters["levels"]?.intValue ?? 1) > 3
            }) == true { return true }
            return data.modifiers.contains { modifier in
                switch modifier.kind {
                case .array(let count, _, _, _, _): return count > 256
                case .subdivide(let levels, let preview, _, let pin):
                    return pin || levels > 3 || (preview ?? 0) > 3
                default: return false
                }
            }
        }
        try snapshot.validateCurveTargets()
        var features: [PackageFeature] = []
        if snapshot.meshes.values.contains(where: \.hasQuadSplits) { features.append(.quadSplits) }
        if weighted { features.append(.edgeCreases) }
        if try snapshot.validateChildOf() { features.append(.childOf) }
        if snapshot.usesBoneAttachments {
            try snapshot.validateBoneAttachments()
            features.append(.boneAttachments)
        }
        if snapshot.usesObjectRules {
            try snapshot.validateBoneAttachments()
            features.append(.objectRules)
        }
        if try snapshot.validateGameAssets() { features.append(.gameAssets) }
        if snapshot.objects.values.contains(where: { $0.gameAsset?.hasFittedHulls == true }) { features.append(.hollowCollision) }
        if snapshot.objects.values.contains(where: { $0.gameAsset?.collisions.contains(where: \.followsMesh) == true }) { features.append(.followingCollision) }
        if snapshot.objects.values.contains(where: { $0.gameAsset?.screenPixels != nil }) { features.append(.screenSize) }
        if snapshot.objects.values.contains(where: { $0.gameAsset?.hasFarPicture == true }) { features.append(.farPictures) }
        if snapshot.objects.values.contains(where: { $0.hair != nil }) { features.append(.hairStyles) }
        // A tone lighter than its source came with drawn hair, and can outlast it.
        if snapshot.objects.values.contains(where: { $0.hair?.layers != nil || $0.hair?.drawn != nil || $0.hair?.swing != nil }) || snapshot.materials.values.contains(where: { ($0.colorLink?.shade ?? 0) > 1 }) { features.append(.hairLayers) }
        if snapshot.objects.values.contains(where: { $0.garment != nil }) { features.append(.outfits) }
        if snapshot.objects.values.contains(where: { $0.garment?.kind == .gloves }) { features.append(.gloves) }
        if snapshot.objects.values.contains(where: { $0.garment?.shirt != nil }) { features.append(.shirtShapes) }
        if snapshot.objects.values.contains(where: { $0.garment?.boot != nil }) { features.append(.bootShapes) }
        if snapshot.objects.values.contains(where: { $0.strap != nil }) { features.append(.straps) }
        if snapshot.objects.values.contains(where: { $0.importSource != nil }) { features.append(.importSources) }
        if snapshot.objects.values.contains(where: { $0.importSource?.figure != nil || $0.importSource?.shapes != nil }) { features.append(.importFigures) }
        if snapshot.objects.values.contains(where: { $0.figure != nil }) { features.append(.faceShapes) }
        if snapshot.objects.values.contains(where: { $0.gameSet != nil }) { features.append(.gameSets) }
        if snapshot.objects.values.contains(where: { $0.ruffle != nil }) { features.append(.ruffles) }
        if try snapshot.validateSurfaceWear() { features.append(.surfaceWear) }
        if snapshot.objects.values.contains(where: { $0.surfaceWear?.recipe.weathers == true }) { features.append(.surfaceAging) }
        if try snapshot.validatePaintLayers() { features.append(.paintLayers) }
        try snapshot.validatePhysics()
        if snapshot.renderSettings.isLarge { features.append(.largePictures) }
        if snapshot.usesPhysics { features.append(.physics) }
        if try snapshot.usesVertexGroups() { features.append(.vertexGroups) }
        try snapshot.validateEffects()
        if snapshot.usesEffects { features.append(.particles) }
        if snapshot.objects.values.contains(where: { $0.volume?.fog?.isShaped == true }) { features.append(.shapedFog) }
        if snapshot.objects.values.contains(where: { ($0.volume?.look.firelight ?? 0) != 0 }) { features.append(.firelight) }
        try snapshot.validateMeshCaches()
        if !snapshot.meshCaches.isEmpty { features.append(.meshCaches) }
        if snapshot.usesVolumes {
            try snapshot.validateVolumes()
            features.append(.volumes)
        }
        if snapshot.cadBinding != nil { features.append(.cadLink) }
        if !snapshot.libraryLinks.isEmpty {
            for link in snapshot.libraryLinks { try link.validate() }
            features.append(.assetLibraries)
        }
        if !snapshot.assets.isEmpty || snapshot.libraryLinks.contains(where: { $0.asset != nil }) {
            try snapshot.validateAssets()
            features.append(.assetMarks)
        }
        if !snapshot.nodeGroups.isEmpty || !snapshot.markedGroupIDs.isEmpty {
            try snapshot.validateNodeGroups()
            features.append(.geometryGroupAssets)
        }
        if !snapshot.textBlocks.isEmpty {
            try TextBlock.validate(snapshot.textBlocks)
            features.append(.textBlocks)
        }
        if !snapshot.referencePictures.isEmpty {
            try ReferencePicture.validate(snapshot.referencePictures, images: snapshot.images)
            features.append(.referencePictures)
        }
        if !snapshot.palettes.isEmpty {
            try ProjectPalette.validate(snapshot.palettes)
            features.append(.projectPalette)
        }
        if !snapshot.keySets.isEmpty {
            try KeySet.validate(snapshot.keySets)
            features.append(.keySets)
        }
        if let resource = snapshot.drawing {
            try resource.validate()
            features.append(.drawing)
        }
        if let resource = snapshot.tracking {
            try resource.validate()
            features.append(.tracking)
        }
        if let resource = snapshot.sequenceTimeline {
            try resource.validate()
            features.append(resource.formatVersion == 2 ? .sequenceFraming : .sequenceTimeline)
        }
        if let graph = snapshot.compositeGraph {
            try graph.validateStructure()
            features.append(.compositeGraph)
            if graph.usesCanvasFeatures { features.append(.compositeCanvas) }
            let effects = Set(graph.nodes.compactMap { node -> CompositeEffectKind? in
                if case .effect(let effect) = node.operation { return effect.kind }
                return nil
            })
            if effects.contains(.gaussianBlur) { features.append(.gaussianBlur) }
            if effects.contains(.liftGammaGain) || effects.contains(.offsetPowerSlope) { features.append(.grading) }
            if effects.contains(.filter) { features.append(.compositeFilter) }
            if graph.nodes.contains(where: { $0.operation.requiresDenoiseReader }) {
                features.append(.compositeDenoise)
            }
        }
        if !snapshot.shaderAOVs.isEmpty {
            try ShaderAOV.validate(snapshot.shaderAOVs, materials: snapshot.materials)
            features.append(.shaderAOVs)
        }
        if let color = snapshot.filmColor {
            try color.validate()
            features.append(.filmColor)
        }
        if snapshot.calibratedLighting { features.append(.calibratedLighting) }
        if snapshot.realisticSurfaces { features.append(.realisticSurfaces) }
        if snapshot.environment.atmosphere.isActive { features.append(.haze) }
        if snapshot.environment.sunSky?.starryNight == true { features.append(.starryNight) }
        if snapshot.environment.showsSoftAurora { features.append(.softAurora) }
        if snapshot.environment.waterLight != 0 { features.append(.waterLight) }
        if snapshot.environment.fullSkyLight { features.append(.fullSkyLight) }
        if snapshot.environment.sunShafts != 0 { features.append(.sunShafts) }
        if snapshot.environment.weather != nil { features.append(.weather) }
        try snapshot.validateActions()
        if snapshot.clips.values.contains(where: { $0.action != nil }) { features.append(.layeredActions) }
        if snapshot.usesAnimationEditing { features.append(.animationEditing) }
        if let animation = snapshot.propertyAnimation {
            try animation.validate(in: snapshot)
            features.append(.propertyAnimation)
            // Older readers can decode these curves but would silently play still hair.
            if animation.custom.contains(where: { $0.path.key == "studio.portrait.breeze.v1" }),
               animation.custom.contains(where: { $0.path.key == "studio.portrait.breezeResponse.v1" }) {
                features.append(.portraitBreeze)
            }
        }
        if indexedShapes {
            if compactShapeIDs && IndexedShapeDeltas.hasBoundCandidate(in: snapshot) {
                features.append(.compactShapeIDs)
            }
            if standaloneIndexedShapes && IndexedShapeDeltas.hasStandaloneCandidate(in: snapshot) {
                features += [.indexedShapes, .standaloneIndexedShapes]
            } else if snapshot.objects.values.contains(where: { object in
                guard let mesh = object.kind.meshData, mesh.skinBinding != nil else { return false }
                return mesh.shapeKeys.contains { IndexedShapeDeltas.eligible($0.vertexDeltas) }
            }) { features.append(.indexedShapes) }
        }
        if compact && snapshot.objects.values.contains(where: { $0.kind.meshData?.skinBinding?.usesCompactWeights == true }) {
            features.append(.rigidWeights)
        }
        if snapshot.objects.values.contains(where: { $0.kind.meshData?.skinBinding?.usesMoreBones == true }) { features.append(.eightWeights) }
        if snapshot.skeletons.values.contains(where: { $0.rigAuthoring != nil }) {
            for rig in snapshot.skeletons.values where rig.rigAuthoring != nil { try rig.validateRig() }
            features.append(.rigAuthoring)
            if snapshot.skeletons.values.contains(where: { $0.rigAuthoring?.collections.contains { $0.color != nil || $0.isHidden } == true }) {
                features.append(.boneGroups)
            }
            if snapshot.skeletons.values.contains(where: { $0.rigAuthoring?.connectedJoints != nil }) {
                features.append(.connectedBones)
            }
        }
        if snapshot.skeletons.values.contains(where: { $0.rigAuthoring?.relations != nil || $0.rigAuthoring?.poses.contains { $0.goals != nil } == true }) ||
            snapshot.clips.values.contains(where: { $0.tracks.contains { if case .jointScale = $0.target { return true }; return false } }) {
            try snapshot.validateRigTargets()
            features.append(.boneRelations)
        }
        if snapshot.skeletons.values.contains(where: { $0.ikConstraints.contains { $0.poleObjectID != nil } }) { features.append(.movingPoles) }
        if snapshot.clips.values.contains(where: { !$0.storedBlockHeels.isEmpty }) { features.append(.blockHeels) }
        if snapshot.skeletons.values.contains(where: { $0.ikConstraints.contains { $0.flatTurn != nil } }) { features.append(.tiltingFeet) }
        if try snapshot.validateShapeKeyTools() { features.append(.shapeKeyTools) }
        if try snapshot.validateBlinking() { features.append(.blinking) }
        if snapshot.skeletons.values.contains(where: { $0.carrier != nil }) { features.append(.carriedRigs) }
        if snapshot.skeletons.values.contains(where: { $0.carrier?.clipID != nil }) { features.append(.ownClips) }
        if snapshot.skeletons.values.contains(where: { $0.bodyDynamics != nil }) { features.append(.bodyDynamics) }
        if snapshot.skeletons.values.contains(where: { $0.animal != nil }) { features.append(.animals) }
        if !snapshot.grooms.isEmpty {
            guard snapshot.grooms.keys.allSatisfy({ snapshot.objects[$0]?.kind.meshData != nil }) else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Groom has no host mesh.")
            }
            features.append(.grooms)
            if snapshot.grooms.values.contains(where: { $0.shape != .plain }) { features.append(.groomShape) }
            if snapshot.grooms.values.contains(where: { $0.guides.isEmpty }) {
                features.append(.emptyGroom)
            }
        }
        try snapshot.validateSculpts()
        if !snapshot.sculpts.isEmpty {
            guard snapshot.sculpts.keys.allSatisfy({ snapshot.meshes[$0] != nil }) else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Sculpt has no cage.")
            }
            features.append(.multires)
            if snapshot.hasRiggedSculpts { features.append(.riggedSculpts) }
        }
        if snapshot.meshes.values.contains(where: \.hasFaceSets) ||
            snapshot.sculpts.values.contains(where: { $0.record.numbersFaceSets || $0.record.folded == true || $0.record.brushes.values.contains { !$0.kind.isOriginal || $0.options != nil } }) {
            features.append(.sculptTools)
        }
        var layers = snapshot.meshes.values.contains(where: \.hasCustomLayers)
        if snapshot.materials.values.contains(where: { $0.shaderGraph?.program?.containsPortal == true }) {
            features.append(.rayPortal)
        }
        var typedMaterials = false
        for material in snapshot.materials.values {
            try material.validateSurface()
            if material.shaderGraph?.formatVersion == 2 || material.alphaMode == .blend ||
                material.anisotropy != 0 || material.volumeDensity != 0 || material.hairRoughness != 0 {
                typedMaterials = true
            }
            if material.allTextureBindings.contains(where: { $0.uvLayerID != nil || $0.udimTiles != nil }) {
                layers = true
            }
            for id in material.referencedImageIDs where snapshot.images[id] == nil {
                throw StorageError.schemaValidationFailed(member: "materials/\(material.id.uuidString).json",
                    detail: "Missing bound image \(id.uuidString).")
            }
        }
        if layers { features.append(.surfaceLayers) }
        if snapshot.usesLightShaping { features.append(.lightShaping) }
        if snapshot.materials.values.contains(where: { $0.bakedLight != nil }) { features.append(.bakedLight) }
        if snapshot.hasPointLight { features.append(.pointLight) }
        if snapshot.materials.values.contains(where: { $0.detailBake != nil || $0.bakedLight?.record != nil }) { features.append(.bakeRecords) }
        for object in snapshot.objects.values { try object.kind.cameraData?.optics.validate() }
        if snapshot.usesCameraOptics {
            for id in snapshot.cameraBackdropImageIDs where snapshot.images[id] == nil { throw PolyCoreError.imageNotFound(id) }
            features.append(.cameraOptics)
        }
        if snapshot.renderSettings.viewLight != nil { features.append(.viewLight) }
        if let realistic = snapshot.renderSettings.realistic, realistic.bounceLimit > 0 { features.append(.bounceLimit) }
        if typedMaterials { features.append(.materialPrograms) }
        if snapshot.materials.values.contains(where: { material in
            material.shaderGraph?.nodes.contains { $0.kind == .waveTexture && $0.parameters["spacing"] == .string("blender") } == true
        }) { features.append(.blenderWave) }
        if snapshot.materials.values.contains(where: { material in
            material.shaderGraph?.nodes.contains { $0.kind == .voronoiTexture && $0.parameters["sampling"] == .string("blender") } == true
        }) { features.append(.blenderVoronoi) }
        if snapshot.materials.values.contains(where: { $0.shaderGraph?.colorGroup != nil }) { features.append(.materialColorGroups) }
        if snapshot.materials.values.contains(where: { $0.shaderGraph?.needsMaterialNodes == true }) { features.append(.materialNodes) }
        if snapshot.materials.values.contains(where: { $0.realSize != nil }) { features.append(.realSize) }
        if snapshot.materials.values.contains(where: { $0.realSize?.heightToWidth != nil }) { features.append(.rectangularTiles) }
        if snapshot.materials.values.contains(where: { $0.tintDepth != 0 }) { features.append(.tintDepth) }
        if snapshot.materials.values.contains(where: { $0.skinProfile != nil }) { features.append(.skinProfile) }
        if snapshot.materials.values.contains(where: { $0.softEdges != 0 }) { features.append(.softEdges) }
        if snapshot.materials.values.contains(where: { $0.anime != nil }) { features.append(.animeLook) }
        if snapshot.materials.values.contains(where: { $0.copyVariety != nil }) { features.append(.variedCopies) }
        if snapshot.materials.values.contains(where: { $0.colorLink != nil }) { features.append(.colorLinks) }
        var usesRealizationFields = false, usesInstanceAxes = false, usesInstanceSpace = false
        var usesPointTransforms = false, usesCurveSampling = false
        var typedGraph = false, usesGeometrySockets = false, readsScene = false, usesGroups = false, storesValues = false
        // Groups of the library can need a newer version even when no object uses them.
        let library = snapshot.nodeGroups.isEmpty ? [] : [GeometryNodeGraph(formatVersion: 2, groups: snapshot.nodeGroups)]
        for (object, graph) in snapshot.objects.values.map({ (Optional($0), $0.kind.meshData?.geometryGraph) }) + library.map({ (nil, $0) }) {
            if let graph {
                if object != nil { try graph.validateForEvaluation() }
                if graph.formatVersion >= 2 { typedGraph = true }
                if graph.usesSceneFeatures { readsScene = true }
                if graph.usesStoredValues { storesValues = true }
                if graph.allNodes.contains(where: { node in
                    guard node.kind == .rotateInstances || node.kind == .scaleInstances else { return false }
                    if node.parameters["pivot"] != nil || node.fields?.outputs["pivot"] != nil { return true }
                    return node.kind == .scaleInstances && (node.parameters["local"] != nil || node.fields?.outputs["axes"] != nil)
                }) { usesInstanceAxes = true }
                if graph.allNodes.contains(where: { node in
                    [.translateInstances, .rotateInstances, .scaleInstances].contains(node.kind) && node.fields?.outputs["local"] != nil
                }) { usesInstanceSpace = true }
                if graph.allNodes.contains(where: { node in
                    guard node.kind == .resampleCurve || node.kind == .curveToPoints else { return false }
                    let mode = node.parameters["mode"]
                    return mode == .string("evaluated") || mode == .string("blenderLength")
                }) { usesCurveSampling = true }
                if graph.allNodes.contains(where: { node in
                    node.kind == .instanceOnPoints && (node.fields?.outputs["rotation"] != nil || node.fields?.outputs["axes"] != nil)
                }) { usesPointTransforms = true }
                if graph.allNodes.contains(where: { $0.kind == .realizeInstances && $0.fields != nil }) {
                    usesRealizationFields = true
                }
                if !graph.groups.isEmpty || graph.inputs.contains(where: { $0.panel != nil }) { usesGroups = true }
                if graph.allNodes.contains(where: {
                    ($0.kind == .distributePointsOnFaces && ($0.parameters["distanceMin"]?.floatValue ?? 0) > 0) ||
                        ($0.kind == .realizeInstances && $0.parameters["depth"] != nil)
                }) { usesGeometrySockets = true }
            }
        }
        if typedGraph { features.append(.geometryFields) }
        if usesGeometrySockets { features.append(.geometrySockets) }
        if snapshot.objects.values.contains(where: { object in
            object.kind.meshData?.modifiers.contains {
                if case .array(_, _, _, _, .some) = $0.kind { return true }
                return false
            } == true
        }) { features.append(.relativeArrays) }
        if usesInstanceAxes { features.append(.instanceAxes) }
        if usesInstanceSpace { features.append(.instanceSpace) }
        if usesCurveSampling { features.append(.curveSampling) }
        if usesPointTransforms { features.append(.pointTransforms) }
        if usesRealizationFields { features.append(.realizationFields) }
        if readsScene { features.append(.geometryScene) }
        if usesGroups { features.append(.geometryGroups) }
        if storesValues { features.append(.geometryValues) }
        if snapshot.sceneLayout != nil { features.append(.sceneLayout) }
        if !links.isEmpty { features.append(.linkedImages) }
        if extended { features.append(.extendedModifiers) }
        if snapshot.objects.values.contains(where: { object in
            guard let data = object.kind.meshData else { return false }
            return data.modifiers.contains(where: { $0.kind.isSurfaceModifier && !$0.kind.isCurveModifier && $0.kind.shaping == nil })
        }) {
            features.append(.surfaceModifiers)
        }
        if snapshot.objects.values.contains(where: { $0.kind.meshData?.modifiers.contains { $0.kind.isCurveModifier } == true }) {
            features.append(.curveModifiers)
        }
        if bevelWeights || snapshot.objects.values.contains(where: { $0.kind.meshData?.modifiers.contains { $0.kind.isShapedBevel } == true })
            || snapshot.geometrySources.values.contains(where: { if case .surface = $0 { return true }; return false }) {
            features.append(.modelingTools)
        }
        if !snapshot.geometrySources.isEmpty {
            guard snapshot.geometrySources.keys.allSatisfy({ snapshot.meshes[$0] != nil }) else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Geometry source has no generated mesh.")
            }
            features.append(.geometrySources)
            if snapshot.geometrySources.values.contains(where: { if case .splats = $0 { return true }; return false }) {
                features.append(.spzCloud)
            }
            if snapshot.geometrySources.values.contains(where: \.usesCurveTools) { features.append(.curveTools) }
        }
        let minimum = features.compactMap { SemanticVersion(parsing: $0.minimumReader) }.max()
        return (minimum?.description ?? PolyStorageModule.currentMinimumReaderVersion, features.map(\.rawValue).sorted())
    }

    static func validate(manifest: PackageManifest, snapshot: DocumentSnapshot, limits: StorageLimits) throws {
        // Legacy large rigs have full records. The scene decoder separately
        // checks that the on-disk representation and declaration agree.
        let requirements = try requirements(for: snapshot, limits: limits,
            compact: manifest.requiredFeatures.contains(Self.rigidWeights.rawValue),
            indexedShapes: manifest.requiredFeatures.contains(Self.indexedShapes.rawValue),
            standaloneIndexedShapes: manifest.requiredFeatures.contains(Self.standaloneIndexedShapes.rawValue),
            compactShapeIDs: manifest.requiredFeatures.contains(Self.compactShapeIDs.rawValue))
        // Projects saved before gloves had a name of their own ask for outfits only.
        var known = manifest.requiredFeatures
        if known.contains(PackageFeature.outfits.rawValue), !known.contains(PackageFeature.gloves.rawValue), requirements.features.contains(PackageFeature.gloves.rawValue) {
            known = (known + [PackageFeature.gloves.rawValue]).sorted()
        }
        guard known == requirements.features,
              let declared = SemanticVersion(parsing: manifest.minimumReaderVersion),
              let required = SemanticVersion(parsing: requirements.minimumReader),
              declared >= required else {
            throw StorageError.schemaValidationFailed(member: "manifest.json",
                detail: "The feature declaration, minimum reader and stored payloads must agree.")
        }
    }
}

/// A linked project always keeps its last verified image bytes. Opening a package never
/// reads external paths. Only explicit commands may resolve links below a caller-selected root.
public enum PackageLinks {
    public struct Source: Equatable, Sendable {
        public let imageID: ImageID
        public let path: String
        public let sha256: String
    }

    public enum Status: Equatable, Sendable {
        case available, offline, changed
    }

    private static let key = "manifest:sourceInventory"

    public static func command(for edited: DocumentSnapshot) throws -> DocumentCommand {
        _ = try inventory(in: edited)
        return .setImageLinks(inventory: edited.unknownOptionalJSON[key])
    }
    private static var invalid: StorageError {
        .schemaValidationFailed(member: "manifest.json", detail: "Invalid linked image source inventory.")
    }

    public static func inventory(in snapshot: DocumentSnapshot, limits: StorageLimits = .default) throws -> [Source] {
        guard let payload = snapshot.unknownOptionalJSON[key] else { return [] }
        let dict = try CanonicalJSONParser.parseObject(data: payload, memberName: key, limits: limits)
        guard dict.count == 2, dict["reason"]?.stringValue == PackageFeature.linkedImages.reason,
              let images = dict["images"]?.arrayValue, !images.isEmpty,
              images.count <= limits.maxInventoryEntries else { throw invalid }
        var seen = Set<ImageID>()
        return try images.map { entry in
            guard let fields = entry.objectValue, fields.count == 3,
                  let id = fields["imageID"]?.stringValue.flatMap(ImageID.init(uuidString:)),
                  seen.insert(id).inserted, let image = snapshot.images[id],
                  let path = fields["path"]?.stringValue,
                  let sha = fields["sha256"]?.stringValue, sha == image.sha256 else { throw invalid }
            try PackagePathValidator.validateRelativeMemberPath(path)
            return Source(imageID: id, path: path, sha256: sha)
        }
    }

    /// Relinking must identify the exact asset, never an unrelated file with a matching name.
    public static func relink(_ snapshot: inout DocumentSnapshot, imageID: ImageID,
                              path: String, authorizedRoot: URL) throws {
        guard let image = snapshot.images[imageID], !image.isMissingOrCorrupt else { throw invalid }
        let source = Source(imageID: imageID, path: path, sha256: image.sha256)
        guard try status(of: source, in: snapshot, authorizedRoot: authorizedRoot) == .available else {
            throw StorageError.inventoryMismatch(member: path, detail: "Source unavailable or differs from embedded image.")
        }
        var sources = try inventory(in: snapshot).filter { $0.imageID != imageID }
        sources.append(source)
        try store(sources, in: &snapshot)
    }

    public static func makeLocal(_ snapshot: inout DocumentSnapshot, imageID: ImageID) throws {
        let links = try inventory(in: snapshot)
        guard links.contains(where: { $0.imageID == imageID }) else { throw invalid }
        try store(links.filter { $0.imageID != imageID }, in: &snapshot)
    }

    public static func pack(_ snapshot: inout DocumentSnapshot) throws {
        try store([], in: &snapshot)
    }

    private static func store(_ sources: [Source], in snapshot: inout DocumentSnapshot) throws {
        guard !snapshot.isReadOnly else { throw StorageError.readOnlyDocument(reason: "Cannot change source links.") }
        for source in try inventory(in: snapshot) {
            guard let image = snapshot.images[source.imageID], !image.isMissingOrCorrupt,
                  PackageCodec.sha256Hex(image.encodedBytes) == source.sha256 else { throw invalid }
        }
        if sources.isEmpty {
            snapshot.unknownOptionalJSON.removeValue(forKey: key)
        } else {
            let images = sources.sorted { $0.imageID < $1.imageID }.map { source in
                CanonicalJSONValue.object(["imageID": .string(source.imageID.uuidString),
                                           "path": .string(source.path), "sha256": .string(source.sha256)])
            }
            snapshot.unknownOptionalJSON[key] = try CanonicalJSONEncoder.encode(.object([
                "reason": .string(PackageFeature.linkedImages.reason), "images": .array(images)
            ]))
        }
    }

    public static func status(of source: Source, in snapshot: DocumentSnapshot, authorizedRoot: URL) throws -> Status {
        guard authorizedRoot.isFileURL, let image = snapshot.images[source.imageID] else { throw invalid }
        try PackagePathValidator.validateRelativeMemberPath(source.path)
        // Traverse by directory descriptor to prevent symlink substitution between checks and reads.
        var fd = open(authorizedRoot.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return .offline }
        defer { close(fd) }
        let parts = source.path.split(separator: "/")
        for (index, part) in parts.enumerated() {
            let flags = O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
            let next = openat(fd, String(part), index + 1 < parts.count ? flags | O_DIRECTORY : flags)
            guard next >= 0 else { return .offline }
            close(fd)
            fd = next
        }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, (attributes.st_mode & S_IFMT) == S_IFREG else { return .offline }
        guard attributes.st_size == image.encodedBytes.count else { return .changed }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.read(upToCount: image.encodedBytes.count + 1) ?? Data()
        return PackageCodec.sha256Hex(data) == source.sha256 ? .available : .changed
    }
}

extension VertexSkinInfluence {
    // Preserve unused slots as well. An artist can edit them after reopen.
    var rigidJointForStorage: UInt16? {
        guard jointIndices == SIMD4(jointIndices.x, 0, 0, 0), moreJoints == .zero,
              weights == SIMD4(1, 0, 0, 0), moreWeights == .zero else { return nil }
        return jointIndices.x
    }
}

extension MeshSkinBinding {
    var usesCompactWeights: Bool {
        vertexWeights.count >= 65_536 && vertexWeights.values.contains { $0.rigidJointForStorage != nil }
    }
}
