import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation
import PolyExchange
import PolyGeometry
import PolyJobs
import PolyMetal
import PolyStorage

// MARK: - MCP Tool Registry & Executor (63 Tools)

internal struct MCPToolRegistry: Sendable {
    let host: any MCPDocumentHost
    let renderEngine: MCPRenderEngine

    init(host: any MCPDocumentHost, renderEngine: MCPRenderEngine) {
        self.host = host
        self.renderEngine = renderEngine
    }

    // MARK: - Tool Schemas (`tools/list`)

    static let allSchemas: [MCPToolSchema] = [
        // 1-9: Document & History
        MCPToolSchema(
            name: "scene_new",
            description: "Create a new MacPoly scene replacing the current document (template: 'default' with cube/camera/light or 'empty').",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "template": MCPSchemaBuilder.string("Scene template to create.", enumValues: ["default", "empty"]),
                "name": MCPSchemaBuilder.string("Optional scene name.")
            ])
        ),
        MCPToolSchema(
            name: "scene_open",
            description: "Open a .macpoly document package from disk into the active session.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "path": MCPSchemaBuilder.string("Filesystem path to the .macpoly package directory.")
                ],
                required: ["path"]
            )
        ),
        MCPToolSchema(
            name: "scene_save",
            description: "Save the current scene as an atomic, verified .macpoly package.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "path": MCPSchemaBuilder.string("Optional destination .macpoly path (defaults to current file path)."),
                "saveCopy": MCPSchemaBuilder.boolean("When true, saves an independent copy with a new document ID.")
            ])
        ),
        MCPToolSchema(
            name: "scene_inspect",
            description: "Inspect the entire scene: counts, world bounds, objects, meshes, materials, cameras, lights, clips, environment, selection, and semanticHash.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_validate",
            description: "Run full topology, modifier stack, material/image resource, and animation validation on the scene.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_diff",
            description: "Compare the current scene's semanticHash and object summary against an optional baselineHash or baselineObjects list.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "baselineHash": MCPSchemaBuilder.string("Previously captured semanticHash to compare against."),
                "baselineObjects": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Optional list of object names or UUIDs to diff against.")
            ])
        ),
        MCPToolSchema(
            name: "scene_undo",
            description: "Undo the most recent committed document transaction.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_redo",
            description: "Redo the most recently undone document transaction.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_history",
            description: "Inspect undo/redo stack availability, counts, action labels, and dirty state.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),

        // 10-20: Objects & Hierarchy
        MCPToolSchema(
            name: "object_add_primitive",
            description: "Add a 3D mesh primitive (cube, plane, uvSphere, cylinder, cone, torus) with optional dimensions, transform, and material.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "kind": MCPSchemaBuilder.string("Primitive geometry kind.", enumValues: ["cube", "plane", "uvSphere", "cylinder", "cone", "torus"]),
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "size": .object(["description": .string("Cube dimensions [x,y,z] or uniform scalar; or plane size.")]),
                    "width": MCPSchemaBuilder.number("Plane width in meters."),
                    "depth": MCPSchemaBuilder.number("Plane depth in meters."),
                    "radius": MCPSchemaBuilder.number("Radius in meters (sphere, cylinder, cone bottom, torus major)."),
                    "radiusBottom": MCPSchemaBuilder.number("Cone bottom radius in meters."),
                    "radiusTop": MCPSchemaBuilder.number("Cone top radius in meters."),
                    "majorRadius": MCPSchemaBuilder.number("Torus major radius in meters."),
                    "minorRadius": MCPSchemaBuilder.number("Torus minor tube radius in meters."),
                    "height": MCPSchemaBuilder.number("Cylinder or cone height in meters."),
                    "segments": MCPSchemaBuilder.integer("Radial/major segment count."),
                    "rings": MCPSchemaBuilder.integer("Sphere ring count."),
                    "minorSegments": MCPSchemaBuilder.integer("Torus minor segment count."),
                    "segX": MCPSchemaBuilder.integer("Plane X subdivisions."),
                    "segZ": MCPSchemaBuilder.integer("Plane Z subdivisions."),
                    "capEnds": MCPSchemaBuilder.boolean("Cap cylinder/cone ends (default true)."),
                    "translation": MCPSchemaBuilder.vec3("World/local translation [x,y,z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Scale [sx,sy,sz] or uniform scalar.")]),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign to slot 0.")
                ],
                required: ["kind"]
            )
        ),
        MCPToolSchema(
            name: "object_add_camera",
            description: "Add a camera object positioned at `position` aimed at `target`, optionally setting it as the active render camera.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "name": MCPSchemaBuilder.string("Optional camera name."),
                "position": MCPSchemaBuilder.vec3("Camera world position [x,y,z]."),
                "target": MCPSchemaBuilder.vec3("Look-at target point [x,y,z] (default [0,0,0])."),
                "focalLengthMM": MCPSchemaBuilder.number("35mm-equivalent perspective focal length in mm (default 36)."),
                "orthographicWidth": MCPSchemaBuilder.number("If set, creates an orthographic camera with this horizontal width in meters."),
                "nearClip": MCPSchemaBuilder.number("Near clip distance in meters (default 0.05)."),
                "farClip": MCPSchemaBuilder.number("Far clip distance in meters (default 1000)."),
                "setActive": MCPSchemaBuilder.boolean("Set as active render camera (default true).")
            ])
        ),
        MCPToolSchema(
            name: "object_add_light",
            description: "Add a directional, point, or spot light aimed at `target`.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "name": MCPSchemaBuilder.string("Optional light name."),
                "kind": MCPSchemaBuilder.string("Light kind.", enumValues: ["directional", "point", "spot"]),
                "position": MCPSchemaBuilder.vec3("Light world position [x,y,z]."),
                "target": MCPSchemaBuilder.vec3("Target point [x,y,z] the light aims toward (default [0,0,0])."),
                "color": MCPSchemaBuilder.vec3("Linear RGB color [r,g,b] (default [1,1,1])."),
                "intensity": MCPSchemaBuilder.number("Intensity (lux for directional, candela for point/spot)."),
                "range": MCPSchemaBuilder.number("Optional finite attenuation range in meters for punctual lights."),
                "innerConeDegrees": MCPSchemaBuilder.number("Spot light inner cone angle in degrees (default 20)."),
                "outerConeDegrees": MCPSchemaBuilder.number("Spot light outer cone angle in degrees (default 35)."),
                "castsShadows": MCPSchemaBuilder.boolean("Whether light casts shadows.")
            ])
        ),
        MCPToolSchema(
            name: "object_add_empty",
            description: "Add an empty hierarchy/pivot null object.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "name": MCPSchemaBuilder.string("Optional empty name."),
                "translation": MCPSchemaBuilder.vec3("Translation [x,y,z] in meters."),
                "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx,ry,rz] in degrees."),
                "scale": .object(["description": .string("Scale [sx,sy,sz] or uniform scalar.")])
            ])
        ),
        MCPToolSchema(
            name: "object_transform",
            description: "Set or offset an object's translation, rotationDegrees, and/or scale.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID."),
                    "translation": MCPSchemaBuilder.vec3("Translation [x,y,z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Scale [sx,sy,sz] or uniform scalar.")]),
                    "relative": MCPSchemaBuilder.boolean("If true, apply as delta relative to current transform (default false).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_duplicate",
            description: "Duplicate an object (optionally sharing base mesh via linked=true, renaming, and offsetting).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID to duplicate."),
                    "linked": MCPSchemaBuilder.boolean("Share base mesh data with source object (default false)."),
                    "newName": MCPSchemaBuilder.string("Optional name for the duplicated object."),
                    "offset": MCPSchemaBuilder.vec3("Translation offset [dx,dy,dz] applied to the duplicate.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_reparent",
            description: "Reparent an object under another object (or null for scene root) while optionally preserving world transform.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Child object name or UUID."),
                    "parent": .object(["description": .string("New parent object name/UUID, or null to unparent to root.")]),
                    "preserveWorld": MCPSchemaBuilder.boolean("Preserve world-space placement (default true).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_delete",
            description: "Delete an object (and optionally preserve its children by reparenting them upward).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID to delete."),
                    "keepChildren": MCPSchemaBuilder.boolean("Preserve children by reparenting them (default false).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_rename",
            description: "Rename an object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID."),
                    "newName": MCPSchemaBuilder.string("New non-empty name.")
                ],
                required: ["object", "newName"]
            )
        ),
        MCPToolSchema(
            name: "object_make_unique",
            description: "Clone a shared mesh into an independent unique mesh owned by this object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_apply_transform",
            description: "Bake object rotation and/or scale directly into the base mesh geometry.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "rotation": MCPSchemaBuilder.boolean("Apply rotation into vertices (default true)."),
                    "scale": MCPSchemaBuilder.boolean("Apply scale into vertices (default true).")
                ],
                required: ["object"]
            )
        ),

        // 21-27: Mesh & Topology Editing
        MCPToolSchema(
            name: "mesh_select_faces",
            description: "Select faces on a mesh by normal direction (+X,-X,+Y,-Y,+Z,-Z, or all) and update active face selection.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "direction": MCPSchemaBuilder.string("Normal direction selector.", enumValues: ["+X", "-X", "+Y", "-Y", "+Z", "-Z", "all"]),
                    "angleToleranceDegrees": MCPSchemaBuilder.number("Max angle from target direction in degrees (default 35).")
                ],
                required: ["object", "direction"]
            )
        ),
        MCPToolSchema(
            name: "mesh_extrude",
            description: "Extrude selected faces (by faceIDs, faceDirection, or current face selection) by `distance`.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "faceIDs": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "Explicit face IDs to extrude."),
                    "faceDirection": MCPSchemaBuilder.string("AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all)."),
                    "angleToleranceDegrees": MCPSchemaBuilder.number("Angle tolerance when using faceDirection (default 35)."),
                    "distance": MCPSchemaBuilder.number("Extrusion distance in meters."),
                    "customDirection": MCPSchemaBuilder.vec3("Optional custom extrusion direction vector [dx,dy,dz].")
                ],
                required: ["object", "distance"]
            )
        ),
        MCPToolSchema(
            name: "mesh_inset",
            description: "Inset selected faces (by faceIDs, faceDirection, or current selection) by `thickness` and optional `depth`.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "faceIDs": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "Explicit face IDs to inset."),
                    "faceDirection": MCPSchemaBuilder.string("AI-ergonomic face selector (+X,-X,+Y,-Y,+Z,-Z,all)."),
                    "angleToleranceDegrees": MCPSchemaBuilder.number("Angle tolerance when using faceDirection (default 35)."),
                    "thickness": MCPSchemaBuilder.number("Inset border thickness in meters."),
                    "depth": MCPSchemaBuilder.number("Optional depth offset along face normal (default 0).")
                ],
                required: ["object", "thickness"]
            )
        ),
        MCPToolSchema(
            name: "mesh_bevel",
            description: "Bevel mesh edges (by edgeIDs, faceDirection, 'all', or current edge selection).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "edgeIDs": MCPSchemaBuilder.array(items: .object(["type": .string("integer")]), description: "Explicit edge IDs to bevel."),
                    "faceDirection": MCPSchemaBuilder.string("Select edges of faces matching direction (+X,-X,+Y,-Y,+Z,-Z) or 'all' for all edges."),
                    "angleToleranceDegrees": MCPSchemaBuilder.number("Angle tolerance when using faceDirection (default 35)."),
                    "width": MCPSchemaBuilder.number("Bevel width in meters."),
                    "segments": MCPSchemaBuilder.integer("Number of bevel profile segments (default 1).")
                ],
                required: ["object", "width"]
            )
        ),
        MCPToolSchema(
            name: "mesh_loop_cut",
            description: "Insert one or more edge loop cuts across a quad ring starting at `edgeID`.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "edgeID": MCPSchemaBuilder.integer("Starting edge ID (defaults to active edge or first mesh edge)."),
                    "cuts": MCPSchemaBuilder.integer("Number of cuts (default 1)."),
                    "slide": MCPSchemaBuilder.number("Slide factor in [-1, 1] (default 0).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_sculpt_stroke",
            description: "Apply a sculpt brush stroke (draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, flatten) across 3D points on a mesh (auto-triangulates if needed).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "brush": MCPSchemaBuilder.string("Sculpt brush kind.", enumValues: ["draw", "smooth", "grab", "inflate", "mask", "crease", "pinch", "clayStrips", "flatten"]),
                    "points": MCPSchemaBuilder.array(items: MCPSchemaBuilder.vec3("3D stroke sample point"), description: "Ordered array of [x,y,z] stroke points."),
                    "radius": MCPSchemaBuilder.number("Brush radius in meters (default 0.5)."),
                    "strength": MCPSchemaBuilder.number("Brush strength (default 0.5)."),
                    "symmetryX": MCPSchemaBuilder.boolean("Enable X-axis mirror symmetry (default false)."),
                    "invert": MCPSchemaBuilder.boolean("Invert brush effect (default false)."),
                    "autoTriangulate": MCPSchemaBuilder.boolean("Automatically commit triangulation before sculpting if mesh has quads/ngons (default true).")
                ],
                required: ["object", "brush", "points"]
            )
        ),
        MCPToolSchema(
            name: "mesh_inspect",
            description: "Inspect detailed mesh topology and metrics: vertex/edge/face/triangle counts, bounds, signed volume, surface area, watertightness, and issues.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID.")
                ],
                required: ["object"]
            )
        ),

        // 28-30: Modifiers
        MCPToolSchema(
            name: "modifier_add",
            description: "Add a non-destructive modifier (mirror, array, bevel, solidify, subdivide, simpleDeform, displace, boolean, remesh, decimate, smooth, wireframe, screw) to a mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "kind": MCPSchemaBuilder.string("Modifier kind.", enumValues: ["mirror", "array", "bevel", "solidify", "subdivide", "simpleDeform", "displace", "boolean", "remesh", "decimate", "smooth", "wireframe", "screw"]),
                    "name": MCPSchemaBuilder.string("Optional custom modifier name."),
                    "enabled": MCPSchemaBuilder.boolean("Enable modifier immediately (default true)."),
                    "axis": MCPSchemaBuilder.string("Mirror / SimpleDeform / Screw axis.", enumValues: ["x", "y", "z"]),
                    "deformMode": MCPSchemaBuilder.string("SimpleDeform mode.", enumValues: ["twist", "bend", "taper"]),
                    "factor": MCPSchemaBuilder.number("SimpleDeform taper factor or Smooth factor [0..1]."),
                    "strength": MCPSchemaBuilder.number("Displace strength in meters (default 0.12)."),
                    "noiseScale": MCPSchemaBuilder.number("Displace 3D fBM noise frequency scale (default 2.5)."),
                    "octaves": MCPSchemaBuilder.integer("Displace noise octaves 1..8 (default 4)."),
                    "seed": MCPSchemaBuilder.integer("Displace deterministic seed (default 421)."),
                    "booleanOp": MCPSchemaBuilder.string("Boolean modifier op.", enumValues: ["union", "difference", "intersect"]),
                    "targetObject": MCPSchemaBuilder.string("Boolean modifier target cutter mesh object name or UUID."),
                    "voxelSize": MCPSchemaBuilder.number("Remesh modifier voxel size in meters (default 0.08)."),
                    "maxResolution": MCPSchemaBuilder.integer("Remesh max grid resolution 16..192 (default 96)."),
                    "ratio": MCPSchemaBuilder.number("Decimate modifier target face ratio 0.02..1.0 (default 0.5)."),
                    "iterations": MCPSchemaBuilder.integer("Smooth modifier Laplacian iterations 1..50 (default 3)."),
                    "replaceOriginal": MCPSchemaBuilder.boolean("Wireframe modifier: replace original faces with struts (default true)."),
                    "steps": MCPSchemaBuilder.integer("Screw modifier angular steps 3..128 (default 24)."),
                    "screwOffset": MCPSchemaBuilder.number("Screw modifier helical axial pitch in meters (default 0.0)."),
                    "weldCenter": MCPSchemaBuilder.boolean("Mirror: weld center seam vertices (default true)."),
                    "weldTolerance": MCPSchemaBuilder.number("Mirror: center weld tolerance in meters (default 0.001)."),
                    "bisect": MCPSchemaBuilder.boolean("Mirror: bisect negative side before mirroring (default true)."),
                    "count": MCPSchemaBuilder.integer("Array: total copy count (default 3)."),
                    "offset": MCPSchemaBuilder.vec3("Array: per-copy translation offset [dx,dy,dz]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Array: per-copy Euler rotation [rx,ry,rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Array: per-copy scale [sx,sy,sz]."),
                    "width": MCPSchemaBuilder.number("Bevel: width in meters (default 0.05)."),
                    "segments": MCPSchemaBuilder.integer("Bevel: segment count (default 2)."),
                    "filter": MCPSchemaBuilder.string("Bevel: edge filter.", enumValues: ["all", "angle", "sharp"]),
                    "angleDegrees": MCPSchemaBuilder.number("Bevel: angle threshold in degrees (default 30)."),
                    "thickness": MCPSchemaBuilder.number("Solidify: shell thickness in meters (default 0.05)."),
                    "solidifyOffset": MCPSchemaBuilder.number("Solidify: offset in [-1, 1] (default 0)."),
                    "createRim": MCPSchemaBuilder.boolean("Solidify: generate connecting rim faces (default true)."),
                    "levels": MCPSchemaBuilder.integer("Subdivide: Catmull-Clark levels (1-3, default 1)."),
                    "viewportLevels": MCPSchemaBuilder.integer("Subdivide: optional reduced viewport levels."),
                    "preserveBoundaries": MCPSchemaBuilder.boolean("Subdivide: keep open boundaries sharp (default true).")
                ],
                required: ["object", "kind"]
            )
        ),
        MCPToolSchema(
            name: "modifier_remove",
            description: "Remove a modifier from a mesh object by modifierID or modifierName.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "modifierID": MCPSchemaBuilder.string("Modifier UUID."),
                    "modifierName": MCPSchemaBuilder.string("Modifier name (used if modifierID omitted).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "modifier_apply_through",
            description: "Bake the modifier stack up to and including the specified modifier into a unique base mesh.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "modifierID": MCPSchemaBuilder.string("Target modifier UUID."),
                    "modifierName": MCPSchemaBuilder.string("Target modifier name (if both omitted, applies all modifiers).")
                ],
                required: ["object"]
            )
        ),

        // 31-35: Surfaces, UVs, Materials & Environment
        MCPToolSchema(
            name: "uv_project",
            description: "Project UV coordinates onto a mesh using planar, box, or cylindrical projection.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "method": MCPSchemaBuilder.string("Projection method.", enumValues: ["planar", "box", "cylindrical"]),
                    "axis": MCPSchemaBuilder.string("Projection axis for planar/cylindrical.", enumValues: ["x", "y", "z"]),
                    "scale": MCPSchemaBuilder.number("UV scale factor (default 1.0).")
                ],
                required: ["object", "method"]
            )
        ),
        MCPToolSchema(
            name: "uv_unwrap_and_pack",
            description: "Unwrap mesh UVs via LSCM (with optional automatic seam marking for closed meshes) and pack UV islands cleanly.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "autoMarkSeams": MCPSchemaBuilder.boolean("Automatically mark UV seams if none exist (default true)."),
                    "textureSize": MCPSchemaBuilder.integer("Target texture resolution for packing padding (default 2048)."),
                    "paddingPixels": MCPSchemaBuilder.integer("Island gutter padding in pixels (default 4).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "material_create",
            description: "Create a PBR 2.0 material with optional studio preset and custom property overrides.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "name": MCPSchemaBuilder.string("Material name."),
                "preset": MCPSchemaBuilder.string(
                    "Optional material preset.",
                    enumValues: ["brushedAluminum", "clearcoatRed", "frostedGlass", "matteCeramic", "warmOak", "darkStone", "gold", "chrome"]
                ),
                "baseColor": MCPSchemaBuilder.array(items: .object(["type": .string("number")]), description: "Linear RGBA [r,g,b,a] or RGB [r,g,b]."),
                "metallic": MCPSchemaBuilder.number("Metallic factor in [0, 1]."),
                "roughness": MCPSchemaBuilder.number("Roughness factor in [0, 1]."),
                "clearcoat": MCPSchemaBuilder.number("Clearcoat factor in [0, 1]."),
                "clearcoatRoughness": MCPSchemaBuilder.number("Clearcoat roughness in [0, 1]."),
                "transmission": MCPSchemaBuilder.number("Glass/dielectric transmission factor in [0, 1]."),
                "ior": MCPSchemaBuilder.number("Index of refraction (default 1.5)."),
                "dispersion": MCPSchemaBuilder.number("V3.1 spectral optical dispersion / diamond fire strength in [0, 1] (default 0.0)."),
                "iridescence": MCPSchemaBuilder.number("V3.4 physical thin-film iridescence strength in [0, 1] (default 0.0)."),
                "iridescenceThicknessNM": MCPSchemaBuilder.number("V3.4 thin-film thickness in nanometers [100..1200] (default 420.0)."),
                "surfacePattern": MCPSchemaBuilder.string(
                    "V3.8/V4.3 built-in zero-texture 3D procedural surface shader pattern (default 'none').",
                    enumValues: ["none", "marble", "woodGrain", "checker", "brushedMetal", "terrazzo", "brick", "carbonWeave", "waterRipples", "hammeredMetal", "hexMosaic", "stainedGlass", "damascusSteel", "circuitTrace", "scales", "herringbone", "goldFiligree", "crackedIce", "knittedFabric", "cobblestone", "moroccanZellige", "obsidianLava", "aztecCarving", "bioluminescentCircuit", "artDecoChevron", "holographicPrism", "crackedEarth", "wovenRattan", "emeraldMoss", "celticKnot", "motherOfPearl", "porcelainKintsugi", "bioluminescentRunes", "terracottaRoofTile", "bioluminescentCoral", "venetianPlaster", "starryOpal", "quiltedLeather", "stainedOakPlanks", "cloisonneEnamel", "celestialStarfield"]
                ),
                "patternScale": MCPSchemaBuilder.number("V3.8 3D procedural pattern spatial frequency in [0.05..100] (default 2.5)."),
                "subsurface": MCPSchemaBuilder.number("V4.1 physically-based Subsurface Scattering (SSS) strength in [0, 1] (default 0.0)."),
                "subsurfaceColor": MCPSchemaBuilder.vec3("V4.1 linear RGB subsurface scatter tint [r,g,b] (default [1.0, 0.42, 0.22])."),
                "emissive": MCPSchemaBuilder.vec3("Linear RGB emissive radiance [r,g,b]."),
                "doubleSided": MCPSchemaBuilder.boolean("Render both sides of faces (default false).")
            ])
        ),
        MCPToolSchema(
            name: "material_assign",
            description: "Assign a material (by name or UUID, or null to clear) to an object's material slot.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "material": .object(["description": .string("Material name or UUID, or null to unassign.")]),
                    "slot": MCPSchemaBuilder.integer("Material slot index (default 0).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "environment_set",
            description: "Configure scene lighting environment preset, exposure, ambient intensity, and HDRI skybox parameters.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "preset": MCPSchemaBuilder.string("Environment lighting preset.", enumValues: ["studio", "daylight", "keyFillRim", "sunset", "courtyard", "auroraNight", "cosmicNebula", "marsDustSky", "emeraldForest", "alpineDawn", "imperialTwilight", "tropicalLagoon", "cyberRainStorm", "andeanCloudSea", "goldenSaharaDunes", "bioluminescentTwilight", "sunlitCoralAtoll", "snowyMountainPeak", "enchantedBiolumForest", "transparent"]),
                "backgroundColor": MCPSchemaBuilder.vec3("Linear RGB background color [r,g,b]."),
                "exposureStops": MCPSchemaBuilder.number("Exposure compensation in EV stops."),
                "ambientIntensity": MCPSchemaBuilder.number("Ambient/IBL intensity (>= 0)."),
                "hdriRotationDegrees": MCPSchemaBuilder.number("HDRI dome azimuth rotation in degrees."),
                "hdriBackgroundBlur": MCPSchemaBuilder.number("HDRI skybox blur factor in [0, 1]."),
                "hdriVisibleInBackground": MCPSchemaBuilder.boolean("Display HDRI dome in the background.")
            ])
        ),

        // 36-38: Animation
        MCPToolSchema(
            name: "clip_create",
            description: "Create a new rational-tick animation clip.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Clip name."),
                    "fps": MCPSchemaBuilder.integer("Frames per second (1-120, default 24)."),
                    "startFrame": MCPSchemaBuilder.integer("Start frame (default 0)."),
                    "endFrame": MCPSchemaBuilder.integer("End frame inclusive (default 47)."),
                    "terminalKeyFrame": MCPSchemaBuilder.integer("Optional seamless loop terminal key frame (e.g. endFrame + 1).")
                ],
                required: ["name"]
            )
        ),
        MCPToolSchema(
            name: "keyframe_insert",
            description: "Insert or replace an animation keyframe on an object's translation, rotation, scale, lightIntensity, or cameraFocalLength track.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "clip": MCPSchemaBuilder.string("Clip name or UUID (defaults to active clip)."),
                    "object": MCPSchemaBuilder.string("Target object name or UUID."),
                    "channel": MCPSchemaBuilder.string("Track channel.", enumValues: ["translation", "rotation", "scale", "lightIntensity", "cameraFocalLength"]),
                    "frame": MCPSchemaBuilder.integer("Integer frame index."),
                    "value": .object(["description": .string("Value: [x,y,z] for translation/scale, [rx,ry,rz] Euler degrees or [x,y,z,w] quat for rotation, or scalar for lightIntensity/cameraFocalLength.")]),
                    "interpolation": MCPSchemaBuilder.string("Interpolation mode (default linear).", enumValues: ["step", "linear", "cubicHermite"])
                ],
                required: ["object", "channel", "frame", "value"]
            )
        ),
        MCPToolSchema(
            name: "pose_evaluate",
            description: "Evaluate scene pose at a given clip and frame, returning world position, rotation, matrix, and world bounds.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "clip": MCPSchemaBuilder.string("Clip name or UUID (defaults to active clip)."),
                "frame": MCPSchemaBuilder.integer("Frame index to evaluate (default 0)."),
                "object": MCPSchemaBuilder.string("Optional object name or UUID to inspect in detail.")
            ])
        ),

        // 39-43: Visual Feedback, Rendering & Exchange
        MCPToolSchema(
            name: "render_frame",
            description: "Render a full-quality Metal PBR raster or hardware ray-traced path tracer frame and return JSON metadata plus an inline base64 sRGB PNG image for visual inspection.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "width": MCPSchemaBuilder.integer("Render width in pixels (16-4096, default 512)."),
                "height": MCPSchemaBuilder.integer("Render height in pixels (16-4096, default 512)."),
                "samples": MCPSchemaBuilder.integer("Raster spatial supersampling count: 1 or 4 (default 1)."),
                "frame": MCPSchemaBuilder.integer("Animation frame to render (default 0)."),
                "clip": MCPSchemaBuilder.string("Optional clip name or UUID."),
                "camera": MCPSchemaBuilder.string("Optional camera object name or UUID."),
                "shadingMode": MCPSchemaBuilder.string("Shading mode (default sceneLit).", enumValues: ["wireframe", "solid", "materialPreview", "sceneLit", "pathTraced"]),
                "engine": MCPSchemaBuilder.string("Render engine: 'raster' (default) or 'pathtracer' (hardware Metal ray-traced path tracer).", enumValues: ["raster", "pathtracer"]),
                "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (1-4096, default 32)."),
                "bounces": MCPSchemaBuilder.integer("Path tracer maximum bounces (1-16, default 6)."),
                "denoise": MCPSchemaBuilder.boolean("Enable À-Trous wavelet denoiser for path tracer (default true)."),
                "apertureFStop": MCPSchemaBuilder.number("Thin-lens depth-of-field aperture f-stop (0 = sharp pinhole, default 0)."),
                "focusDistance": MCPSchemaBuilder.number("Thin-lens focus distance in meters (default 6.0)."),
                "aovDir": MCPSchemaBuilder.string("Optional directory path to export path tracer AOV passes (albedo.png, normal.png, depth.png, beauty-linear.tiff)."),
                "transparent": MCPSchemaBuilder.boolean("Transparent alpha background (default false)."),
                "outputPath": MCPSchemaBuilder.string("Optional file path to save the rendered PNG."),
                "includeBase64Image": MCPSchemaBuilder.boolean("Include inline MCP image content block (default true).")
            ])
        ),
        MCPToolSchema(
            name: "render_multiview_contact_sheet",
            description: "Render a labeled 2x2 multiview contact sheet (Front +Z, Right +X, Top +Y, 3/4 Perspective auto-framed around scene bounds) and return it as an inline PNG.",
            inputSchema: MCPSchemaBuilder.object(properties: [
                "width": MCPSchemaBuilder.integer("Total contact sheet width in pixels (default 1024)."),
                "height": MCPSchemaBuilder.integer("Total contact sheet height in pixels (default 1024)."),
                "frame": MCPSchemaBuilder.integer("Animation frame to render (default 0)."),
                "clip": MCPSchemaBuilder.string("Optional clip name or UUID."),
                "shadingMode": MCPSchemaBuilder.string("Shading mode (default sceneLit).", enumValues: ["wireframe", "solid", "materialPreview", "sceneLit"]),
                "samples": MCPSchemaBuilder.integer("Samples per pixel: 1 or 4 (default 1)."),
                "outputPath": MCPSchemaBuilder.string("Optional file path to save the contact sheet PNG."),
                "includeBase64Image": MCPSchemaBuilder.boolean("Include inline MCP image content block (default true).")
            ])
        ),
        MCPToolSchema(
            name: "render_movie",
            description: "Render an animated frame range and encode it natively into MP4 (H.264/HEVC) or QuickTime ProRes (.mov).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "clip": MCPSchemaBuilder.string("Clip name or UUID (defaults to active clip)."),
                    "startFrame": MCPSchemaBuilder.integer("Start frame (defaults to clip startFrame or 0)."),
                    "endFrame": MCPSchemaBuilder.integer("End frame inclusive (defaults to clip endFrame or 23)."),
                    "width": MCPSchemaBuilder.integer("Movie width in pixels (default 640, even for H.264/HEVC/ProRes422)."),
                    "height": MCPSchemaBuilder.integer("Movie height in pixels (default 360, even for H.264/HEVC)."),
                    "samples": MCPSchemaBuilder.integer("Samples per pixel: 1 or 4 (default 1)."),
                    "format": MCPSchemaBuilder.string("Output movie format (default mp4H264).", enumValues: ["mp4H264", "mp4HEVC", "proRes422", "proRes4444"]),
                    "camera": MCPSchemaBuilder.string("Optional camera object name or UUID."),
                    "shadingMode": MCPSchemaBuilder.string("Shading mode (default sceneLit).", enumValues: ["wireframe", "solid", "materialPreview", "sceneLit"]),
                    "outputPath": MCPSchemaBuilder.string("Destination movie file path (.mp4 or .mov)."),
                    "overwrite": MCPSchemaBuilder.boolean("Overwrite existing output file (default true).")
                ],
                required: ["outputPath"]
            )
        ),
        MCPToolSchema(
            name: "export_glb",
            description: "Export the current scene to a glTF 2.0 binary (.glb) file with explicit loss approval.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .glb file path."),
                    "allowLoss": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Approved loss codes (lighting, optics, materials, animation, hierarchy, or all)."),
                    "overwrite": MCPSchemaBuilder.boolean("Overwrite existing file (default true).")
                ],
                required: ["outputPath"]
            )
        ),
        MCPToolSchema(
            name: "export_obj",
            description: "Export the scene (or a specific object) to Wavefront .obj with explicit loss approval.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .obj file path."),
                    "object": MCPSchemaBuilder.string("Optional single object name or UUID to export."),
                    "allowLoss": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Approved loss codes (lighting, optics, materials, animation, hierarchy, or all)."),
                    "overwrite": MCPSchemaBuilder.boolean("Overwrite existing file (default true).")
                ],
                required: ["outputPath"]
            )
        ),
        MCPToolSchema(
            name: "export_usdz",
            description: "Export the scene (with PBR materials, embedded textures, cameras, lights, and animation timeSamples) to a 64-byte-aligned Apple Quick Look / RealityKit .usdz package.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .usdz file path."),
                    "includeAnimation": MCPSchemaBuilder.boolean("Include active animation clip timeSamples (default true)."),
                    "allowLoss": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Approved loss codes if any (e.g. optics, animation, or all)."),
                    "overwrite": MCPSchemaBuilder.boolean("Overwrite existing file (default true).")
                ],
                required: ["outputPath"]
            )
        ),

        // 44-51: V1.3 Advanced Modeling, Curves, 3D Text, Remeshing, Decimation & High-to-Low Baking
        MCPToolSchema(
            name: "mesh_boolean",
            description: "Run exact CSG Boolean (union, difference, or intersection) between objectA and objectB, storing the result into objectA.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objectA": MCPSchemaBuilder.string("Primary target mesh object name or UUID (modified in place)."),
                    "objectB": MCPSchemaBuilder.string("Secondary operand/cutter mesh object name or UUID."),
                    "operation": MCPSchemaBuilder.string("Boolean operation to perform.", enumValues: ["union", "difference", "intersection"]),
                    "deleteB": MCPSchemaBuilder.boolean("Delete objectB after Boolean completes (default false).")
                ],
                required: ["objectA", "objectB", "operation"]
            )
        ),
        MCPToolSchema(
            name: "mesh_bisect",
            description: "Slice a mesh along a 3D plane (dot(p - planeOrigin, planeNormal) == 0), optionally clearing inner/outer half-space and capping the cut.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "planeOrigin": MCPSchemaBuilder.vec3("Point on cutting plane [x,y,z] (default [0,0,0])."),
                    "planeNormal": MCPSchemaBuilder.vec3("Cutting plane normal [nx,ny,nz] (default [0,1,0])."),
                    "clearInner": MCPSchemaBuilder.boolean("Remove geometry on the negative normal side (default false)."),
                    "clearOuter": MCPSchemaBuilder.boolean("Remove geometry on the positive normal side (default false)."),
                    "fillCap": MCPSchemaBuilder.boolean("Cap the planar cut cross-section when clearing a half-space (default true)."),
                    "space": MCPSchemaBuilder.string("Coordinate space of planeOrigin/planeNormal: 'world' (default) or 'local'.", enumValues: ["world", "local"])
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_voxel_remesh",
            description: "Rebuild a mesh into a clean watertight manifold using SDF Surface Nets voxel remeshing.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "voxelSize": MCPSchemaBuilder.number("Voxel edge size in meters (default 0.1)."),
                    "maxResolution": MCPSchemaBuilder.integer("Maximum grid resolution per axis safety cap (default 128, range 16...256).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_decimate",
            description: "Reduce triangle/face count using topology-preserving Garland-Heckbert Quadric Error Metrics (QEM) decimation.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "targetRatio": MCPSchemaBuilder.number("Target face retention ratio strictly in (0.01, 1.0), e.g. 0.5 keeps ~50%."),
                    "preserveBoundaries": MCPSchemaBuilder.boolean("Preserve open mesh boundary edges during collapse (default true).")
                ],
                required: ["object", "targetRatio"]
            )
        ),
        MCPToolSchema(
            name: "object_add_curve_sweep",
            description: "Create a 3D mesh by sweeping a circular profile along a 3D polyline/curve path (pipes, handles, moldings).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "points": MCPSchemaBuilder.array(items: MCPSchemaBuilder.vec3("3D path point [x,y,z]."), description: "Ordered 3D path vertices [[x,y,z], ...] (minimum 2 points)."),
                    "closed": MCPSchemaBuilder.boolean("Close path into a loop (default false)."),
                    "radius": MCPSchemaBuilder.number("Tube cross-section radius in meters (default 0.1)."),
                    "segments": MCPSchemaBuilder.integer("Radial profile segments (default 16, min 3)."),
                    "capEnds": MCPSchemaBuilder.boolean("Cap open start/end faces (default true)."),
                    "translation": MCPSchemaBuilder.vec3("Optional object translation [x,y,z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Optional Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Optional scale [sx,sy,sz] or uniform scalar.")]),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign to slot 0.")
                ],
                required: ["points"]
            )
        ),
        MCPToolSchema(
            name: "object_add_lathe",
            description: "Create a rotationally symmetric 3D mesh by revolving a 2D [radius, heightY] profile around the +Y axis (vases, cups, spindles).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "profile": MCPSchemaBuilder.array(
                        items: .object([
                            "type": .string("array"),
                            "items": .object(["type": .string("number")]),
                            "minItems": .int(2),
                            "maxItems": .int(2)
                        ]),
                        description: "2D profile points [[radius, y], ...] (minimum 2 points, radius >= 0)."
                    ),
                    "radialSegments": MCPSchemaBuilder.integer("Number of rotational segments around +Y (default 32, min 3)."),
                    "sweepDegrees": MCPSchemaBuilder.number("Sweep angle in degrees (default 360 for full closed revolution)."),
                    "capEnds": MCPSchemaBuilder.boolean("Cap open ends (default true)."),
                    "translation": MCPSchemaBuilder.vec3("Optional object translation [x,y,z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Optional Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Optional scale [sx,sy,sz] or uniform scalar.")]),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign to slot 0.")
                ],
                required: ["profile"]
            )
        ),
        MCPToolSchema(
            name: "object_add_3d_text",
            description: "Generate an extruded, optionally beveled 3D typography mesh from text using CoreText glyph outlines.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "text": MCPSchemaBuilder.string("Text string to extrude into 3D geometry."),
                    "fontName": MCPSchemaBuilder.string("PostScript or display font name (default 'Helvetica Neue Bold')."),
                    "heightMeters": MCPSchemaBuilder.number("Normalized overall text height in meters (default 1.0)."),
                    "depth": MCPSchemaBuilder.number("Extrusion thickness along Z in meters (default 0.2)."),
                    "bevelSize": MCPSchemaBuilder.number("Front/back bevel size in meters (default 0.02)."),
                    "translation": MCPSchemaBuilder.vec3("Optional object translation [x,y,z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Optional Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Optional scale [sx,sy,sz] or uniform scalar.")]),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign to slot 0.")
                ],
                required: ["text"]
            )
        ),
        MCPToolSchema(
            name: "bake_maps",
            description: "Bake high-poly surface detail onto a low-poly mesh's UV layout (tangentNormal, ambientOcclusion, curvature, or height), optionally assigning the PNG to the low-poly material and/or saving to disk.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "lowPolyObject": MCPSchemaBuilder.string("Target low-poly mesh object name or UUID (must have UVs)."),
                    "highPolyObject": MCPSchemaBuilder.string("Source high-poly mesh object name or UUID."),
                    "mapType": MCPSchemaBuilder.string("Baked map type.", enumValues: ["tangentNormal", "ambientOcclusion", "curvature", "height"]),
                    "width": MCPSchemaBuilder.integer("Texture width in pixels (default 1024, range 16...8192)."),
                    "height": MCPSchemaBuilder.integer("Texture height in pixels (default 1024, range 16...8192)."),
                    "cageDistance": MCPSchemaBuilder.number("Ray projection cage offset distance in meters (default 0.15)."),
                    "aoSamples": MCPSchemaBuilder.integer("Cosine-hemisphere ray count for ambientOcclusion (default 32)."),
                    "marginPixels": MCPSchemaBuilder.integer("UV seam bleed dilation margin in pixels (default 8)."),
                    "assignToMaterial": MCPSchemaBuilder.boolean("Embed and assign baked PNG to lowPolyObject's slot 0 material (default true)."),
                    "outputPath": MCPSchemaBuilder.string("Optional file path to save the baked PNG on disk."),
                    "includeBase64Image": MCPSchemaBuilder.boolean("Include inline MCP image content block (default false).")
                ],
                required: ["lowPolyObject", "highPolyObject", "mapType"]
            )
        ),

        // 52-57: V1.5 Character Rigging, Skinning, IK & Shape Keys
        MCPToolSchema(
            name: "rig_create_skeleton",
            description: "Create a skeletal armature with either a 2-bone arm/leg preset ('twoBone') or an explicit parent-before-child joint chain, returning the skeleton UUID and joint UUIDs.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional armature name (default 'ArmRig' for twoBone or 'Armature')."),
                    "preset": MCPSchemaBuilder.string("Skeleton preset ('twoBone' when joints omitted, or 'custom').", enumValues: ["twoBone", "custom"]),
                    "origin": MCPSchemaBuilder.vec3("Root joint world origin [x,y,z] in meters (default [0,0,0])."),
                    "upperLength": MCPSchemaBuilder.number("Upper bone length in meters for 'twoBone' preset (default 1.0)."),
                    "lowerLength": MCPSchemaBuilder.number("Lower bone length in meters for 'twoBone' preset (default 1.0)."),
                    "joints": MCPSchemaBuilder.array(
                        items: MCPSchemaBuilder.object(
                            properties: [
                                "name": MCPSchemaBuilder.string("Unique joint name within the skeleton."),
                                "parentName": MCPSchemaBuilder.string("Optional parent joint name (must appear earlier in joints)."),
                                "translation": MCPSchemaBuilder.vec3("Local rest translation [x,y,z] relative to parent (or world if root)."),
                                "rotationDegrees": MCPSchemaBuilder.vec3("Optional local rest Euler XYZ rotation [rx,ry,rz] in degrees."),
                                "boneLength": MCPSchemaBuilder.number("Visual bone length in meters (default 0.5).")
                            ],
                            required: ["name"]
                        ),
                        description: "Explicit ordered joint chain (parent before child)."
                    )
                ]
            )
        ),
        MCPToolSchema(
            name: "rig_bind_automatic_weights",
            description: "Bind a mesh object to a skeleton with automatic smooth distance-envelope skin weights (Linear Blend Skinning or Dual-Quaternion Skinning).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "skeleton": MCPSchemaBuilder.string("Target skeleton name or UUID."),
                    "useDualQuaternion": MCPSchemaBuilder.boolean("Use volume-preserving Dual-Quaternion Skinning (DQS) instead of Linear Blend Skinning (LBS) (default false).")
                ],
                required: ["object", "skeleton"]
            )
        ),
        MCPToolSchema(
            name: "rig_pose_joint",
            description: "Set local pose translation, Euler XYZ rotationDegrees, and/or scale on a named joint in a skeleton.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "skeleton": MCPSchemaBuilder.string("Skeleton name or UUID."),
                    "joint": MCPSchemaBuilder.string("Joint name or UUID."),
                    "translation": MCPSchemaBuilder.vec3("Local joint translation [x,y,z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Local joint Euler XYZ rotation [rx,ry,rz] in degrees."),
                    "scale": .object(["description": .string("Optional local joint scale [sx,sy,sz] or uniform scalar.")]),
                    "resetToRest": MCPSchemaBuilder.boolean("Reset unspecified transform components to rest pose before applying overrides (default false).")
                ],
                required: ["skeleton", "joint"]
            )
        ),
        MCPToolSchema(
            name: "rig_add_ik",
            description: "Add or update an Inverse Kinematics (IK) constraint (2-bone analytic or multi-bone FABRIK) targeting a world position or scene object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "skeleton": MCPSchemaBuilder.string("Skeleton name or UUID."),
                    "endEffectorJoint": MCPSchemaBuilder.string("End-effector joint name or UUID."),
                    "name": MCPSchemaBuilder.string("Optional IK constraint name."),
                    "chainLength": MCPSchemaBuilder.integer("Number of bones in the IK chain (2 = analytic 2-bone IK, >= 3 = FABRIK; default 2)."),
                    "targetPosition": MCPSchemaBuilder.vec3("World-space IK target position [x,y,z]."),
                    "targetObject": MCPSchemaBuilder.string("Optional scene object name or UUID to follow as IK target."),
                    "polePosition": MCPSchemaBuilder.vec3("Optional pole vector target position [x,y,z] controlling elbow/knee bend plane."),
                    "weight": MCPSchemaBuilder.number("IK blend weight in [0, 1] (default 1.0)."),
                    "maxIterations": MCPSchemaBuilder.integer("Maximum FABRIK iterations for chains >= 3 (default 12).")
                ],
                required: ["skeleton", "endEffectorJoint"]
            )
        ),
        MCPToolSchema(
            name: "shape_key_add",
            description: "Add a morph target / shape key to a mesh object using explicit vertexDeltas and/or ergonomic procedural morphs (inflateAmount, taperAmount, scaleDelta, offsetDelta).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "name": MCPSchemaBuilder.string("Shape key name (e.g. 'Smile', 'Inflate', 'Taper')."),
                    "weight": MCPSchemaBuilder.number("Initial blend weight in [0, 1] (default 0.0)."),
                    "vertexDeltas": .object(["description": .string("Optional explicit per-vertex deltas: map {\"<vertexID>\": [dx,dy,dz]} or array [{\"vertexID\": 1, \"delta\": [dx,dy,dz]}].")]),
                    "scaleDelta": .object(["description": .string("Optional ergonomic scale morph [sx,sy,sz] or uniform scalar around mesh bounds center (e.g. [1.3, 0.8, 1.3]).")]),
                    "offsetDelta": MCPSchemaBuilder.vec3("Optional ergonomic uniform translation delta [dx,dy,dz] in meters."),
                    "inflateAmount": MCPSchemaBuilder.number("Optional ergonomic smooth-normal outward inflation distance in meters."),
                    "taperAmount": MCPSchemaBuilder.number("Optional ergonomic vertical Y-taper factor narrowing top X/Z (e.g. 0.5 narrows top by 50%).")
                ],
                required: ["object", "name"]
            )
        ),
        MCPToolSchema(
            name: "shape_key_set_weight",
            description: "Set the blend weight [0, 1] on an existing shape key (morph target) of a mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID."),
                    "shapeKey": MCPSchemaBuilder.string("Shape key name or UUID."),
                    "weight": MCPSchemaBuilder.number("Target blend weight in [0, 1].")
                ],
                required: ["object", "shapeKey", "weight"]
            )
        ),

        // 58-63: V1.6 Procedural Geometry & Shader Node Graphs
        MCPToolSchema(
            name: "geo_nodes_create_scatter",
            description: "Attach a deterministic procedural scatter GeometryNodeGraph preset to a mesh object, evaluating it to verify and return placementHashHex, instanceCount, and evaluatedTriangleCount.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed for point distribution and instance variation (default 421)."),
                    "count": MCPSchemaBuilder.integer("Number of points/instances to scatter across mesh faces (default 24, range 1...10000)."),
                    "minScale": MCPSchemaBuilder.number("Minimum uniform instance scale (> 0, default 0.15)."),
                    "maxScale": MCPSchemaBuilder.number("Maximum uniform instance scale (>= minScale, default 0.35)."),
                    "instanceKind": MCPSchemaBuilder.string("Primitive shape to instance at each scattered point (default 'cone').", enumValues: ["cone", "cube", "sphere", "cylinder"])
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "geo_nodes_create_noise_displace",
            description: "Attach a deterministic 3D procedural noise displacement GeometryNodeGraph preset to a mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed for 3D noise (default 42)."),
                    "scale": MCPSchemaBuilder.number("Noise frequency scale (> 0, default 1.5)."),
                    "amplitude": MCPSchemaBuilder.number("Surface displacement amplitude in meters (default 0.25)."),
                    "detail": MCPSchemaBuilder.integer("Fractal octave detail level (1...8, default 3).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "geo_nodes_clear",
            description: "Remove any attached GeometryNodeGraph from a mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "shader_nodes_create_preset",
            description: "Create or update a material with a procedural ShaderNodeGraph preset (marble, voronoi, wood, brushedMetal, checker), compile it to Metal Shading Language (MSL), bake baseColor + metallicRoughness PNG textures, embed them in the material, and optionally assign the material to an object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "preset": MCPSchemaBuilder.string("Procedural shader graph preset.", enumValues: ["marble", "voronoi", "wood", "brushedMetal", "checker"]),
                    "material": MCPSchemaBuilder.string("Optional existing material name or UUID to update (or new material name if not a UUID)."),
                    "name": MCPSchemaBuilder.string("Optional material name when creating a new material."),
                    "resolution": MCPSchemaBuilder.integer("Square texture bake resolution in pixels (16...2048, default 256)."),
                    "object": MCPSchemaBuilder.string("Optional mesh object name or UUID to assign this material to."),
                    "slot": MCPSchemaBuilder.integer("Material slot index when assigning to 'object' (default 0).")
                ],
                required: ["preset"]
            )
        ),
        MCPToolSchema(
            name: "node_graph_validate",
            description: "Validate either an object's geometryGraph, a material's shaderGraph, or a custom JSON node graph ({nodes, links}) for cycles, returning isValid, topologicalOrder, or exact cyclePorts.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Optional mesh object name or UUID whose geometryGraph should be validated."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID whose shaderGraph should be validated."),
                    "graph": MCPSchemaBuilder.object(
                        properties: [
                            "nodes": MCPSchemaBuilder.array(items: .object(["description": .string("Node descriptor string or {id, name} object.")]), description: "Nodes in the custom graph."),
                            "links": MCPSchemaBuilder.array(items: .object(["description": .string("Link object {fromNodeID|from, fromSocket, toNodeID|to, toSocket}.")]), description: "Directed links in the custom graph.")
                        ]
                    ),
                    "nodes": MCPSchemaBuilder.array(items: .object(["description": .string("Node descriptor string or {id, name} object.")]), description: "Top-level custom graph nodes array (alternative to 'graph.nodes')."),
                    "links": MCPSchemaBuilder.array(items: .object(["description": .string("Link object {fromNodeID|from, fromSocket, toNodeID|to, toSocket}.")]), description: "Top-level custom graph links array (alternative to 'graph.links').")
                ]
            )
        ),
        MCPToolSchema(
            name: "shader_nodes_inspect_msl",
            description: "Inspect the compiled Metal Shading Language (MSL) source generated for a material's ShaderNodeGraph.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "material": MCPSchemaBuilder.string("Material name or UUID with an attached shaderGraph.")
                ],
                required: ["material"]
            )
        ),
        // V1.8 Cinema Area Lights & Real-Time Post-Processing
        MCPToolSchema(
            name: "add_area_light",
            description: "Add a physical rectangular softbox area light aimed at a target point, casting soft penumbra shadows in Hardware Path Tracing and smooth softbox highlights in Real-Time Metal.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional light name (default 'Area Softbox')."),
                    "position": MCPSchemaBuilder.vec3("World position [x, y, z] in meters."),
                    "target": MCPSchemaBuilder.vec3("World point [x, y, z] the softbox aims at (default [0, 0, 0])."),
                    "width": MCPSchemaBuilder.number("Emitter width in meters (default 2.0)."),
                    "height": MCPSchemaBuilder.number("Emitter height in meters (default 1.5)."),
                    "color": MCPSchemaBuilder.vec3("Linear RGB color [r, g, b] (default [1, 0.98, 0.95])."),
                    "intensity": MCPSchemaBuilder.number("Light intensity (default 18.0)."),
                    "range": MCPSchemaBuilder.number("Optional finite falloff range in meters."),
                    "castsShadows": MCPSchemaBuilder.boolean("Whether the area light casts soft shadows (default true).")
                ]
            )
        ),
        MCPToolSchema(
            name: "configure_post_process",
            description: "Configure MacPoly's real-time Metal post-processing stack (SSAO, HDR Bloom, FXAA 3.11, Vignette) and scene exposure EV.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "preset": MCPSchemaBuilder.string("Optional quick preset: 'cinema' (enables SSAO + HDR Bloom + FXAA + subtle vignette) or 'off' (disables all post-FX)."),
                    "ssaoEnabled": MCPSchemaBuilder.boolean("Enable real-time depth-based Screen-Space Ambient Occlusion."),
                    "ssaoIntensity": MCPSchemaBuilder.number("SSAO strength [0..2]."),
                    "ssaoRadius": MCPSchemaBuilder.number("SSAO world-space hemisphere radius in meters [0.05..4]."),
                    "bloomEnabled": MCPSchemaBuilder.boolean("Enable linear HDR physically-based bloom."),
                    "bloomThreshold": MCPSchemaBuilder.number("Linear HDR luminance threshold for bloom [0.1..10]."),
                    "bloomIntensity": MCPSchemaBuilder.number("Bloom blend strength [0..2]."),
                    "fxaaEnabled": MCPSchemaBuilder.boolean("Enable FXAA 3.11 post-tonemap edge anti-aliasing."),
                    "vignetteIntensity": MCPSchemaBuilder.number("Subtle radial studio vignette [0..1]."),
                    "toneMapper": MCPSchemaBuilder.string("V4.2 view transform / filmic tone mapper (default 'aces').", enumValues: ["aces", "agx", "neutral"]),
                    "anamorphicGlare": MCPSchemaBuilder.number("V4.6 Panavision horizontal anamorphic streak glare strength [0..1] (default 0.0)."),
                    "chromaticAberration": MCPSchemaBuilder.number("V4.6 radial edge lateral chromatic aberration strength [0..1] (default 0.0)."),
                    "colorLook": MCPSchemaBuilder.string("V5.1–V6.0 Cinema Color Grading Look LUT applied in real-time & Path Tracer resolve (default 'neutral').", enumValues: ["neutral", "kodak2383", "bleachBypass", "cyberNoir", "vintageSepia", "fujiVelvia", "moonlightTeal", "goldenHour"]),
                    "filmGrain": MCPSchemaBuilder.number("V5.1 Subtle 35mm photographic emulsion luminance grain [0..1] (default 0.0)."),
                    "exposureStops": MCPSchemaBuilder.number("Optional camera exposure compensation in EV stops [-6..6].")
                ]
            )
        ),
        // V1.9 One-Click Mesh Auto-Repair & 3D Weight Painting
        MCPToolSchema(
            name: "mesh_auto_repair",
            description: "One-click deterministic C++20 mesh auto-repair: welds coincident vertices, removes degenerate/duplicate faces, caps open boundary holes, and orients consistent outward normals.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID to repair."),
                    "weldTolerance": MCPSchemaBuilder.number("Vertex welding distance tolerance in meters (default 0.00001)."),
                    "fillHoles": MCPSchemaBuilder.boolean("Whether to cap open boundary loops (default true)."),
                    "maxHoleEdges": MCPSchemaBuilder.integer("Maximum boundary loop edge count to cap (default 32)."),
                    "recalculateNormals": MCPSchemaBuilder.boolean("Whether to orient consistent outward normals (default true).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "rig_paint_weights",
            description: "Paint normalized 3D vertex bone weights onto a skinned mesh with spherical cubic falloff (add, subtract, smooth, or set), preserving normalized top-4 influences.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Skinned mesh object name or UUID."),
                    "joint": MCPSchemaBuilder.string("Joint name or 0-based joint index string (e.g. 'Lower' or '1')."),
                    "center": MCPSchemaBuilder.vec3("World-space 3D brush center [x, y, z] in meters."),
                    "radius": MCPSchemaBuilder.number("Spherical brush radius in meters (default 0.5)."),
                    "strength": MCPSchemaBuilder.number("Brush strength in [0, 1] (default 0.8)."),
                    "mode": MCPSchemaBuilder.string("Weight paint brush mode.", enumValues: ["add", "subtract", "smooth", "set"])
                ],
                required: ["object", "joint", "center"]
            )
        ),
        // V2.0 Deterministic Physics Simulation, Native USDZ Import & One-Click Deliver Asset Package
        MCPToolSchema(
            name: "physics_simulate_rigid_bodies",
            description: "Run deterministic fixed-step rigid-body dynamics (gravity, ground plane bounce/friction, pairwise collisions) on selected or all mesh objects and bake the resulting motion into an undoable AnimationClip.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Optional array of mesh object names or UUIDs (defaults to all visible mesh objects)."),
                    "staticObjects": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Optional object names or UUIDs that remain fixed colliders."),
                    "gravity": MCPSchemaBuilder.vec3("Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0])."),
                    "groundY": MCPSchemaBuilder.number("Ground collision plane Y height in meters (default 0.0)."),
                    "frameCount": MCPSchemaBuilder.integer("Number of frames to simulate & bake (default 60)."),
                    "fps": MCPSchemaBuilder.integer("Clip frame rate (default 24)."),
                    "restitution": MCPSchemaBuilder.number("Bounciness in [0, 1] (default 0.35)."),
                    "friction": MCPSchemaBuilder.number("Coulomb surface friction in [0, 1] (default 0.55)."),
                    "clipName": MCPSchemaBuilder.string("Name of the baked animation clip (default 'PhysicsSim').")
                ]
            )
        ),
        MCPToolSchema(
            name: "physics_simulate_cloth",
            description: "Run deterministic XPBD cloth/soft-body draping (gravity, wind, pinned top edge, ground & scene obstacle collisions) on a mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID to drape as cloth."),
                    "gravity": MCPSchemaBuilder.vec3("Gravity vector [x, y, z] in m/s² (default [0, -9.81, 0])."),
                    "wind": MCPSchemaBuilder.vec3("Wind acceleration vector [x, y, z] in m/s² (default [0, 0, 0])."),
                    "steps": MCPSchemaBuilder.integer("Simulation substeps (default 90)."),
                    "stiffness": MCPSchemaBuilder.number("Cloth structural stiffness in [0.05, 1.0] (default 0.92)."),
                    "groundY": MCPSchemaBuilder.number("Optional ground plane Y height in meters (default 0.0)."),
                    "pinTopFraction": MCPSchemaBuilder.number("Fraction [0, 0.5] of top-Y vertices to pin automatically (default 0.05).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "import_usdz",
            description: "Import a native Pixar USD (.usda) or Apple Quick Look (.usdz) file into the active document, restoring hierarchy, meshes, V-flipped UVs, UsdPreviewSurface PBR materials, embedded textures, cameras, and lights.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "path": MCPSchemaBuilder.string("Path to a .usdz or .usda file on disk."),
                    "replaceScene": MCPSchemaBuilder.boolean("If true, replaces the current document with the imported USD scene (default true).")
                ],
                required: ["path"]
            )
        ),
        MCPToolSchema(
            name: "deliver_asset_package",
            description: "One-click multi-platform Asset Delivery Pipeline: validates the scene and atomically produces validated .glb, 64-byte-aligned .usdz, meter-scale .obj, a 2x2 multiview contact sheet PNG preview, and a SHA-256 checksummed delivery-manifest.json.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputDirectory": MCPSchemaBuilder.string("Destination directory path where the delivery package files will be written."),
                    "assetName": MCPSchemaBuilder.string("Base filename stem for exported artifacts (defaults to document name)."),
                    "previewSize": MCPSchemaBuilder.integer("Square resolution of the 2x2 multiview preview contact sheet (default 512)."),
                    "includeBase64Preview": MCPSchemaBuilder.boolean("Include inline PNG preview image block in the MCP response (default true).")
                ],
                required: ["outputDirectory"]
            )
        ),
        // V2.2 Parametric Hard-Surface Generators & One-Click Auto Studio Stage
        MCPToolSchema(
            name: "object_add_rounded_box",
            description: "Add a watertight, manifold filleted/rounded hardware enclosure box with clean bevels and box-projected UVs.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'RoundedBox')."),
                    "width": MCPSchemaBuilder.number("Box width along X in meters (default 2.0)."),
                    "height": MCPSchemaBuilder.number("Box height along Y in meters (default 1.2)."),
                    "depth": MCPSchemaBuilder.number("Box depth along Z in meters (default 1.6)."),
                    "bevelRadius": MCPSchemaBuilder.number("Corner fillet radius in meters (default 0.22)."),
                    "segments": MCPSchemaBuilder.integer("Fillet smoothness segments 1..6 (default 3)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_gear",
            description: "Add a watertight, manifold parametric mechanical spur gear (with optional center shaft bore) oriented around the +Y axis.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'Gear')."),
                    "teeth": MCPSchemaBuilder.integer("Number of gear teeth 6..64 (default 16)."),
                    "outerRadius": MCPSchemaBuilder.number("Outer tip radius in meters (default 1.0)."),
                    "innerRadius": MCPSchemaBuilder.number("Root radius in meters (default 0.78)."),
                    "thickness": MCPSchemaBuilder.number("Gear axial thickness in meters (default 0.28)."),
                    "boreRadius": MCPSchemaBuilder.number("Center shaft hole radius in meters; 0 for solid hub (default 0.25)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_helix",
            description: "Add a parametric 3D helical spring/coil mesh swept with parallel-transport framing and capped ends.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'HelixSpring')."),
                    "radius": MCPSchemaBuilder.number("Coil radius in meters (default 0.65)."),
                    "pitch": MCPSchemaBuilder.number("Vertical pitch per turn in meters (default 0.45)."),
                    "turns": MCPSchemaBuilder.number("Number of full turns 0.5..20 (default 4.0)."),
                    "wireRadius": MCPSchemaBuilder.number("Wire cross-section radius in meters (default 0.08)."),
                    "stepsPerTurn": MCPSchemaBuilder.integer("Path segments per turn 8..48 (default 24)."),
                    "profileSegments": MCPSchemaBuilder.integer("Wire radial segments 6..32 (default 12)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign.")
                ]
            )
        ),
        MCPToolSchema(
            name: "studio_stage_scene",
            description: "One-click Auto Studio Stage: automatically measures visible scene subjects and atomically installs a scaled seamless studio cyclorama backdrop, 3-point Rect Area Softbox lighting rig (Key/Fill/Rim), auto-framed 50mm Hero Camera with calibrated Path Tracer focus distance, and Cinema Post-FX.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "style": MCPSchemaBuilder.string("Studio look-dev preset style (default 'brightProduct').", enumValues: ["brightProduct", "darkDramatic", "warmGallery"]),
                    "includeCyclorama": MCPSchemaBuilder.boolean("Show seamless curved cyclorama infinity backdrop (default true).")
                ]
            )
        ),
        // V2.3 One-Click 360° Turntable Animation Generator
        MCPToolSchema(
            name: "animation_create_turntable",
            description: "One-click 360° seamless looping turntable animation generator: creates an auto-framed orbital 50mm camera clip or object spin clip ready for MP4/HEVC/ProRes export.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "mode": MCPSchemaBuilder.string("Turntable mode (default 'orbitCamera').", enumValues: ["orbitCamera", "spinObject"]),
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID when mode is 'spinObject'."),
                    "frameCount": MCPSchemaBuilder.integer("Total loop frames 12..600 (default 72)."),
                    "fps": MCPSchemaBuilder.integer("Clip frame rate (default 24)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Camera orbit elevation angle in degrees (default 18)."),
                    "focalLengthMM": MCPSchemaBuilder.number("Orbital camera focal length in mm (default 50)."),
                    "clipName": MCPSchemaBuilder.string("Animation clip name (default 'Turntable360').")
                ]
            )
        ),
        // V2.4 Smart UV Auto-Seam & Texel Density Equalizer
        MCPToolSchema(
            name: "uv_smart_unwrap",
            description: "One-click Smart UV Auto-Seam, LSCM Unwrap, Texel Density Equalizer, and Island Packer: automatically detects dihedral angle seams, unwraps all islands, normalizes texel density, and packs with clean pixel padding.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Mesh object name or UUID to unwrap."),
                    "angleThresholdDegrees": MCPSchemaBuilder.number("Dihedral angle threshold in degrees for automatic seam marking (default 45)."),
                    "textureSize": MCPSchemaBuilder.integer("Target texture resolution in pixels (default 2048)."),
                    "paddingPixels": MCPSchemaBuilder.integer("Island gutter padding in pixels (default 4)."),
                    "equalizeTexelDensity": MCPSchemaBuilder.boolean("Normalize uniform texel density across all islands before packing (default true)."),
                    "targetTexelsPerMeter": MCPSchemaBuilder.number("Target texel density in px/m (default 512)."),
                    "clearExistingSeams": MCPSchemaBuilder.boolean("Replace any existing seam flags before auto-seam detection (default true).")
                ],
                required: ["object"]
            )
        ),
        // V2.5 Architectural & Organic Procedural Generators
        MCPToolSchema(
            name: "object_add_fluted_column",
            description: "Add a classical fluted architectural column (square plinth + molded base + sinusoidally fluted shaft with entasis + square abacus capital) resting on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'FlutedColumn')."),
                    "height": MCPSchemaBuilder.number("Total column height in meters (default 3.2)."),
                    "radius": MCPSchemaBuilder.number("Column shaft radius in meters (default 0.28)."),
                    "fluteCount": MCPSchemaBuilder.integer("Number of vertical flutes 8..36 (default 20)."),
                    "fluteDepth": MCPSchemaBuilder.number("Flute carve depth in meters (default 0.022)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_spiral_staircase",
            description: "Add an architectural helical spiral staircase (central structural column + radial treads + outer balusters and swept spiral handrail) resting on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'SpiralStaircase')."),
                    "stepCount": MCPSchemaBuilder.integer("Number of steps 4..64 (default 16)."),
                    "totalHeight": MCPSchemaBuilder.number("Total vertical rise in meters (default 3.2)."),
                    "outerRadius": MCPSchemaBuilder.number("Outer stair radius in meters (default 1.35)."),
                    "innerRadius": MCPSchemaBuilder.number("Central column radius in meters (default 0.24)."),
                    "totalTurns": MCPSchemaBuilder.number("Number of helical turns 0.25..4.0 (default 1.0)."),
                    "includeHandrail": MCPSchemaBuilder.boolean("Include outer balusters and swept spiral handrail (default true)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID to assign.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_procedural_tree",
            description: "Add a deterministic branching 3D courtyard tree (material slot 0 = bark trunk & limbs, material slot 1 = organic foliage canopy clusters) resting on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'ProceduralTree')."),
                    "height": MCPSchemaBuilder.number("Approximate tree height in meters (default 3.6)."),
                    "trunkRadius": MCPSchemaBuilder.number("Base trunk radius in meters (default 0.16)."),
                    "branchDepth": MCPSchemaBuilder.integer("Recursive branching levels 1..3 (default 2)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed (default 421)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [sx, sy, sz]."),
                    "barkMaterial": MCPSchemaBuilder.string("Optional bark material name or UUID (slot 0)."),
                    "foliageMaterial": MCPSchemaBuilder.string("Optional foliage material name or UUID (slot 1).")
                ]
            )
        ),
        // V2.6 Procedural Multi-Biome Terrain & One-Click Articulated IK Character Rig
        MCPToolSchema(
            name: "object_add_terrain",
            description: "Add a deterministic multi-biome procedural 3D landscape mesh (slot 0 = valley meadow, slot 1 = cliff rock, slot 2 = summit snow) with optional diorama base skirt.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'Terrain')."),
                    "style": MCPSchemaBuilder.string("Terrain preset style (default 'alpinePeaks').", enumValues: ["alpinePeaks", "canyonMesa", "rollingHills", "volcanicCrater"]),
                    "width": MCPSchemaBuilder.number("Terrain width along X in meters (default 14.0)."),
                    "depth": MCPSchemaBuilder.number("Terrain depth along Z in meters (default 14.0)."),
                    "maxHeight": MCPSchemaBuilder.number("Peak elevation in meters (default 3.2)."),
                    "resolution": MCPSchemaBuilder.integer("Grid resolution per axis 8..160 (default 64)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed (default 421)."),
                    "skirtBase": MCPSchemaBuilder.boolean("Add architectural diorama side skirts (default true)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "valleyMaterial": MCPSchemaBuilder.string("Optional valley material name or UUID (slot 0)."),
                    "rockMaterial": MCPSchemaBuilder.string("Optional cliff/rock material name or UUID (slot 1)."),
                    "snowMaterial": MCPSchemaBuilder.string("Optional snow/summit material name or UUID (slot 2).")
                ]
            )
        ),
        MCPToolSchema(
            name: "rig_add_articulated_character",
            description: "One-click Articulated IK Character / Studio Robot Rig: atomically creates a sculpted 3-slot PBR character mesh, 15-joint hierarchical SkeletonResource, Dual-Quaternion automatic skin binding, 2-Bone Analytic IK pose constraints, and idle animation clip.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Character object name (default 'StudioRobot')."),
                    "height": MCPSchemaBuilder.number("Character standing height in meters (default 1.85)."),
                    "pose": MCPSchemaBuilder.string("Initial IK pose preset (default 'heroWave').", enumValues: ["neutral", "heroWave", "stride"]),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] in meters."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional armor body material name or UUID (slot 0)."),
                    "accentMaterial": MCPSchemaBuilder.string("Optional joint accent material name or UUID (slot 1)."),
                    "visorMaterial": MCPSchemaBuilder.string("Optional emissive visor material name or UUID (slot 2).")
                ]
            )
        ),
        // V2.7 Precision Layout & Cinema Camera Framing Tools
        MCPToolSchema(
            name: "scene_align_and_distribute",
            description: "Precision multi-object alignment and distribution using evaluated world bounding boxes (groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, stackY) in one atomic undoable transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Ordered array of object names or UUIDs to align or distribute."),
                    "operation": MCPSchemaBuilder.string("Layout operation.", enumValues: ["groundOnY0", "alignCenterX", "alignCenterZ", "distributeX", "distributeZ", "stackY"]),
                    "spacing": MCPSchemaBuilder.number("Gap spacing in meters between adjacent bounding boxes for distribute/stack operations (default 0.25).")
                ],
                required: ["objects", "operation"]
            )
        ),
        MCPToolSchema(
            name: "camera_frame_subject",
            description: "Automatically frame a subject (specified objects or all visible meshes) with a perspective camera from any azimuth/elevation angle and focal length, returning exact calibrated focusDistance for thin-lens optical DoF.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "camera": MCPSchemaBuilder.string("Optional existing camera name or UUID to update (creates a new camera if omitted)."),
                    "name": MCPSchemaBuilder.string("Camera name when creating a new camera (default 'HeroCamera')."),
                    "objects": MCPSchemaBuilder.array(items: .object(["type": .string("string")]), description: "Optional object names/UUIDs to frame (defaults to all visible non-cyclorama meshes)."),
                    "azimuthDegrees": MCPSchemaBuilder.number("Horizontal orbit angle around +Y in degrees (0 = +Z front, 35 = 3/4 front-right, default 32)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Vertical elevation angle in degrees (-60..85, default 24)."),
                    "focalLengthMM": MCPSchemaBuilder.number("Perspective focal length in mm (default 50)."),
                    "distanceScale": MCPSchemaBuilder.number("Framing tightness multiplier (smaller = tighter macro close-up, default 3.1)."),
                    "setActive": MCPSchemaBuilder.boolean("Set as the active render camera (default true).")
                ]
            )
        ),
        // V2.8 Native STL 3D-Printing Exchange & One-Click Print-Prep Validator
        MCPToolSchema(
            name: "export_stl",
            description: "Export evaluated visible scene geometry to a Binary or ASCII .stl file for 3D printing slicers (default unitScale = 1000.0 for millimeters).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .stl file path."),
                    "unitScale": MCPSchemaBuilder.number("Output coordinate scale multiplier (1000.0 = meters to mm, 1.0 = meters; default 1000.0)."),
                    "ascii": MCPSchemaBuilder.boolean("Write ASCII STL instead of compact Binary STL (default false).")
                ],
                required: ["outputPath"]
            )
        ),
        MCPToolSchema(
            name: "import_stl",
            description: "Import a Binary or ASCII .stl file (auto-detected) with spatial vertex welding into a clean manifold mesh object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "path": MCPSchemaBuilder.string("Path to an .stl file on disk."),
                    "unitScale": MCPSchemaBuilder.number("Input scale multiplier to meters (0.001 = mm to meters; default 0.001)."),
                    "name": MCPSchemaBuilder.string("Optional custom object name.")
                ],
                required: ["path"]
            )
        ),
        MCPToolSchema(
            name: "scene_print_prep_check",
            description: "One-click 3D-Printing Readiness Validator: checks every visible mesh for watertightness, non-manifold/open boundary edges, build-plate fit in mm, exact volume in cm³, and estimated PLA filament weight in grams.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "buildVolumeMM": MCPSchemaBuilder.vec3("Printer build volume [X, Y, Z] in millimeters (default [256, 256, 256])."),
                    "infillFraction": MCPSchemaBuilder.number("Infill fraction in [0, 1] for filament mass estimate (default 0.20).")
                ]
            )
        ),
        MCPToolSchema(
            name: "configure_atmosphere",
            description: "Configure physically-based analytical exponential height fog and atmospheric haze shared identically across both Real-Time Metal and Hardware Metal Path Tracer 2.0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "preset": MCPSchemaBuilder.string("Optional one-click atmospheric fog preset.", enumValues: ["clear", "goldenMist", "blueHourHaze", "alpineFog"]),
                    "fogDensity": MCPSchemaBuilder.number("Linear volumetric extinction density in m⁻¹ (0 disables fog; typical 0.01..0.15)."),
                    "fogColor": MCPSchemaBuilder.vec3("Linear RGB in-scattering haze color [r, g, b]."),
                    "fogHeightFalloff": MCPSchemaBuilder.number("Vertical exponential falloff rate in m⁻¹ (higher hugs ground/water; default 0.30)."),
                    "fogBaseHeight": MCPSchemaBuilder.number("World-space Y altitude in meters of peak mist density (default 0.0)."),
                    "fogStartDistance": MCPSchemaBuilder.number("Camera distance in meters before fog begins accumulating (default 0.5)."),
                    "fogMaxOpacity": MCPSchemaBuilder.number("Upper cap on fog opacity in [0, 1] (default 0.88).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_gemstone",
            description: "Add a watertight, razor-faceted Round Brilliant Diamond or Emerald Step-Cut Gemstone engineered for physical dielectric Path Tracing (IOR 1.77–2.42).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "cut": MCPSchemaBuilder.string("Gemstone cut style.", enumValues: ["brilliant", "emerald"]),
                    "radius": MCPSchemaBuilder.number("Girdle radius in meters (default 0.4)."),
                    "crownHeight": MCPSchemaBuilder.number("Crown height above girdle in meters (default 0.16)."),
                    "pavilionDepth": MCPSchemaBuilder.number("Pavilion depth below girdle in meters (default 0.36)."),
                    "facets": MCPSchemaBuilder.integer("Radial facet count for brilliant cut (8..32, default 16)."),
                    "restOnY0": MCPSchemaBuilder.boolean("Shift gemstone vertically so culet/base rests on Y = 0 (default false)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_archway",
            description: "Add a watertight classical semicircular or pointed Gothic stone archway resting cleanly on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "style": MCPSchemaBuilder.string("Archway architectural style.", enumValues: ["semicircular", "gothic"]),
                    "span": MCPSchemaBuilder.number("Inner arch clear span width in meters (default 2.4)."),
                    "height": MCPSchemaBuilder.number("Total archway height in meters (default 3.2)."),
                    "depth": MCPSchemaBuilder.number("Arch depth/thickness along Z in meters (default 0.65)."),
                    "archThickness": MCPSchemaBuilder.number("Masonry ring/pier width in meters (default 0.42)."),
                    "segments": MCPSchemaBuilder.integer("Arch curve segments (6..64, default 20)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_geodesic_dome",
            description: "Add a watertight icosahedral Geodesic Sphere or thin-walled crystal Geodesic Hemisphere Cloche Dome resting on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer dome radius in meters (default 1.2)."),
                    "subdivisions": MCPSchemaBuilder.integer("Icosahedral subdivision frequency (0..3, default 2)."),
                    "hemisphere": MCPSchemaBuilder.boolean("True for thin-walled hemisphere dome on Y = 0; false for full geodesic sphere (default true)."),
                    "wallThickness": MCPSchemaBuilder.number("Glass shell wall thickness in meters when hemisphere=true (default 0.035)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_arched_bridge",
            description: "Add a watertight Venetian arched stone footbridge with curved deck arch, open canal soffit, and twin stone parapets resting on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "span": MCPSchemaBuilder.number("Total bridge span along X in meters (default 6.2)."),
                    "width": MCPSchemaBuilder.number("Walkway width along Z in meters (default 2.2)."),
                    "archRise": MCPSchemaBuilder.number("Arch rise height at mid-span in meters (default 1.45)."),
                    "deckThickness": MCPSchemaBuilder.number("Structural stone arch deck thickness in meters (default 0.34)."),
                    "parapetHeight": MCPSchemaBuilder.number("Side stone parapet wall height in meters (default 0.68)."),
                    "segments": MCPSchemaBuilder.integer("Arch curve segments (8..64, default 24)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_boat_hull",
            description: "Add a watertight, smooth-shaded double-ended Venetian Gondola boat hull with gracefully swept prow and stern sheer.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Hull length along Z in meters (default 3.8)."),
                    "beam": MCPSchemaBuilder.number("Maximum beam width along X in meters (default 0.88)."),
                    "height": MCPSchemaBuilder.number("Midship hull depth in meters (default 0.44)."),
                    "prowCurve": MCPSchemaBuilder.number("Upward sheer curve lift at prow and stern in meters (default 0.52)."),
                    "segments": MCPSchemaBuilder.integer("Longitudinal loft stations (8..48, default 20)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_lantern_post",
            description: "Add a watertight ornate Venetian canal streetlamp post resting on Y = 0 with two material slots (slot 0 = wrought iron shaft/arm/cap, slot 1 = glowing hexagonal lantern glass).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total lamppost height in meters (default 3.2)."),
                    "baseRadius": MCPSchemaBuilder.number("Octagonal base pedestal radius in meters (default 0.18)."),
                    "armReach": MCPSchemaBuilder.number("Horizontal bracket arm overhang along +X in meters (default 0.42)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 0 (wrought iron)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 1 (glowing lantern glass).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_wine_glass",
            description: "Add a watertight thin-walled crystal wine goblet resting on Y = 0 with hollow interior bowl engineered for physical dielectric Path Tracing.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total glass height in meters (default 0.24)."),
                    "bowlRadius": MCPSchemaBuilder.number("Outer bowl radius in meters (default 0.048)."),
                    "stemHeight": MCPSchemaBuilder.number("Stem height in meters (default 0.105)."),
                    "footRadius": MCPSchemaBuilder.number("Base foot radius in meters (default 0.042)."),
                    "wallThickness": MCPSchemaBuilder.number("Glass wall thickness in meters (default 0.0028)."),
                    "segments": MCPSchemaBuilder.integer("Radial revolution segments (16..64, default 32)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_midcentury_chair",
            description: "Add a watertight Mid-Century Modern lounge chair resting on Y = 0 with splayed tapered wood legs, sculpted armrests (slot 0), and contoured upholstery cushions (slot 1).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "seatWidth": MCPSchemaBuilder.number("Seat width along X in meters (default 0.72)."),
                    "seatDepth": MCPSchemaBuilder.number("Seat depth along Z in meters (default 0.68)."),
                    "seatHeight": MCPSchemaBuilder.number("Seat height from floor in meters (default 0.42)."),
                    "backHeight": MCPSchemaBuilder.number("Total backrest height in meters (default 0.84)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 0 (wood frame & legs)."),
                    "upholsteryMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 1 (seat & back cushions).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_pendant_lamp",
            description: "Add a watertight designer spun-metal dome pendant light fixture with ceiling canopy, suspension rod, thin-walled dome shade (slot 0), and glowing Edison bulb (slot 1).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "shadeRadius": MCPSchemaBuilder.number("Outer dome shade radius in meters (default 0.28)."),
                    "shadeHeight": MCPSchemaBuilder.number("Dome shade height in meters (default 0.22)."),
                    "cordLength": MCPSchemaBuilder.number("Suspension rod length above shade in meters (default 0.95)."),
                    "segments": MCPSchemaBuilder.integer("Radial revolution segments (16..64, default 32)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z] of shade bottom rim."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "shadeMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 0 (metal shade & rod)."),
                    "bulbMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 1 (glowing bulb).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_scatter_objects",
            description: "Deterministically scatter linked instances of a source mesh object over a rectangular or circular footprint (or the top surface of a target surface object) in a single atomic undoable batch transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "sourceObject": MCPSchemaBuilder.string("Name or UUID of the mesh object to instance."),
                    "surfaceObject": MCPSchemaBuilder.string("Optional name or UUID of a surface object whose top bounds define the scatter region and resting Y height."),
                    "center": MCPSchemaBuilder.vec3("Scatter center [x, y, z] when surfaceObject is omitted (default [0, 0, 0])."),
                    "radius": MCPSchemaBuilder.number("Scatter radius in meters when surfaceObject is omitted (default 2.0)."),
                    "count": MCPSchemaBuilder.integer("Number of scattered instances (1..128, default 12)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed (default 421)."),
                    "minScale": MCPSchemaBuilder.number("Minimum uniform random scale (default 0.75)."),
                    "maxScale": MCPSchemaBuilder.number("Maximum uniform random scale (default 1.25)."),
                    "randomYaw": MCPSchemaBuilder.boolean("Randomize Y-axis rotation across [0..360°] (default true).")
                ],
                required: ["sourceObject"]
            )
        ),
        MCPToolSchema(
            name: "scene_batch_material_replace",
            description: "Atomically replace every material slot reference to `fromMaterial` with `toMaterial` across all mesh objects in the scene in one undoable batch transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "fromMaterial": MCPSchemaBuilder.string("Source material name or UUID to replace."),
                    "toMaterial": MCPSchemaBuilder.string("Replacement material name or UUID.")
                ],
                required: ["fromMaterial", "toMaterial"]
            )
        ),
        MCPToolSchema(
            name: "object_add_chess_piece",
            description: "Add a watertight, 3D-printable turned Staunton chess piece (king, queen, rook, bishop, knight, or pawn) resting cleanly on Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "piece": MCPSchemaBuilder.string("Staunton piece kind.", enumValues: ["king", "queen", "rook", "bishop", "knight", "pawn"]),
                    "height": MCPSchemaBuilder.number("Optional piece height in meters (defaults to tournament Staunton proportions)."),
                    "segments": MCPSchemaBuilder.integer("Radial lathe segments (12..48, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ],
                required: ["piece"]
            )
        ),
        MCPToolSchema(
            name: "scene_add_chess_set",
            description: "Add a complete inlaid 8×8 luxury chessboard and all 32 instanced Staunton chess pieces in a single atomic undoable transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "style": MCPSchemaBuilder.string("Material theme for board and pieces.", enumValues: ["classicMarbleWalnut", "luxuryGoldObsidian", "crystalIridescent"]),
                    "boardSize": MCPSchemaBuilder.number("Playing surface width in meters (default 0.56)."),
                    "midGamePose": MCPSchemaBuilder.boolean("True for dramatic mid-game center duel; false for opening rank setup (default true).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_grand_piano",
            description: "Add a watertight Steinway-style Concert Grand Piano resting on Y = 0 with S-curved bentwood rim, open angled lid, brass prop stick, cast-gold acoustic harp, 5-octave ivory/ebony keyboard, fluted legs with brass casters, and 3-pedal lyre (slot 0 = lacquer body, slot 1 = cast gold harp & brass, slot 2 = ivory keys).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Grand piano rim length in meters (default 2.25)."),
                    "width": MCPSchemaBuilder.number("Keyboard width in meters (default 1.52)."),
                    "lidAngleDegrees": MCPSchemaBuilder.number("Open lid elevation angle in degrees [0..55] (default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 0 (ebony lacquer body & sharp keys)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 1 (cast-gold harp, lid stick, pedals & casters)."),
                    "keysMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 2 (ivory white natural keys).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_piano_bench",
            description: "Add a watertight tufted concert piano bench resting on Y = 0 with 4 tapered legs (slot 0 = wood frame, slot 1 = leather seat cushion).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Bench width in meters (default 0.86)."),
                    "depth": MCPSchemaBuilder.number("Bench depth in meters (default 0.38)."),
                    "height": MCPSchemaBuilder.number("Seat height in meters (default 0.49)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 0 (wood frame & legs)."),
                    "leatherMaterial": MCPSchemaBuilder.string("Optional material name or UUID for slot 1 (tufted leather cushion).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_lighthouse",
            description: "Add a watertight striped coastal lighthouse tower resting on Y = 0 with cantilevered gallery deck, glowing Fresnel lantern room, and cupola spire (slot 0 = white masonry, slot 1 = crimson stripes & cupola, slot 2 = glowing beacon glass).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total lighthouse height in meters (default 9.5)."),
                    "baseRadius": MCPSchemaBuilder.number("Tower base radius in meters (default 1.45)."),
                    "topRadius": MCPSchemaBuilder.number("Tower neck radius under gallery in meters (default 0.88)."),
                    "stripes": MCPSchemaBuilder.integer("Number of alternating masonry stripes (2..9, default 5)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..48, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "whiteMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (white masonry)."),
                    "redMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (crimson stripes & cupola)."),
                    "beaconMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing Fresnel beacon).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_cliff_island",
            description: "Add a watertight rugged basalt coastal sea-cliff island with a flat lighthouse summit plateau at Y = height and base at Y = 0.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Seafloor base radius in meters (default 6.5)."),
                    "height": MCPSchemaBuilder.number("Cliff plateau height in meters (default 3.2)."),
                    "plateauRadius": MCPSchemaBuilder.number("Flat summit plateau radius in meters (default 2.6)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic noise seed (default 421)."),
                    "segments": MCPSchemaBuilder.integer("Radial cliff segments (12..64, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        // V3.9 Botanical Conservatory Generators (108 Tools!)
        MCPToolSchema(
            name: "object_add_fountain",
            description: "Add a watertight 2-slot Classical Tiered Courtyard Fountain resting on Y = 0 (slot 0 = carved stone basin, baluster stem, tiered bowls & finial; slot 1 = still water pools & rising plume).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "basinRadius": MCPSchemaBuilder.number("Lower stone basin radius in meters (default 1.65)."),
                    "height": MCPSchemaBuilder.number("Total stone fountain height in meters (default 2.35)."),
                    "tiers": MCPSchemaBuilder.integer("Number of upper water bowl tiers (1..3, default 2)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..64, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved marble/stone)."),
                    "waterMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (reflective/refractive water).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_planter",
            description: "Add a watertight 2-slot Neoclassical Botanical Planter Urn resting on Y = 0 (slot 0 = sculpted vessel & rolled lip; slot 1 = rich potting soil mound).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer rim radius in meters (default 0.52)."),
                    "height": MCPSchemaBuilder.number("Planter height in meters (default 0.78)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..64, default 32)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "potMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (terracotta/marble/stone urn)."),
                    "soilMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (potting soil).")
                ]
            )
        ),
        // V4.0 Traditional East-Asian Architectural Generators (110 Native MCP Tools Milestone!)
        MCPToolSchema(
            name: "object_add_pagoda_roof",
            description: "Add a watertight 2-slot curved swept-eave Japanese Pagoda Roof (`Irimoya` upturned corners + ridge beam & finials) resting on Y = 0 (slot 0 = roof tiles & ridge, slot 1 = timber soffit underside).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Roof eave width along X in meters (default 4.6)."),
                    "depth": MCPSchemaBuilder.number("Roof eave depth along Z in meters (default 4.6)."),
                    "height": MCPSchemaBuilder.number("Roof slope rise in meters (default 1.45)."),
                    "eaveFlare": MCPSchemaBuilder.number("Corner upward sweep strength [0..0.85] (default 0.34)."),
                    "segments": MCPSchemaBuilder.integer("Grid subdivision per axis (4..24, default 12)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "tileMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (slate/ceramic roof tiles)."),
                    "soffitMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (cedar timber underside).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_torii_gate",
            description: "Add a watertight 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0 with inward-leaning pillars, curved upturned kasagi lintel, tie-beam, plaque & granite bases (slot 0 = vermilion lacquer, slot 1 = obsidian cap & granite bases).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "span": MCPSchemaBuilder.number("Center-to-center pillar span in meters (default 3.2)."),
                    "height": MCPSchemaBuilder.number("Total gate height in meters (default 4.2)."),
                    "pillarRadius": MCPSchemaBuilder.number("Main pillar radius in meters (default 0.18)."),
                    "segments": MCPSchemaBuilder.integer("Pillar radial segments (10..36, default 20)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "vermilionMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (vermilion lacquer pillars & beams)."),
                    "capMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (black kasagi cap, plaque & stone bases).")
                ]
            )
        ),
        // V4.1 Sculptural Tea Ceremony & Subsurface-Scattering Showcase Generators (112 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_ceramic_teapot",
            description: "Add a watertight 2-slot Artisanal Ceramic / Jade Teapot resting on Y = 0 with bulbous body, S-curved spout, arched handle (slot 0), and domed lid with pearl finial knob (slot 1).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "bodyRadius": MCPSchemaBuilder.number("Teapot belly radius in meters (default 0.52)."),
                    "height": MCPSchemaBuilder.number("Teapot vessel height in meters (default 0.72)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (14..64, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (vessel body, spout & handle)."),
                    "lidMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (domed lid & finial knob).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_pillar_candle",
            description: "Add a watertight 3-slot Sculpted Melted-Top Pillar Candle resting on Y = 0 (slot 0 = beeswax body, slot 1 = braided wick, slot 2 = teardrop glowing candle flame).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Wax pillar radius in meters (default 0.16)."),
                    "height": MCPSchemaBuilder.number("Wax pillar height in meters (default 0.52)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..48, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "waxMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (subsurface-scattering beeswax)."),
                    "wickMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (braided cotton wick)."),
                    "flameMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (emissive teardrop flame).")
                ]
            )
        ),
        // V4.2 Automotive Industrial Design Generators (114 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_concept_supercar",
            description: "Add a watertight 4-slot Concept Electric Hypercar Coupe body aligned along +Z (slot 0 = clearcoat bodywork & GT wing, slot 1 = panoramic cockpit glass canopy, slot 2 = emissive front & rear LED lightbar blades, slot 3 = carbon-fiber aero splitter, skirts & diffuser).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Overall vehicle length along Z in meters (default 4.65)."),
                    "width": MCPSchemaBuilder.number("Overall vehicle width along X in meters (default 2.04)."),
                    "height": MCPSchemaBuilder.number("Overall roofline height in meters (default 1.16)."),
                    "segments": MCPSchemaBuilder.integer("Longitudinal loft stations (14..40, default 26)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (metallic clearcoat car paint)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (tinted panoramic glass canopy)."),
                    "ledMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (emissive LED signature lightbars)."),
                    "carbonMaterial": MCPSchemaBuilder.string("Optional material for slot 3 (carbon-fiber aero trim).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_alloy_wheel",
            description: "Add a watertight 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 with axle along X (slot 0 = performance rubber tire, slot 1 = forged split-spoke alloy rim & hub, slot 2 = ventilated brake rotor & caliper).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer tire radius in meters (default 0.36)."),
                    "width": MCPSchemaBuilder.number("Tire tread width along X in meters (default 0.28)."),
                    "spokes": MCPSchemaBuilder.integer("Number of forged split-spoke pairs (5..12, default 5)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (16..48, default 32)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "tireMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (radial rubber tire)."),
                    "rimMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (forged brushed alloy rim)."),
                    "brakeMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (brake rotor & painted caliper).")
                ]
            )
        ),
        // V4.3 Medieval Fortress & Highland Castle Architectural Generators (116 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_castle_tower",
            description: "Add a watertight 2-slot Medieval Cylindrical Castle Keep / Turret Tower resting on Y = 0 (slot 0 = battered masonry shaft, corbel collar & crenelated merlons; slot 1 = steep conical slate roof & finial).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Tower shaft radius in meters (default 2.1)."),
                    "height": MCPSchemaBuilder.number("Stone masonry height in meters (default 8.4)."),
                    "merlons": MCPSchemaBuilder.integer("Number of crenelated merlon battlements (6..20, default 10)."),
                    "hasSpireRoof": MCPSchemaBuilder.boolean("Include conical slate spire roof & finial (default true)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (14..48, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (ashlar stone masonry)."),
                    "roofMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (conical slate roof).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_battlement_wall",
            description: "Add a watertight Crenelated Stone Castle Curtain Wall Segment resting on Y = 0 aligned along X with battered foundation plinth, corbel cornice, and dual rows of merlons.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Wall span along X in meters (default 7.5)."),
                    "height": MCPSchemaBuilder.number("Wall height in meters (default 4.6)."),
                    "thickness": MCPSchemaBuilder.number("Wall thickness along Z in meters (default 1.15)."),
                    "merlons": MCPSchemaBuilder.integer("Number of merlon pairs along the parapet (2..18, default 6)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "material": MCPSchemaBuilder.string("Optional material name or UUID.")
                ]
            )
        ),
        // V4.4 Precision Optical & Industrial Design Generators (118 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_vintage_camera",
            description: "Add a watertight 3-slot Leica-style Classic Rangefinder Camera Body resting on Y = 0 facing +Z (slot 0 = machined titanium/chrome top & base plates, dials & lens mount; slot 1 = textured vulcanite/carbon-fiber body grip; slot 2 = optical viewfinder glass windows).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Camera body width along X in meters (default 1.42)."),
                    "height": MCPSchemaBuilder.number("Camera body height along Y in meters (default 0.80)."),
                    "depth": MCPSchemaBuilder.number("Camera body depth along Z in meters (default 0.36)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..40, default 24)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "metalMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (satin titanium/chrome plates & dials)."),
                    "gripMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (vulcanite/carbon-fiber chassis wrap)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (viewfinder optical glass).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_camera_lens",
            description: "Add a watertight 3-slot Multi-Ring Prime Cinema Camera Lens Barrel resting vertically on Y = 0 (rotate X +90° to mount horizontally onto a camera facing +Z; slot 0 = anodized black barrel & focus rings; slot 1 = machined chrome/brass bayonet & accent collar; slot 2 = curved multi-coated front optical glass element).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Lens barrel radius in meters (default 0.28)."),
                    "length": MCPSchemaBuilder.number("Lens barrel length along Y in meters (default 0.64)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (16..64, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "barrelMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (anodized black optical barrel)."),
                    "ringMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (chrome/brass bayonet & accent collar)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (iridescent coated optical front element).")
                ]
            )
        ),
        // V4.5 Classical Luthier & Stringed Instrument Generators (120 Native MCP Tools Milestone!)
        MCPToolSchema(
            name: "object_add_violin",
            description: "Add a watertight 3-slot Stradivarius-style Classical Concert Violin standing upright on Y = 0 facing +Z (slot 0 = flamed amber arched soundbox, neck & spiral scroll; slot 1 = African ebony fingerboard, chinrest, tailpiece, pegs & F-holes; slot 2 = carved bridge, 4 taut metallic strings & fine-tuner bar).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Total violin length along Y in meters (default 1.24)."),
                    "width": MCPSchemaBuilder.number("Lower bout width along X in meters (default 0.44)."),
                    "bodyDepth": MCPSchemaBuilder.number("Arched soundbox depth along Z in meters (default 0.095)."),
                    "segments": MCPSchemaBuilder.integer("Loft contour segments (16..48, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (varnished flamed maple/spruce body & scroll)."),
                    "ebonyMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (ebony fingerboard, chinrest, pegs & F-holes)."),
                    "accentMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (bridge, metallic strings & fine-tuner bar).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_violin_bow",
            description: "Add a watertight 2-slot Pernambuco Concert Violin Bow resting along +Y (slot 0 = cambered wood stick, swan-head tip & frog; slot 1 = taut horsehair ribbon, silver thumb winding & pearl adjuster).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Bow length along Y in meters (default 1.48)."),
                    "segments": MCPSchemaBuilder.integer("Camber loft segments (10..32, default 18)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (Pernambuco stick & frog)."),
                    "hairMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (white horsehair ribbon & silver hardware).")
                ]
            )
        ),
        // V4.6 Maritime & Nautical Generators (122 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_sailing_yacht",
            description: "Add a watertight 3-slot Luxury Sailing Yacht resting on waterline Y = 0 facing +Z (slot 0 = sculpted hull & cabin coachroof; slot 1 = carbon mast, boom, spreaders & rigging; slot 2 = billowing aerodynamic 3D mainsail & jib headsail).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Hull overall length along Z in meters (default 7.4)."),
                    "beam": MCPSchemaBuilder.number("Maximum hull beam along X in meters (default 2.05)."),
                    "mastHeight": MCPSchemaBuilder.number("Mast height above deck in meters (default 8.2)."),
                    "segments": MCPSchemaBuilder.integer("Hull longitudinal loft slices (12..40, default 24)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "hullMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (hull & cabin coachroof)."),
                    "mastMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (carbon mast, boom & standing rigging)."),
                    "sailMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (billowing 3D mainsail & jib).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_harbor_pier",
            description: "Add a watertight 2-slot Weathered Timber Harbor Pier / Jetty resting on pilings with deck at Y = deckHeight (slot 0 = planked timber deck, stringer beams & pilings; slot 1 = cast-iron mooring bollards & piling caps).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Pier length along Z in meters (default 8.0)."),
                    "width": MCPSchemaBuilder.number("Pier width along X in meters (default 2.6)."),
                    "deckHeight": MCPSchemaBuilder.number("Deck top elevation above waterline Y = 0 in meters (default 0.72)."),
                    "pilings": MCPSchemaBuilder.integer("Number of piling pairs along the pier (2..12, default 5)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (timber deck planks & pilings)."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (cast-iron bollards & cap rings).")
                ]
            )
        ),
        // V4.7 Intelligent Scene Health Audit, One-Click Auto-Light Director & Art-Deco Metropolis Generators (126 Native MCP Tools!)
        MCPToolSchema(
            name: "scene_health_audit",
            description: "Inspect the entire active scene in milliseconds for rendering, lighting, material, camera, scale, and geometry health issues, returning actionable recommendations for AI agents and studio artists.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_auto_light",
            description: "One-click bounds-calibrated 3-point cinema lighting director: measures visible scene bounds and atomically places mathematically scaled Key, Rim, and Fill Rect Area Lights + matching HDRI dome & AgX/Anamorphic Post-FX.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "mood": MCPSchemaBuilder.string("Cinema lighting mood preset (default 'dramaticNoir').", enumValues: ["dramaticNoir", "goldenCinema", "arcticAurora", "productStudio", "neonCyberpunk"]),
                    "replaceExistingLights": MCPSchemaBuilder.boolean("Remove existing scene lights before adding the calibrated 3-point rig (default false).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_art_deco_skyscraper",
            description: "Add a watertight 3-slot Stepped Art-Deco Skyscraper resting on Y = 0 (slot 0 = stepped limestone/granite tiers & corner piers; slot 1 = glowing vertical Art-Deco window strips; slot 2 = brushed chrome/gold sunburst crown & soaring needle spire).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Base podium width along X in meters (default 4.6)."),
                    "depth": MCPSchemaBuilder.number("Base podium depth along Z in meters (default 4.6)."),
                    "height": MCPSchemaBuilder.number("Total skyscraper height to spire tip in meters (default 18.0)."),
                    "tiers": MCPSchemaBuilder.integer("Number of stepped Art-Deco setback tiers (2..6, default 4)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "masonryMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (stone/granite facade)."),
                    "windowMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (glowing Art-Deco window ribbons)."),
                    "spireMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (chrome/gold sunburst crown & needle spire).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_retro_rocket",
            description: "Add a watertight 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0 (slot 0 = sculpted ogive fuselage & 3 swept delta fins; slot 1 = brass/crimson racing bands, nose spire, porthole bezel & nozzle bell; slot 2 = glowing porthole glass & plasma thruster core).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total rocket height to nose spire tip in meters (default 6.2)."),
                    "radius": MCPSchemaBuilder.number("Maximum fuselage radius in meters (default 0.92)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (16..48, default 36)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "hullMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (chrome/titanium fuselage & swept fins)."),
                    "trimMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (crimson/brass bands, nose needle & landing pods)."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (illuminated portholes & plasma engine core).")
                ]
            )
        ),
        // V4.8 Alpine Railway Heritage Generators (128 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_steam_locomotive",
            description: "Add a watertight 3-slot 19th-Century 4-6-0 Express Steam Locomotive resting on rail top Y = 0 facing +Z (slot 0 = iron boiler, chimney stack, cab & cowcatcher; slot 1 = brass bands, steam domes, coupling rods & 10 wheels; slot 2 = glowing golden headlamp & firebox cab windows).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Locomotive length along Z in meters (default 9.2)."),
                    "width": MCPSchemaBuilder.number("Locomotive width along X in meters (default 2.45)."),
                    "height": MCPSchemaBuilder.number("Height to chimney lip in meters (default 3.75)."),
                    "segments": MCPSchemaBuilder.integer("Boiler radial segments (16..40, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (midnight iron boiler & cab)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (brass domes, boiler bands & driving wheels)."),
                    "lampMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (blazing headlamp & firebox windows).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_stone_viaduct",
            description: "Add a watertight 2-slot Multi-Arch Alpine Stone Railway Viaduct resting on Y = 0 aligned along X (slot 0 = battered masonry piers, semicircular arches & parapet; slot 1 = twin steel railway rails & timber sleepers atop Y = height).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "span": MCPSchemaBuilder.number("Total viaduct span along X in meters (default 30.0)."),
                    "width": MCPSchemaBuilder.number("Viaduct width along Z in meters (default 3.8)."),
                    "height": MCPSchemaBuilder.number("Deck rail elevation above Y = 0 in meters (default 9.5)."),
                    "arches": MCPSchemaBuilder.integer("Number of semicircular stone arches (1..12, default 5)."),
                    "segments": MCPSchemaBuilder.integer("Arch ring segments per bay (8..28, default 18)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (ashlar stone masonry piers & arches)."),
                    "railMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (steel railway tracks & sleepers).")
                ]
            )
        ),
        // V4.9 Ancient Monumental Architecture Generators (130 Native MCP Tools Milestone!)
        MCPToolSchema(
            name: "object_add_pyramid",
            description: "Add a watertight 2-slot Monumental Stepped Pyramid resting on Y = 0 (slot 0 = terraced limestone masonry courses & front ceremonial stairway; slot 1 = gleaming 24k gold pyramidion capstone & gilded sanctuary lintel).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "baseWidth": MCPSchemaBuilder.number("Base square width in meters (default 14.0)."),
                    "height": MCPSchemaBuilder.number("Total pyramid height to apex in meters (default 10.5)."),
                    "steps": MCPSchemaBuilder.integer("Number of terraced limestone courses (3..16, default 7)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (terraced limestone masonry)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (24k gold pyramidion capstone & portal lintel).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_obelisk",
            description: "Add a watertight 2-slot Classical Egyptian / Roman Monolithic Tapered Obelisk resting on Y = 0 (slot 0 = stepped granite pedestal & tapered monolithic shaft; slot 1 = 24k gold pyramidion apex cap & gilded relief collar).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "baseWidth": MCPSchemaBuilder.number("Pedestal base width in meters (default 1.15)."),
                    "height": MCPSchemaBuilder.number("Total obelisk height to gold apex in meters (default 7.8)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (granite pedestal & shaft)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (24k gold pyramidion apex & trim).")
                ]
            )
        ),
        // V5.0 Grand Aviation & Palace Atelier Generators (132 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_hot_air_balloon",
            description: "Add a watertight 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0 (slot 0 = 16-gore scalloped silk envelope engineered for backlit SSS; slot 1 = woven wicker basket, cables, burner ring & equatorial trim band; slot 2 = blazing propane burner flame).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "envelopeRadius": MCPSchemaBuilder.number("Maximum balloon envelope radius in meters (default 2.4)."),
                    "height": MCPSchemaBuilder.number("Total height from gondola base to crown in meters (default 7.4)."),
                    "segments": MCPSchemaBuilder.integer("Azimuthal segments (24..64, default 48)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "silkMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (scalloped SSS silk envelope)."),
                    "basketMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (wicker basket, cables & equatorial trim)."),
                    "flameMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (blazing propane burner jet).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_chandelier",
            description: "Add a watertight 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier with finial at Y = 0 and ceiling canopy at Y = height (slot 0 = gilt-brass baluster column & curved candle arms; slot 1 = faceted crystal prism drops & finial; slot 2 = warm taper candle flames).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer candle-arm radius in meters (default 1.15)."),
                    "height": MCPSchemaBuilder.number("Total drop height in meters (default 1.65)."),
                    "arms": MCPSchemaBuilder.integer("Number of curved brass candle arms (4..16, default 8)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (12..32, default 20)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (gilt-brass column & arms)."),
                    "crystalMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (spectral-dispersion crystal drops)."),
                    "flameMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing candle flames).")
                ]
            )
        ),
        // V5.1 Palace & Grand Library Architectural Generators (134 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_bookshelf",
            description: "Add a watertight 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z (slot 0 = carved walnut cabinet frame, fluted pilasters, plinth, shelves & overhanging crown cornice; slot 1 = varied leather-bound book volumes; slot 2 = gilded brass rolling library ladder, rail & bookends).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Bookshelf width along X in meters (default 2.6)."),
                    "height": MCPSchemaBuilder.number("Total height to cornice top in meters (default 3.2)."),
                    "depth": MCPSchemaBuilder.number("Cabinet depth along Z in meters (default 0.54)."),
                    "tiers": MCPSchemaBuilder.integer("Number of book shelf tiers (3..8, default 5)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved walnut cabinet frame)."),
                    "bookMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (leather-bound book volumes)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (rolling brass ladder, rail & bookends).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_fireplace",
            description: "Add a watertight 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z (slot 0 = marble hearth slab, fluted Ionic jambs, keystone lintel, mantelshelf & overmantel frame; slot 1 = cast-iron fireback, forged grate, finial andirons & firewood logs; slot 2 = glowing ember bed & sculpted fire tongues).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Mantel surround width along X in meters (default 2.4)."),
                    "height": MCPSchemaBuilder.number("Total height including overmantel in meters (default 2.6)."),
                    "depth": MCPSchemaBuilder.number("Hearth & surround depth along Z in meters (default 0.72)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "marbleMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (sculpted marble surround & overmantel)."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (cast-iron firebox, grate, andirons & logs)."),
                    "fireMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (blazing emissive embers & fire tongues).")
                ]
            )
        ),
        // V5.2 Deep-Sea & Abyssal Exploration Generators (136 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_submersible",
            description: "Add a watertight 3-slot Deep-Sea Research Submersible (Alvin / Nautilus style) resting on landing skids at Y = 0, facing +Z (slot 0 = riveted pressure-hull sphere, aft hydro nacelle, propeller, conning tower, diving planes, skids & articulated robotic claw arms; slot 1 = hemispherical acrylic viewport dome & flank portholes; slot 2 = dual bow halogen floodlights & warm cabin console glow).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Pressure-hull sphere radius in meters (default 1.15)."),
                    "length": MCPSchemaBuilder.number("Total nose-to-propeller hull length in meters (default 4.2)."),
                    "segments": MCPSchemaBuilder.integer("Radial segments (16..48, default 28)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "hullMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (pressure hull, nacelle, skids & articulated claw arms)."),
                    "viewportMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (hemispherical acrylic viewport dome & porthole glass)."),
                    "lightMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (bow halogen searchlights & interior cabin glow).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_coral_reef",
            description: "Add a watertight 2-slot Sculptural Staghorn Coral Reef & Bioluminescent Anemone Cluster resting on Y = 0 (slot 0 = porous reef mound & organically bifurcating staghorn coral branches; slot 1 = glowing bioluminescent sea-anemone & tube-coral polyps).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Reef cluster footprint radius in meters (default 1.6)."),
                    "height": MCPSchemaBuilder.number("Reef cluster crown height in meters (default 1.8)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic procedural branching seed (default 421)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "coralMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (calcareous reef rock & staghorn branches)."),
                    "polypMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (bioluminescent sea-anemone polyps & tubes).")
                ]
            )
        ),
        // V5.3 Mastercraft Armory, Scholarly Atelier & 1-Click AI Director Tools (140 Native MCP Tools Milestone!)
        MCPToolSchema(
            name: "object_add_katana",
            description: "Add a watertight 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake display stand at Y = 0 (slot 0 = curved shinogi-zukuri blade with razor kissaki tip engineered for V5.3 `damascusSteel`; slot 1 = gilt-bronze tsuba handguard, habaki collar & wrapped hilt fittings; slot 2 = glossy black-lacquered katana-kake stand & resting curved saya scabbard).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "bladeLength": MCPSchemaBuilder.number("Blade length in meters (0.45..2.5, default 0.78)."),
                    "standIncluded": MCPSchemaBuilder.boolean("Include the two-tier lacquered katana-kake display stand & resting saya scabbard (default true)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bladeMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (forged Damascus steel blade)."),
                    "fittingsMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilt-bronze tsuba, habaki & hilt fittings)."),
                    "lacquerMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (lacquered katana-kake stand & saya scabbard).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_antique_globe",
            description: "Add a watertight 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0 (slot 0 = turned walnut tripod pedestal, baluster column & horizontal zodiac horizon ring; slot 1 = graduated brass meridian arc, polar axis rod & compass medallion; slot 2 = 23.5° tilted terrestrial globe sphere).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Globe sphere radius in meters (0.16..2.0, default 0.34)."),
                    "height": MCPSchemaBuilder.number("Total stand + globe height in meters (default 1.15)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (turned walnut pedestal & zodiac horizon ring)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (graduated brass meridian arc & polar hardware)."),
                    "globeMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (23.5° tilted terrestrial globe sphere).")
                ]
            )
        ),
        MCPToolSchema(
            name: "render_turntable_mp4",
            description: "One-click hardware ray-traced 360° turntable MP4 export (zero keyframe setup required): automatically measures scene bounds, orbits a camera 360° around the hero, ray-traces every frame on Apple Silicon Metal with cached BLASes, and encodes an atomic H.264/HEVC MP4.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .mp4 file path."),
                    "frames": MCPSchemaBuilder.integer("Number of orbit frames around 360° (8..120, default 24)."),
                    "width": MCPSchemaBuilder.integer("Video width in pixels (160..1920, default 640)."),
                    "height": MCPSchemaBuilder.integer("Video height in pixels (120..1080, default 360)."),
                    "fps": MCPSchemaBuilder.integer("Frames per second (12..60, default 24)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel per frame (2..64, default 12)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Camera elevation angle above scene horizon in degrees (default 18.0).")
                ],
                required: ["outputPath"]
            )
        ),
        MCPToolSchema(
            name: "scene_palette_harmonize",
            description: "One-click intelligent scene material palette & cinema color-grade harmonizer: atomically harmonizes scene material albedos, roughness coherence, and matching Cinema Color Look LUT in a single undoable transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "palette": MCPSchemaBuilder.string("Target cinema palette harmony (default 'warmMuseum').", enumValues: ["warmMuseum", "cyberpunkNeon", "nordicMinimal", "royalBaroque", "noirMonochrome"]),
                    "strength": MCPSchemaBuilder.number("Blend strength toward target palette [0..1] (default 0.45).")
                ]
            )
        ),
        // V5.4 Orbital Aerospace & Lunar Exploration Generators (142 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_satellite",
            description: "Add a watertight 3-slot Deep-Space Telecommunications & Science Satellite with thruster base at Y = 0 (slot 0 = octagonal gold-Kapton MLI bus, parabolic high-gain dish & solar yokes; slot 1 = twin giant articulated photovoltaic solar array wings engineered for V5.4 `circuitTrace`; slot 2 = star-tracker optical lens, RF feed & telemetry beacon).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "wingSpan": MCPSchemaBuilder.number("Total tip-to-tip solar array wingspan along X in meters (2.4..24, default 7.4)."),
                    "bodyLength": MCPSchemaBuilder.number("Spacecraft bus height along Y in meters (0.8..8, default 1.9)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "foilMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (gold Kapton MLI bus & parabolic dish)."),
                    "solarMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (photovoltaic solar array wings)."),
                    "sensorMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (star-tracker lens, RF emitter & ion glow).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_lunar_rover",
            description: "Add a watertight 3-slot Apollo / Artemis Lunar Exploration Rover resting on 4 wide lunar wire-mesh wheels at Y = 0, facing +Z (slot 0 = tubular titanium chassis, twin crew seats, gold-foil battery bay, steering console & deployed umbrella high-gain dish; slot 1 = 4 wide lunar mesh wheels; slot 2 = twin LED floodlights, stereo nav-cam lenses & glowing telemetry console).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Rover chassis length along Z in meters (1.6..8, default 3.1)."),
                    "width": MCPSchemaBuilder.number("Rover track width along X in meters (1.1..5, default 2.05)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "chassisMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (titanium chassis, seats, gold foil & high-gain dish)."),
                    "wheelMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (4 wide lunar mesh wheels)."),
                    "lightMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (forward LED floodlights & telemetry lenses).")
                ]
            )
        ),
        // V5.5 Victorian Heritage & Grand Transit Generators (144 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_clock_tower",
            description: "Add a watertight 3-slot Big Ben / Gothic Grand Clock Tower resting on Y = 0 (slot 0 = buttressed masonry shaft, clock gallery, belfry & pyramidal spire engineered for `brick`/`scales`; slot 1 = 4 gilded-bronze circular clock bezels, 12 hour markers, 10:10 clock hands & spire finial; slot 2 = 4 luminous backlit opal clock dials).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Tower shaft width along X and Z in meters (1.6..16, default 4.2)."),
                    "height": MCPSchemaBuilder.number("Total tower height to spire finial in meters (6..60, default 22.0)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (stone masonry shaft & spire)."),
                    "bronzeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded clock bezels, hour markers, hands & finials)."),
                    "dialMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (luminous backlit frosted-opal clock dials).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_streetcar",
            description: "Add a watertight 3-slot 1920s Heritage Electric Streetcar / Tram resting on steel rail wheels at Y = 0, facing +Z (slot 0 = painted lower body apron, clerestory roof, cowcatcher & bogie rail wheels; slot 1 = teak window mullions, brass grab rails & trolley pantograph pole; slot 2 = warm vintage Edison cabin windows & blazing cyclops headlamps).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Tram body length along Z in meters (3.5..18, default 7.6)."),
                    "width": MCPSchemaBuilder.number("Tram width along X in meters (1.4..4.5, default 2.25)."),
                    "height": MCPSchemaBuilder.number("Clerestory roof height in meters (2.2..6, default 3.25)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (painted steel apron, roof & wheels)."),
                    "trimMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (teak mullions, brass rails & trolley pole)."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm Edison cabin windows & cyclops headlamps).")
                ]
            )
        ),
        // V5.6 Golden-Age Aviation & Art-Nouveau Atelier Generators (146 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_biplane",
            description: "Add a watertight 3-slot 1920s Barnstormer / Aerobatic Biplane resting on landing wheels at Y = 0, facing +Z (slot 0 = sculpted tapered fuselage, twin stacked wings, tail fin & stabilizer; slot 1 = brushed-aluminum radial engine cowling, 7 radial cylinders, 2-blade propeller, interplane struts & tires; slot 2 = wingtip navigation beacons & cockpit gauge glow).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "wingSpan": MCPSchemaBuilder.number("Upper wingspan along X in meters (2.5..24, default 7.8)."),
                    "length": MCPSchemaBuilder.number("Fuselage nose-to-tail length in meters (2..20, default 6.2)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (painted fuselage & twin biplane wings)."),
                    "metalMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (brushed-aluminum radial cowling, propeller, struts & wheels)."),
                    "lightMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (wingtip navigation beacons & wing landing spotlight).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_tiffany_lamp",
            description: "Add a watertight 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0 (slot 0 = cast antique bronze lily-pad base, fluted stem, top crown finial & pull chains; slot 1 = scalloped domed stained-glass shade engineered for V5.2 `stainedGlass`; slot 2 = warm glowing Edison filament bulb core).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total lamp height to crown finial in meters (0.28..4, default 0.68)."),
                    "shadeRadius": MCPSchemaBuilder.number("Stained-glass dome shade outer radius in meters (0.10..2, default 0.26)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bronzeMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (patinated bronze lily-pad base, stem & finial)."),
                    "shadeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (leaded stained-glass dome shade)."),
                    "bulbMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing Edison tungsten bulb).")
                ]
            )
        ),
        // V5.7 Grand Symphony, Celestial Observatory & Studio Director Tools (150 NATIVE MCP TOOLS MILESTONE!)
        MCPToolSchema(
            name: "object_add_concert_harp",
            description: "Add a watertight 3-slot Gilded Lyon & Healy Concert Grand Harp resting on lion-paw feet at Y = 0 (slot 0 = fluted classical pillar column, baroque scroll crown, S-curved harmonic neck arch, base pedestal & 7 pedals; slot 1 = tapered acoustic spruce soundboard body; slot 2 = 24 taut shimmering gold concert harp strings).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total harp height to crown scroll in meters (0.8..5, default 1.88)."),
                    "width": MCPSchemaBuilder.number("Harp front-to-back span along Z in meters (0.45..3, default 0.98)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "frameMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (gilded column, scroll crown, neck arch & pedestal)."),
                    "soundboardMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (tapered spruce soundboard resonator)."),
                    "stringMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (24 taut shimmering gold concert strings).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_observatory_dome",
            description: "Add a watertight 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z (slot 0 = circular neoclassical masonry drum, pilasters, cornice & portico; slot 1 = ribbed copper/bronze hemispherical observatory dome & shutter track arch ribs; slot 2 = tilted brass equatorial refracting telescope emerging through the dome slit).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Rotunda drum radius in meters (1.2..14, default 3.2)."),
                    "height": MCPSchemaBuilder.number("Total observatory height to dome apex in meters (default 6.4)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "masonryMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (neoclassical masonry drum & portico)."),
                    "domeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (ribbed copper/bronze observatory dome)."),
                    "telescopeMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (tilted brass equatorial refractor barrel).")
                ]
            )
        ),
        MCPToolSchema(
            name: "camera_create_orbit_ring",
            description: "Atomically create a bounds-calibrated 5-angle studio camera rig (OrbitFront, OrbitThreeQuarter, OrbitProfile, OrbitRear, OrbitTop) aimed precisely at the visible scene center, activating the hero three-quarter camera.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "prefix": MCPSchemaBuilder.string("Optional camera name prefix (default 'Orbit')."),
                    "distanceScale": MCPSchemaBuilder.number("Distance multiplier relative to scene diagonal (0.6..4.0, default 1.45)."),
                    "focalLengthMM": MCPSchemaBuilder.number("Cinema lens focal length in millimeters (18..135, default 35.0).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_export_showcase_bundle",
            description: "One-click client-ready showcase delivery bundle: atomically writes native .macpoly source, Apple Quick Look .usdz, Khronos .glb, Hardware Metal Path-Traced Beauty .png, and bundle-manifest.json with SHA-256 checksums into a target directory.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputDirectory": MCPSchemaBuilder.string("Destination directory path for the showcase bundle."),
                    "bundleName": MCPSchemaBuilder.string("Base filename stem (defaults to document name)."),
                    "width": MCPSchemaBuilder.integer("Beauty PNG width in pixels (160..2048, default 960)."),
                    "height": MCPSchemaBuilder.integer("Beauty PNG height in pixels (120..2048, default 600)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (4..128, default 32)."),
                    "bounces": MCPSchemaBuilder.integer("Path tracer max ray bounces (2..12, default 6).")
                ],
                required: ["outputDirectory"]
            )
        ),
        MCPToolSchema(
            name: "object_add_airship",
            description: "Add a watertight 3-slot Victorian Steampunk Dirigible Airship resting with gondola keel on Y = 0, nose facing +Z (slot 0 = fluted rigid envelope hull, 4 tail stabilizer fins & passenger gondola; slot 1 = brass nose cone, girth bands, cupola, diagonal suspension struts & twin rear engine nacelles with 4-blade brass propellers; slot 2 = glowing cabin portholes, bow searchlight & stern beacon).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Total envelope length in meters (4..32, default 10.5)."),
                    "radius": MCPSchemaBuilder.number("Maximum envelope radius in meters (0.8..8, default 2.05)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "envelopeMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (ribbed airship envelope, fins & gondola hull)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (brass nose cone, rings, struts & propellers)."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing cabin portholes & searchlight).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_galleon",
            description: "Add a watertight 3-slot 3-Masted Renaissance Treasure Galleon resting on Y = 0, bow facing +Z (slot 0 = flared timber hull, tiered stern castle, bowsprit, 3 tapered masts, crow's nests & yardarms; slot 1 = 6 billowing curved square-rigged canvas sails & spritsail; slot 2 = gilded bow figurehead, stern gallery trim, captain's lantern & masthead pennants).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Hull length in meters (5..32, default 11.0)."),
                    "width": MCPSchemaBuilder.number("Hull beam width in meters (1.6..10, default 3.2)."),
                    "height": MCPSchemaBuilder.number("Mainmast total height in meters (4.5..26, default 9.5)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "hullMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (flared timber hull, masts & yardarms)."),
                    "sailMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (billowing curved canvas sails)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (gilded bow figurehead, stern gallery & captain's lantern).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_pipe_organ",
            description: "Add a watertight 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z (slot 0 = carved Gothic oak casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench; slot 1 = 35 graduated gleaming cylindrical organ pipes with conical feet across 5 symmetrical cathedral bays; slot 2 = 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded finials & music desk).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Total organ case width in meters (2.4..16, default 5.4)."),
                    "height": MCPSchemaBuilder.number("Total organ tower height in meters (3.2..22, default 7.2)."),
                    "depth": MCPSchemaBuilder.number("Organ case depth in meters (0.9..6, default 2.0)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "caseMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved Gothic organ casework & bench)."),
                    "pipeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (35 graduated metal organ pipes)."),
                    "keysMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (3-manual keyboards, stop knobs & gilded finials).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_rose_window",
            description: "Add a watertight 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0, facing +Z (slot 0 = deep molded ashlar stone wheel frame, concentric tracery rings & 12 radiating mullions; slot 1 = gilded inner filigree collar & 12 outer rosette medallions; slot 2 = watertight solid stained-glass disc that casts colored stained-glass caustic shadows in Path Tracer 2.0 when given a transmissive stainedGlass material).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer wheel radius in meters (0.6..12, default 2.6)."),
                    "depth": MCPSchemaBuilder.number("Stone masonry frame depth in meters (0.12..2.5, default 0.42)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (molded Gothic stone tracery & spokes)."),
                    "goldTrimMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded collar & outer rosette medallions)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (stained-glass pane disc).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_auto_place_on_ground",
            description: "Atomically drop specified mesh objects (or all non-floor mesh objects if omitted) cleanly onto Y = groundY using their evaluated world bounding box min.y — eliminates floating or sunk props in one undoable command.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Object name or UUID"), description: "Optional list of object names/IDs to ground; if omitted, drops all non-plane mesh objects."),
                    "groundY": MCPSchemaBuilder.number("Target floor elevation in meters (default 0.0).")
                ]
            )
        ),
        MCPToolSchema(
            name: "render_pathtraced_contact_sheet",
            description: "Render a 2×2 Hardware Metal Path-Traced 4-angle Studio Contact Sheet (Front, Three-Quarter, Profile, Elevated) composed into one crisp PNG, with optional file save and inline base64 preview.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "width": MCPSchemaBuilder.integer("Total contact sheet width in pixels (320..2048, default 800)."),
                    "height": MCPSchemaBuilder.integer("Total contact sheet height in pixels (240..2048, default 600)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel per quadrant (4..64, default 16)."),
                    "bounces": MCPSchemaBuilder.integer("Path tracer max ray bounces (2..10, default 6)."),
                    "outputPath": MCPSchemaBuilder.string("Optional destination PNG file path."),
                    "includeBase64Image": MCPSchemaBuilder.boolean("Whether to attach inline base64 PNG image (default true).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_gazebo",
            description: "Add a watertight 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0 (slot 0 = two-tier stepped octagonal stone dais, column plinths & 6 carved parapet balustrades with open ±Z entrances; slot 1 = 8 slender pavilion columns, octagonal frieze, arched scroll ribs & spire finial; slot 2 = curved ribbed cupola dome roof).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Pavilion dais radius in meters (1.0..12, default 2.6)."),
                    "height": MCPSchemaBuilder.number("Total height to cupola spire tip in meters (2.2..18, default 4.8)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (stepped marble dais & balustrades)."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (columns, scroll arches & finial)."),
                    "roofMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (ribbed cupola dome roof).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_pagoda_bridge",
            description: "Add a watertight 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X (slot 0 = curved planked wooden arch deck, underside stringers & bank abutments; slot 1 = sweeping lacquered curved handrails & 14 carved balustrade posts; slot 2 = 14 gilded bronze Giboshi onion finials & center crest medallions).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "span": MCPSchemaBuilder.number("Total horizontal bridge span in meters (2.5..24, default 6.8)."),
                    "width": MCPSchemaBuilder.number("Bridge deck width in meters (0.9..8, default 2.0)."),
                    "archHeight": MCPSchemaBuilder.number("Moon-arch rise height in meters (0.35..8, default 1.45)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (arched timber deck & abutments)."),
                    "lacquerMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (curved lacquered handrails & posts)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (gilded Giboshi onion finials & crest).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_studio_backdrop",
            description: "Atomically generate a seamless curved L-cove photography cyclorama studio backdrop resting on Y = 0 (sized automatically to existing scene bounds or explicit dimensions) with a clean studio material.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name (default 'StudioCyclorama')."),
                    "width": MCPSchemaBuilder.number("Optional backdrop width in meters (auto-sized from scene bounds if omitted)."),
                    "depth": MCPSchemaBuilder.number("Optional backdrop floor depth in meters (auto-sized if omitted)."),
                    "height": MCPSchemaBuilder.number("Optional backdrop wall height in meters (auto-sized if omitted)."),
                    "color": MCPSchemaBuilder.vec3("Linear RGB studio cyclorama color (default soft charcoal [0.10, 0.11, 0.13])."),
                    "roughness": MCPSchemaBuilder.number("Backdrop surface roughness (0.05..0.98, default 0.72).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_audit_materials",
            description: "Intelligent Material & PBR Quality Audit: inspects every material in the document, reporting PBR parameters, procedural shader counts, transmissive/SSS/emissive counts, unused materials, and actionable studio warnings.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "object_add_mayan_pyramid",
            description: "Add a watertight 3-slot Chichen Itza El Castillo Mesoamerican Stepped Temple Pyramid resting on Y = 0 (slot 0 = tapered limestone pyramid terraces, 4 cardinal monumental staircases & upper sanctuary temple walls; slot 1 = carved balustrade ramp parapets, 8 feathered-serpent Kukulkan head pedestals & stepped temple roof comb; slot 2 = blazing ceremonial fire inside the upper temple doorway & 4 corner terrace braziers).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "baseWidth": MCPSchemaBuilder.number("Base footprint width in meters (4..40, default 11.0)."),
                    "height": MCPSchemaBuilder.number("Total height to temple roof comb in meters (2.8..28, default 7.4)."),
                    "tiers": MCPSchemaBuilder.integer("Number of stepped pyramid terraces (4..10, default 7)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stoneMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (stepped limestone tiers, stairs & temple walls)."),
                    "carvingMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (carved balustrade ramps, serpent heads & roof comb)."),
                    "fireMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (blazing temple fire altar & corner braziers).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_gramophone",
            description: "Add a watertight 3-slot 1910s Victor Talking Machine Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z (slot 0 = molded stepped mahogany plinth cabinet & pilasters; slot 1 = sweeping 12-petal fluted morning-glory double-walled curved brass acoustic horn, goose-neck tone arm, soundbox & winding crank; slot 2 = 78-RPM dark shellac vinyl record platter).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "scale": MCPSchemaBuilder.number("Uniform scale multiplier (0.3..8.0, default 1.0)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved mahogany plinth box)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (fluted morning-glory brass horn & crank)."),
                    "vinylMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (78-RPM shellac record platter).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_jukebox",
            description: "Add a watertight 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z (slot 0 = walnut/mahogany cabinet & curved dome housing; slot 1 = Art-Deco chrome speaker grille ribs, waist trim & selector strip; slot 2 = glowing cathedral-arch neon bubbler pilasters & illuminated turntable showcase window).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Total jukebox height in meters (0.8..4.0, default 1.56)."),
                    "width": MCPSchemaBuilder.number("Cabinet width in meters (0.42..2.2, default 0.84)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (mahogany/walnut cabinet)."),
                    "chromeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (chrome speaker grille & pilasters)."),
                    "neonMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing cathedral-arch neon tubes & display).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_espresso_machine",
            description: "Add a watertight 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z (slot 0 = stainless drip tray, mirror-chrome boiler dome, twin E61 brew groups, portafilter baskets & steam wand; slot 1 = polished brass dome finial crown, twin spring levers, gauge bezel & cup-warmer rail; slot 2 = turned bakelite/walnut lever grips, portafilter handles & ivory pressure dial).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Machine width in meters (0.32..2.0, default 0.64)."),
                    "height": MCPSchemaBuilder.number("Machine height in meters (0.28..1.8, default 0.56)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "chromeMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (mirror-chrome boiler & brew groups)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (brass levers, cup rail & crown finial)."),
                    "accentMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (bakelite handles & gauge dial).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_hover_bike",
            description: "Add a watertight 3-slot Akira / Blade-Runner Cyberpunk Anti-Gravity Hover-Bike resting with repulsor housings at Y = 0, nose facing +Z (slot 0 = swept twin-prong nose cowling, side intake pods & tail fairing; slot 1 = titanium chassis spine, saddle, handlebars & rear thruster nozzles; slot 2 = underside anti-grav repulsor rings, LED headlight blade, side light strips & plasma exhaust cores).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Total bike length in meters (1.2..8.0, default 2.65)."),
                    "width": MCPSchemaBuilder.number("Cowling width in meters (0.42..3.0, default 0.86)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (aerodynamic cowling & fairing)."),
                    "frameMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (chassis spine, saddle & thrusters)."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (repulsor rings, headlight & plasma exhaust).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_cyber_kiosk",
            description: "Add a watertight 3-slot Neo-Tokyo Cyberpunk Street Ramen & Neon Kiosk Stall resting on Y = 0, facing +Z (slot 0 = composite stall enclosure & serving counter; slot 1 = cantilevered corrugated metal rain awning, exhaust chimney & 3 chrome bar stools; slot 2 = glowing overhead neon street signs, counter LED lip & 4 hanging street lanterns).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Kiosk width in meters (2.0..10.0, default 3.8)."),
                    "height": MCPSchemaBuilder.number("Awning height in meters (2.2..8.0, default 3.2)."),
                    "depth": MCPSchemaBuilder.number("Stall depth in meters (1.2..5.0, default 2.0)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "structureMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (composite stall body & counter)."),
                    "metalMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (corrugated awning, vent & bar stools)."),
                    "neonMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing neon signage & hanging lanterns).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_duplicate_radial",
            description: "Atomically create an N-instance circular radial array of an existing object around a world pivot (sharing mesh data for zero memory bloat), ideal for colonnade rings, stone circles, pylons & ornamental crowns.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "count": MCPSchemaBuilder.integer("Number of copies around the full 360° circle (2..64, default 8)."),
                    "radius": MCPSchemaBuilder.number("Orbit circle radius in meters (0.1..100, default 4.0)."),
                    "center": MCPSchemaBuilder.vec3("World circle center [x, y, z] (default [0, 0, 0])."),
                    "faceCenter": MCPSchemaBuilder.boolean("Rotate each copy around Y to face the center (default true)."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix for generated copies.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "scene_mirror_object",
            description: "Atomically duplicate an existing object mirrored symmetrically across the X, Y, or Z plane about an optional world pivot coordinate.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "axis": MCPSchemaBuilder.string("Mirror plane axis: 'x', 'y', or 'z' (default 'x').", enumValues: ["x", "y", "z"]),
                    "pivot": MCPSchemaBuilder.number("World coordinate of the mirror plane along the chosen axis (default 0.0)."),
                    "name": MCPSchemaBuilder.string("Optional name for the mirrored copy.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "object_add_mars_habitat",
            description: "Add a watertight 3-slot Pressurized Martian Colony Geodesic Habitat Base resting on Y = 0 (slot 0 = ceramic thermal pressure dome & airlock; slot 1 = titanium foundation plinth, meridian ribs, hatch & roof telemetry comms dish; slot 2 = glowing panoramic observation bay windows & strobe beacons).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Dome base radius in meters (1.2..12.0, default 3.2)."),
                    "height": MCPSchemaBuilder.number("Total dome height in meters (1.4..12.0, default 3.6)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "hullMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (thermal composite dome & airlock shell)."),
                    "frameMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (titanium plinth, ribs, hatch & comms dish)."),
                    "glassMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing panoramic observation windows & beacons).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_mech_walker",
            description: "Add a watertight 3-slot Articulated Sci-Fi Heavy Bipedal Exo-Mech Walker planted on Y = 0, facing +Z (slot 0 = sloped armored command torso, shoulder weapon pods & leg armor plating; slot 1 = gunmetal titanium reverse-joint hydraulics, waist turret & twin barrels; slot 2 = glowing panoramic optic visor & rear thruster vents).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Walker height in meters (1.6..12.0, default 3.8)."),
                    "width": MCPSchemaBuilder.number("Shoulder span width in meters (1.0..8.0, default 2.4)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "armorMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (armored command cockpit & limb plating)."),
                    "frameMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (titanium hydraulics, joints & autocannon barrels)."),
                    "visorMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing panoramic optic visor & thruster vents).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_align_to_grid",
            description: "Atomically snap one or multiple objects' world translations onto a clean modular architectural grid spacing (e.g. 0.5m, 1.0m, 2.0m).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Object name or UUID"), description: "Objects to snap (defaults to all visible mesh objects)."),
                    "gridSize": MCPSchemaBuilder.number("Grid step increment in meters (0.05..50.0, default 1.0)."),
                    "snapY": MCPSchemaBuilder.boolean("Whether to also snap vertical Y coordinate (default false, preserving ground contact).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_rim_backdrop_lights",
            description: "Atomically add a bounds-calibrated 3-point cinema Key + Rim + Fill area-light rig targeted precisely around a named hero object (or whole scene) with style presets ('sciFi', 'warmHero', 'noir', 'martian').",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "targetObject": MCPSchemaBuilder.string("Optional hero object name or UUID to frame (defaults to all visible meshes)."),
                    "style": MCPSchemaBuilder.string("Lighting palette preset (default 'warmHero').", enumValues: ["sciFi", "warmHero", "noir", "martian"]),
                    "intensityScale": MCPSchemaBuilder.number("Overall intensity multiplier (0.1..10.0, default 1.0).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_viking_longship",
            description: "Add a watertight 3-slot Norse Clinker-Built Dragon-Prow Viking Longship (Drakkar) resting at waterline Y = 0, facing +Z (slot 0 = tarred oak clinker hull, oars & mast; slot 1 = gilded bronze dragon crest, shield bosses & sail accent stripes; slot 2 = billowing striped square Viking sail & painted round shields).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Hull length in meters (3.5..20.0, default 7.8)."),
                    "beam": MCPSchemaBuilder.number("Midship beam width in meters (0.9..6.0, default 1.85)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "timberMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (oak clinker hull, deck, oars & mast)."),
                    "bronzeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded dragon head, gunwale trim, shield bosses & stripe)."),
                    "sailMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (billowing square sail & round shields).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_nordic_hall",
            description: "Add a watertight 3-slot multi-tiered Norse Stave-Church / Viking Great Mead Hall resting on Y = 0, facing +Z (slot 0 = carved timber walls, stave columns & crossed dragon ridge finials; slot 1 = steep scalloped shingled roofs & stone foundation plinth; slot 2 = warm glowing hearth windows & portal doorway).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Hall width in meters (3.2..16.0, default 6.2)."),
                    "depth": MCPSchemaBuilder.number("Hall depth in meters (4.5..24.0, default 9.2)."),
                    "height": MCPSchemaBuilder.number("Roof ridge height in meters (4.0..18.0, default 7.4)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "woodMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved Norse timber & dragon finials)."),
                    "roofMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (steep shingled roofs & plinth)."),
                    "windowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing hearth windows).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_scatter_circle",
            description: "Atomically scatter N deterministic mesh-sharing instances of an existing object organically within an annular ring [innerRadius..outerRadius] around a world center with random yaw & scale variation.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "count": MCPSchemaBuilder.integer("Number of scattered instances (1..128, default 12)."),
                    "center": MCPSchemaBuilder.vec3("Ring center [x, y, z] (default [0, 0, 0])."),
                    "innerRadius": MCPSchemaBuilder.number("Inner exclusion radius in meters (default 3.0)."),
                    "outerRadius": MCPSchemaBuilder.number("Outer scatter radius in meters (default 10.0)."),
                    "minScale": MCPSchemaBuilder.number("Minimum uniform scale multiplier (default 0.75)."),
                    "maxScale": MCPSchemaBuilder.number("Maximum uniform scale multiplier (default 1.35)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic RNG seed (default 650).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "camera_create_dolly_zoom_clip",
            description: "Atomically create a smooth cinematic Cinema Push-In / Crane-In animation clip targeting a named hero object (or scene bounds) with cubic Hermite motion easing.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "targetObject": MCPSchemaBuilder.string("Optional hero object name or UUID (defaults to visible scene bounds)."),
                    "clipName": MCPSchemaBuilder.string("Animation clip name (default 'CinemaPushIn')."),
                    "frameCount": MCPSchemaBuilder.integer("Total clip frames (12..480, default 72)."),
                    "fps": MCPSchemaBuilder.integer("Frame rate (24/30/60, default 24)."),
                    "startDistanceScale": MCPSchemaBuilder.number("Starting distance multiplier (default 3.6)."),
                    "endDistanceScale": MCPSchemaBuilder.number("Ending distance multiplier (default 1.9).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_celestial_astrolabe",
            description: "Add a watertight 3-slot Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery resting on Y = 0 (slot 0 = stepped marble/Kintsugi pedestal plinth & ringed planet; slot 1 = 4 nested graduated brass ecliptic/meridian armillary rings, orbital arms & apex finial; slot 2 = radiant glowing solar core & luminous planetary orbs).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Outer meridian ring radius in meters (0.5..5.0, default 1.35)."),
                    "height": MCPSchemaBuilder.number("Total monument height in meters (1.4..10.0, default 3.4)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "pedestalMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (stepped pedestal base & ringed planet)."),
                    "brassMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (graduated brass armillary rings & spire)."),
                    "coreMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (radiant solar core & planetary orbs).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_victorian_carousel",
            description: "Add a watertight 3-slot Ornate Belle-Époque / Parisian Grand Carousel Pavilion resting on Y = 0 (slot 0 = conical tent canopy, turntable deck & 8 prancing carousel steeds; slot 1 = gilded brass poles, cornice crown, central organ column & roof spire; slot 2 = 24 glowing carnival marquee bulbs & illuminated organ mirrors).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Pavilion radius in meters (1.5..9.0, default 3.2)."),
                    "height": MCPSchemaBuilder.number("Pavilion height in meters (2.4..12.0, default 4.8)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "canopyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (canopy roof, deck & carousel horses)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded brass poles, cornice & spire)."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (24 carnival marquee bulbs & organ mirrors).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_replace_object_materials",
            description: "Atomically update one or more material slots on an existing mesh object without rebuilding geometry.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "slots": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Material name or UUID"), description: "Ordered list of materials to assign to slots 0..N-1.")
                ],
                required: ["object", "slots"]
            )
        ),
        MCPToolSchema(
            name: "scene_create_showcase_pedestal",
            description: "Atomically generate a bounds-calibrated tiered museum exhibition pedestal directly beneath a named hero object and lift the hero object cleanly onto the top of the pedestal.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "targetObject": MCPSchemaBuilder.string("Hero object name or UUID to elevate onto the pedestal."),
                    "height": MCPSchemaBuilder.number("Pedestal height in meters (0.2..3.0, default 0.72)."),
                    "marginScale": MCPSchemaBuilder.number("Radial margin multiplier around hero footprint (1.1..3.0, default 1.35)."),
                    "material": MCPSchemaBuilder.string("Optional pedestal material name or UUID."),
                    "name": MCPSchemaBuilder.string("Optional pedestal object name.")
                ],
                required: ["targetObject"]
            )
        ),
        MCPToolSchema(
            name: "object_add_mediterranean_villa",
            description: "Add a watertight 3-slot Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa resting on Y = 0, facing +Z (slot 0 = whitewashed Cycladic stucco walls, arches, colonnade & bell-gable; slot 1 = Aegean cobalt dome, sloped terracotta barrel-tile roof & shutters; slot 2 = warm glowing evening interior windows & doorway).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Villa width in meters (4.0..20.0, default 8.4)."),
                    "depth": MCPSchemaBuilder.number("Villa depth in meters (3.5..16.0, default 6.2)."),
                    "height": MCPSchemaBuilder.number("Total dome height in meters (3.6..16.0, default 6.8)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "stuccoMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (whitewashed Cycladic plaster & arches)."),
                    "domeRoofMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (Aegean dome, barrel-tile roof & shutters)."),
                    "windowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing evening interior windows).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_baroque_carriage",
            description: "Add a watertight 3-slot Royal Gilded Baroque / Versailles Horse-Drawn State Coach resting on Y = 0, facing +Z (slot 0 = royal crimson/navy lacquered coach cabin & roof; slot 1 = 24k gilded spoked wheels, C-springs, axles, hitch shafts & roof crown; slot 2 = glowing arched cabin windows & twin brass side coach lanterns).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Coach chassis length in meters (2.4..10.0, default 4.4)."),
                    "height": MCPSchemaBuilder.number("Total crown height in meters (1.6..6.0, default 2.65)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "cabinMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (lacquered royal coach cabin & roof)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (24k gilded wheels, C-springs & roof crown)."),
                    "lanternMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing cabin windows & twin coach lanterns).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_clone_object_grid",
            description: "Atomically generate a rows × columns architectural grid of mesh-sharing instances of an existing object (zero mesh memory duplication), ideal for colonnades, amphitheaters, lamp avenues & tiled facades.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "rows": MCPSchemaBuilder.integer("Number of rows along Z (1..16, default 3)."),
                    "columns": MCPSchemaBuilder.integer("Number of columns along X (1..16, default 3)."),
                    "spacingX": MCPSchemaBuilder.number("Column spacing along X in meters (default 3.0)."),
                    "spacingZ": MCPSchemaBuilder.number("Row spacing along Z in meters (default 3.0)."),
                    "centered": MCPSchemaBuilder.boolean("Center the grid around the source object's position (default true).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "scene_apply_studio_look",
            description: "1-Click Cinema Look Director: atomically configure HDRI sky dome, AgX/ACES tone mapper, cinema film look LUT, optical glare/grain, and matching exponential atmospheric haze from a single curated mood preset ('mediterraneanSunset', 'cyberNoir', 'nordicForest', 'marsFrontier', 'palaceCandlelight', 'studioClean').",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "look": MCPSchemaBuilder.string("Curated studio mood preset.", enumValues: ["mediterraneanSunset", "cyberNoir", "nordicForest", "marsFrontier", "palaceCandlelight", "studioClean"])
                ],
                required: ["look"]
            )
        ),
        MCPToolSchema(
            name: "object_add_atlantis_temple",
            description: "Add a watertight 3-slot Monumental Sunken Greco-Atlantean Classical Tholos Temple & Glowing Crystal Trident Altar resting on Y = 0 (slot 0 = stepped marble stylobate, 10 perimeter columns & circular entablature; slot 1 = gilded bronze dome ribs, Doric capitals & towering trident; slot 2 = radiant glowing crystal relic & dome oculus).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Tholos stylobate radius in meters (2.0..12.0, default 4.2)."),
                    "height": MCPSchemaBuilder.number("Dome crown height in meters (3.6..18.0, default 7.2)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "marbleMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (marble stylobate, columns & entablature)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded bronze dome ribs, capitals & trident)."),
                    "crystalMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing power crystal & dome oculus).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_guardian_dragon",
            description: "Add a watertight 3-slot Majestic Winged Sculpted Guardian Dragon Monument perched on a stepped octagonal plinth resting on Y = 0, facing +Z (slot 0 = fire-opal/jade/bronze sculpted dragon body, serpentine tail & outstretched spread wings; slot 1 = gilded horns, wing spars, dorsal spines & plinth trim; slot 2 = glowing dragon eyes & chest heart crystal).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "height": MCPSchemaBuilder.number("Monument height in meters (1.8..12.0, default 3.8)."),
                    "wingspan": MCPSchemaBuilder.number("Outstretched wingspan in meters (2.0..14.0, default 4.6)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (sculpted dragon body & wings)."),
                    "accentMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded horns, wing bones & plinth trim)."),
                    "eyeMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing dragon eyes & heart crystal).")
                ]
            )
        ),
        MCPToolSchema(
            name: "material_list_patterns",
            description: "Return the complete catalog of MacPoly's built-in zero-texture infinite-resolution 3D procedural Metal PBR surface shaders (code, rawName, displayName, and whether self-illuminated).",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_export_glb_and_usdz",
            description: "Atomically export the active scene simultaneously to BOTH Khronos glTF 2.0 (.glb) and Apple Quick Look / RealityKit (.usdz) inside a target directory with SHA-256 digests.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputDirectory": MCPSchemaBuilder.string("Destination folder path."),
                    "baseName": MCPSchemaBuilder.string("Optional output filename stem (defaults to scene name).")
                ],
                required: ["outputDirectory"]
            )
        ),
        MCPToolSchema(
            name: "object_add_vintage_motorcycle",
            description: "Add a watertight 3-slot 1950s Classic Café Racer Chrome Motorcycle resting on Y = 0, facing +Z (slot 0 = sculpted teardrop fuel tank, mudguard & quilted café saddle; slot 1 = mirror-chrome telescopic forks, finned V-twin engine, twin megaphone exhausts, handlebars & spoked wheels; slot 2 = glowing vintage round headlamp & tail lamp).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "length": MCPSchemaBuilder.number("Motorcycle wheelbase length in meters (1.4..5.0, default 2.25)."),
                    "height": MCPSchemaBuilder.number("Handlebar height in meters (0.75..3.0, default 1.15)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "bodyMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (teardrop tank, mudguard & quilted saddle)."),
                    "chromeMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (chrome forks, engine, twin exhausts & spoked wheels)."),
                    "lampMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing vintage headlamp & tail lamp).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_swiss_chalet",
            description: "Add a watertight 3-slot Cozy Carved-Timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z (slot 0 = carved wide-plank timber upper story, wraparound balcony & ridge purlins; slot 1 = alpine stone masonry base, chimney & overhanging snow-mantled gable roof; slot 2 = warm glowing hearth mullioned windows).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Chalet width in meters (4.2..20.0, default 8.4)."),
                    "depth": MCPSchemaBuilder.number("Chalet depth in meters (4.0..18.0, default 7.4)."),
                    "height": MCPSchemaBuilder.number("Roof ridge height in meters (4.0..16.0, default 6.8)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "timberMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (carved timber walls, balcony & rafters)."),
                    "roofStoneMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (alpine stone base, chimney & snow-capped roof)."),
                    "windowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing hearth windows).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_normalize_scale",
            description: "Atomically rescale an existing object uniformly so its world-space height (Y extent) matches an exact real-world target height in meters while keeping its base grounded cleanly.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target object name or UUID."),
                    "targetHeightMeters": MCPSchemaBuilder.number("Desired world-space vertical height in meters (0.01..500.0)."),
                    "keepGrounded": MCPSchemaBuilder.boolean("Snap object base back to its original Y minimum after scaling (default true).")
                ],
                required: ["object", "targetHeightMeters"]
            )
        ),
        MCPToolSchema(
            name: "scene_rename_objects_batch",
            description: "Atomically rename multiple objects in a single undoable transaction (great for organizing large procedural scenes and kitbashes).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "renames": MCPSchemaBuilder.array(items: MCPSchemaBuilder.object(properties: [
                        "object": MCPSchemaBuilder.string("Current object name or UUID."),
                        "newName": MCPSchemaBuilder.string("New name to assign.")
                    ], required: ["object", "newName"]), description: "List of {object, newName} rename pairs.")
                ],
                required: ["renames"]
            )
        ),
        MCPToolSchema(
            name: "object_add_taj_mahal",
            description: "Add a watertight 3-slot Monumental Mughal White-Marble Taj Mahal Mausoleum Pavilion resting on Y = 0 (slot 0 = elevated marble terrace, 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome; slot 1 = 24k gilded lotus finials & inlaid frieze trims; slot 2 = warm glowing recessed iwan archways).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Terrace width in meters (6.0..32.0, default 14.0)."),
                    "height": MCPSchemaBuilder.number("Central onion dome apex height in meters (5.5..26.0, default 11.5)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "marbleMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (marble mausoleum, onion dome & minarets)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (gilded lotus finials & inlaid frieze trims)."),
                    "windowMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (warm glowing recessed iwan archways).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_suspension_bridge",
            description: "Add a watertight 3-slot Iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0 (slot 0 = stepped Art-Deco steel portal towers, cross-braces & catenary main cables; slot 1 = piers, roadway deck & vertical suspender rods; slot 2 = glowing roadway deck beacons & tower aviation strobes).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "span": MCPSchemaBuilder.number("Total bridge span length along X in meters (10.0..60.0, default 24.0)."),
                    "towerHeight": MCPSchemaBuilder.number("Stepped portal tower height in meters (4.5..24.0, default 9.5)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "steelMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (Art-Deco steel towers & catenary main cables)."),
                    "deckMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (piers, roadway deck & suspenders)."),
                    "lampMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (glowing roadway beacons & tower strobes).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_imperial_gate",
            description: "Add a watertight 3-slot Ornate Imperial Ceremonial Archway Gate (Paifang) resting on Y = 0, facing +Z (slot 0 = vermilion columns, carved drum plinths & beams; slot 1 = triple upturned glazed-tile curved roofs & gilded brackets; slot 2 = 3 suspended glowing silk palace lanterns).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "width": MCPSchemaBuilder.number("Gate span width in meters (3.6..16.0, default 7.4)."),
                    "height": MCPSchemaBuilder.number("Central roof peak height in meters (2.8..12.0, default 5.6)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "pillarMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (vermilion columns & carved plinths)."),
                    "roofMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (glazed upturned roofs & gilded brackets)."),
                    "lanternMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (suspended glowing silk lanterns).")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_royal_crown",
            description: "Add a watertight 3-slot Museum-Grade Imperial Coronation Crown resting on a tufted royal velvet cushion (Y = 0) (slot 0 = royal velvet cushion & inner cap; slot 1 = 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & imperial cross; slot 2 = precious mounted jewels & crowning diamond orb).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Optional object name."),
                    "radius": MCPSchemaBuilder.number("Circlet radius in meters (0.20..3.0, default 0.55)."),
                    "height": MCPSchemaBuilder.number("Total cushion-to-cross height in meters (0.28..4.0, default 0.78)."),
                    "translation": MCPSchemaBuilder.vec3("World translation [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "velvetMaterial": MCPSchemaBuilder.string("Optional material for slot 0 (tufted velvet cushion & cap)."),
                    "goldMaterial": MCPSchemaBuilder.string("Optional material for slot 1 (24k sovereign gold circlet, arches & cross)."),
                    "jewelMaterial": MCPSchemaBuilder.string("Optional material for slot 2 (crown jewels & crowning orb).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_summary_stats",
            description: "Return rich structured analytics for the active scene: object/mesh/material/light/camera/clip counts, total vertices, faces, estimated triangles, world bounding box, and procedural shader breakdown.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_focus_camera_on_object",
            description: "Atomically position & activate a cinema camera framed cleanly onto a single named hero object with computed shallow-DoF focusDistance.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Hero object name or UUID."),
                    "azimuthDegrees": MCPSchemaBuilder.number("Horizontal orbit angle in degrees (default 28)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Vertical elevation angle in degrees (default 18)."),
                    "focalLengthMM": MCPSchemaBuilder.number("Lens focal length in mm (18..200, default 50)."),
                    "distanceScale": MCPSchemaBuilder.number("Distance multiplier relative to hero radius (default 3.0)."),
                    "cameraName": MCPSchemaBuilder.string("Optional camera name.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "scene_create_reflection_pool",
            description: "Atomically generate a marble-rimmed rippled architectural reflecting pool (`waterRipples`) positioned cleanly in front of a named monument or at a given world center.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "targetObject": MCPSchemaBuilder.string("Optional monument object name or UUID to place the reflecting pool in front of (+Z)."),
                    "width": MCPSchemaBuilder.number("Pool width in meters (default 5.5)."),
                    "length": MCPSchemaBuilder.number("Pool length along Z in meters (default 10.0)."),
                    "waterMaterial": MCPSchemaBuilder.string("Optional custom water material."),
                    "rimMaterial": MCPSchemaBuilder.string("Optional custom marble rim material.")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_v7_grand_showcase_audit",
            description: "MacPoly V7.0+ Grand Milestone Capability & Showcase Readiness Certificate: reports exact installed native MCP tool count, built-in 3D Metal shader count, procedural HDRI dome count, cinema LUT count, and active scene readiness diagnostics.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        // V7.1 Monumental Engineering, Linear Duplication, Batch Visibility & 42-Shader Suite (204 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_dutch_windmill",
            description: "Create a tapered octagonal Dutch smock windmill with stone plinth, timber gallery stage, thatched cap, tailpole & 4 sweeping lattice wind-sails (3 material slots: 0=tower/thatch, 1=timber/sails, 2=canvas/stone trim).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default DutchWindmill)."),
                    "height": MCPSchemaBuilder.number("Total tower height in meters (default 6.4)."),
                    "sailSpan": MCPSchemaBuilder.number("Tip-to-tip wind-sail span in meters (default 4.6)."),
                    "towerMaterial": MCPSchemaBuilder.string("Material for slot 0 (tower & thatched cap)."),
                    "timberMaterial": MCPSchemaBuilder.string("Material for slot 1 (gallery, beams & sail spars)."),
                    "canvasMaterial": MCPSchemaBuilder.string("Material for slot 2 (sail cloth & stone plinth)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_crystal_fountain",
            description: "Create a tiered Art-Deco/fantasy illuminated cascading crystal fountain with octagonal stone basin, brass rims, 2 fluted bowls, water plume & 24 parabolic water arcs (3 material slots: 0=stone, 1=brass trim, 2=crystal water/glow).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default CrystalFountain)."),
                    "radius": MCPSchemaBuilder.number("Basin radius in meters (default 2.6)."),
                    "height": MCPSchemaBuilder.number("Total height in meters (default 3.6)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (stone basin & bowls)."),
                    "brassMaterial": MCPSchemaBuilder.string("Material for slot 1 (brass coping & spire)."),
                    "waterMaterial": MCPSchemaBuilder.string("Material for slot 2 (crystal water & glowing arcs)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_duplicate_along_line",
            description: "Duplicate a source scene object `count` times evenly spaced along a 3D line from `start` to `end` (or offset by `step` vector) with optional incremental Y yaw & scale — ideal for bridge lampposts, promenade lanterns, colonnades, or avenue trees.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "count": MCPSchemaBuilder.integer("Number of duplicates to create (1..64, default 5)."),
                    "start": MCPSchemaBuilder.vec3("Optional start position [x, y, z] (defaults to source object's translation)."),
                    "end": MCPSchemaBuilder.vec3("Optional end position [x, y, z]. If omitted, uses `step` offset per copy."),
                    "step": MCPSchemaBuilder.vec3("Per-copy offset [dx, dy, dz] when `end` is not provided (default [2.0, 0, 0])."),
                    "yawStepDegrees": MCPSchemaBuilder.number("Optional incremental Y rotation in degrees per duplicate (default 0)."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix for duplicates.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "scene_batch_set_visibility",
            description: "Show or hide multiple objects at once by explicit names list or name prefix match in a single undoable transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Object name or UUID."), description: "Optional explicit list of object names or UUIDs."),
                    "prefix": MCPSchemaBuilder.string("Optional case-insensitive name prefix to match objects (e.g. 'Lamp_')."),
                    "visible": MCPSchemaBuilder.boolean("Target visibility state (true = show, false = hide).")
                ],
                required: ["visible"]
            )
        ),
        // V7.2 Pastoral & Roman Wonders, Symmetric Boulevard Builder, Render Mode Comparator & 44-Shader / 14-HDRI Suite (208 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_tulip_bed",
            description: "Create a raised multi-row Dutch tulip flower bed with loamy garden soil border, arching emerald leaves, slender stems & cup-shaped tulip blooms (3 material slots: 0=soil/border, 1=stems/leaves, 2=tulip petals).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default TulipFlowerBed)."),
                    "width": MCPSchemaBuilder.number("Bed width in meters (default 3.2)."),
                    "depth": MCPSchemaBuilder.number("Bed depth in meters (default 1.6)."),
                    "rows": MCPSchemaBuilder.integer("Number of flower rows (2..6, default 3)."),
                    "soilMaterial": MCPSchemaBuilder.string("Material for slot 0 (garden soil & edging)."),
                    "stemMaterial": MCPSchemaBuilder.string("Material for slot 1 (emerald stems & leaves)."),
                    "petalMaterial": MCPSchemaBuilder.string("Material for slot 2 (tulip petals)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_roman_aqueduct",
            description: "Create a monumental two-tier Roman Pont-du-Gard arched stone aqueduct with piers, voussoir arch rings, mid-cornice walkway & upper specus water channel (3 material slots: 0=carved sandstone, 1=keystones/cornice, 2=flowing water).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default RomanAqueduct)."),
                    "length": MCPSchemaBuilder.number("Total span length in meters (default 16.0)."),
                    "height": MCPSchemaBuilder.number("Total height in meters (default 6.2)."),
                    "arches": MCPSchemaBuilder.integer("Number of lower-tier grand arches (2..10, default 4)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (carved stone piers & spandrels)."),
                    "trimMaterial": MCPSchemaBuilder.string("Material for slot 1 (keystones & cornice ledges)."),
                    "waterMaterial": MCPSchemaBuilder.string("Material for slot 2 (top water channel)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_boulevard",
            description: "Duplicate a source object symmetrically along BOTH sides of a central Z-axis promenade/boulevard (creating `pairs` left + right pairs with customizable spacing & mirror yaw) in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Source object name or UUID."),
                    "pairs": MCPSchemaBuilder.integer("Number of left/right pairs to generate (1..24, default 4)."),
                    "halfWidth": MCPSchemaBuilder.number("Lateral X offset from center axis in meters (default 4.5)."),
                    "startZ": MCPSchemaBuilder.number("Starting Z coordinate (default 2.0)."),
                    "stepZ": MCPSchemaBuilder.number("Z spacing step between pairs (default -3.2)."),
                    "centerX": MCPSchemaBuilder.number("Optional center axis X coordinate (default 0.0)."),
                    "y": MCPSchemaBuilder.number("Optional Y elevation override."),
                    "faceInward": MCPSchemaBuilder.boolean("Rotate left/right copies by +/-90 deg to face the boulevard axis (default false)."),
                    "namePrefix": MCPSchemaBuilder.string("Optional prefix for created boulevard instances.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "scene_compare_render_modes",
            description: "Render the active camera in both Real-Time Metal Raster AND Hardware Ray-Traced Path Tracer 2.0 to an output directory, returning side-by-side PNG paths and wall-clock millisecond timings.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputDirectory": MCPSchemaBuilder.string("Directory path where raster.png and pathtracer.png will be saved."),
                    "camera": MCPSchemaBuilder.string("Optional camera name or UUID."),
                    "width": MCPSchemaBuilder.integer("Image width in pixels (default 480)."),
                    "height": MCPSchemaBuilder.integer("Image height in pixels (default 300)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (default 16).")
                ],
                required: ["outputDirectory"]
            )
        ),
        // V7.3 Cyber Metropolis Transit, Holo Billboard Tower, Transform Randomizer, Procedural Neon Skyline & 46-Shader Suite (212 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_cyber_monorail",
            description: "Create an aerodynamic elevated maglev cyber monorail bullet train hovering above its twin-neon guideway track & support pylons (3 material slots: 0=aerospace hull/track, 1=panoramic glass, 2=neon maglev strips).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default CyberMonorail)."),
                    "length": MCPSchemaBuilder.number("Train length in meters (default 16.0)."),
                    "hullMaterial": MCPSchemaBuilder.string("Material for slot 0 (aerospace titanium hull & guideway)."),
                    "glassMaterial": MCPSchemaBuilder.string("Material for slot 1 (tinted panoramic windows & nose glass)."),
                    "neonMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing maglev rail & headlight strips)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_holo_billboard_tower",
            description: "Create a towering cyberpunk steel-truss communications pylon with cantilevered neon holographic billboard displays, vertical signage fins & summit aviation beacon (3 material slots: 0=dark truss steel, 1=holographic billboard screen, 2=neon trim/beacon).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default HoloBillboardTower)."),
                    "height": MCPSchemaBuilder.number("Total tower height in meters (default 12.0)."),
                    "steelMaterial": MCPSchemaBuilder.string("Material for slot 0 (dark steel truss frame)."),
                    "screenMaterial": MCPSchemaBuilder.string("Material for slot 1 (holographic display screens)."),
                    "neonMaterial": MCPSchemaBuilder.string("Material for slot 2 (neon bezel & summit beacon)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_randomize_transforms",
            description: "Apply deterministic seeded organic micro-variation (position jitter, Y-axis yaw jitter, and uniform scale variation) to a list or name-prefix of objects in a single undoable batch.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Object name or UUID."), description: "Optional explicit list of object names or UUIDs."),
                    "prefix": MCPSchemaBuilder.string("Optional case-insensitive name prefix to match objects."),
                    "positionJitter": MCPSchemaBuilder.vec3("Max +/- [dx, dy, dz] meters jitter (default [0.25, 0.0, 0.25])."),
                    "yawJitterDegrees": MCPSchemaBuilder.number("Max +/- yaw rotation jitter in degrees (default 15.0)."),
                    "scaleJitter": MCPSchemaBuilder.number("Max +/- proportional uniform scale factor (default 0.12)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic RNG seed (default 42).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_neon_skyline",
            description: "One-click procedural cyberpunk/metropolis city skyline generator: spawns `count` varied stepped megatowers with illuminated `neonRainStreaks` glass curtain facades & rooftop aviation beacons in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "count": MCPSchemaBuilder.integer("Number of skyline towers (3..24, default 9)."),
                    "spanWidth": MCPSchemaBuilder.number("Total horizontal skyline span along X in meters (default 46.0)."),
                    "zPosition": MCPSchemaBuilder.number("Base Z depth for the skyline backdrop (default -28.0)."),
                    "minHeight": MCPSchemaBuilder.number("Minimum tower height in meters (default 11.0)."),
                    "maxHeight": MCPSchemaBuilder.number("Maximum tower height in meters (default 24.0)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic layout seed (default 73)."),
                    "facadeMaterial": MCPSchemaBuilder.string("Optional custom facade material (defaults to auto-created NeonRainSkylineGlass)."),
                    "beaconMaterial": MCPSchemaBuilder.string("Optional custom rooftop beacon material."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix (default SkylineTower).")
                ]
            )
        ),
        // V7.4 Venetian Gothic Heritage, Bounds-Exact Row Aligner, Canal Corridor Builder & 48-Shader Suite (216 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_venetian_palazzo",
            description: "Create an ornate Venetian Gothic Grand Canal palazzo facade with Istrian limestone plinth, 4-bay central marble loggia arcades, carved balustrade balcony, rooftop merlons & glowing salon windows (3 material slots: 0=fresco stucco, 1=marble arches/trim, 2=glowing windows).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default VenetianPalazzo)."),
                    "width": MCPSchemaBuilder.number("Facade width in meters (default 8.4)."),
                    "height": MCPSchemaBuilder.number("Total palazzo height in meters (default 7.8)."),
                    "wallMaterial": MCPSchemaBuilder.string("Material for slot 0 (fresco stucco walls & roof)."),
                    "marbleMaterial": MCPSchemaBuilder.string("Material for slot 1 (Istrian marble columns, balcony & cornices)."),
                    "windowMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing warm salon windows)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_bell_campanile",
            description: "Create a monumental Piazza San Marco Venetian brick bell tower (Campanile) with fluted brick pilasters, open 4-arch marble belfry loggia, bronze bell & pyramidal patinated-copper spire (3 material slots: 0=terracotta brick shaft, 1=marble belfry, 2=copper spire & bronze bell).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default BellCampanile)."),
                    "height": MCPSchemaBuilder.number("Total tower height in meters (default 14.8)."),
                    "brickMaterial": MCPSchemaBuilder.string("Material for slot 0 (terracotta brick shaft)."),
                    "marbleMaterial": MCPSchemaBuilder.string("Material for slot 1 (marble plinth, belfry & attic)."),
                    "spireMaterial": MCPSchemaBuilder.string("Material for slot 2 (patina copper spire & bronze bell)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_align_objects_row",
            description: "Place a list or name-prefix of objects cleanly shoulder-to-shoulder along the X or Z axis using their exact world bounding boxes with configurable `gap` spacing — eliminates overlaps automatically.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "objects": MCPSchemaBuilder.array(items: MCPSchemaBuilder.string("Object name or UUID."), description: "Optional explicit ordered list of object names or UUIDs."),
                    "prefix": MCPSchemaBuilder.string("Optional case-insensitive name prefix to match objects."),
                    "axis": MCPSchemaBuilder.string("Row axis: 'x' or 'z' (default 'x').", enumValues: ["x", "z"]),
                    "gap": MCPSchemaBuilder.number("Gap in meters between adjacent object bounding boxes (default 0.5)."),
                    "startCoordinate": MCPSchemaBuilder.number("Optional starting coordinate along the chosen axis (default centered around 0).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_canal_corridor",
            description: "One-click Venetian/Amsterdam waterfront corridor builder: creates a shimmering rippled canal water plane, left & right carved stone quays, and striped wooden mooring posts in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "canalWidth": MCPSchemaBuilder.number("Water channel width between quays in meters (default 8.4)."),
                    "length": MCPSchemaBuilder.number("Corridor length along Z in meters (default 44.0)."),
                    "quayWidth": MCPSchemaBuilder.number("Sidewalk quay width on each side in meters (default 10.0)."),
                    "waterMaterial": MCPSchemaBuilder.string("Optional custom canal water material."),
                    "quayMaterial": MCPSchemaBuilder.string("Optional custom quay stone material."),
                    "postMaterial": MCPSchemaBuilder.string("Optional custom mooring post material.")
                ]
            )
        ),
        // V7.5 GRAND MILESTONE: 220 Native MCP Tools · 50 Built-In 3D Metal Shaders · 14 Procedural HDRI Domes!
        MCPToolSchema(
            name: "object_add_eiffel_tower",
            description: "Create an iconic Parisian wrought-iron Eiffel Tower with 4 sweeping exponential lattice piers, grand arches, 2 champagne-lit observation decks, summit lighthouse crown & broadcast spire (3 material slots: 0=wrought iron lattice, 1=gilded arches/trim, 2=glowing champagne lights & beacon).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default EiffelIronTower)."),
                    "height": MCPSchemaBuilder.number("Total tower height in meters (default 17.5)."),
                    "ironMaterial": MCPSchemaBuilder.string("Material for slot 0 (wrought iron lattice & spire)."),
                    "trimMaterial": MCPSchemaBuilder.string("Material for slot 1 (base footings, decorative arches & deck railings)."),
                    "beaconMaterial": MCPSchemaBuilder.string("Material for slot 2 (champagne deck lights & summit lighthouse beacon)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_astral_portal",
            description: "Create a monumental carved Stargate/astral ring portal atop a stepped ceremonial dais with 9 gilded chevron housings & a shimmering double-sided quantum aurora energy vortex disc (3 material slots: 0=carved portal ring & dais, 1=gilded chevron housings, 2=quantum aurora plasma vortex).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default AstralPortal)."),
                    "radius": MCPSchemaBuilder.number("Portal ring radius in meters (default 3.2)."),
                    "ringMaterial": MCPSchemaBuilder.string("Material for slot 0 (carved portal ring & dais)."),
                    "chevronMaterial": MCPSchemaBuilder.string("Material for slot 1 (gilded chevron housings & step trim)."),
                    "vortexMaterial": MCPSchemaBuilder.string("Material for slot 2 (quantum aurora plasma event horizon)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_auto_compose_hero_shot",
            description: "Intelligent AI Cinematographer: computes the visible scene's exact world bounding box, places and activates a golden-ratio 3/4 establishing hero camera with calibrated focal length & focus distance, and enables Cinema AgX post-processing in one call.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "cameraName": MCPSchemaBuilder.string("Name for the composed hero camera (default AutoHeroCam)."),
                    "azimuthDegrees": MCPSchemaBuilder.number("Horizontal camera angle around Y in degrees (default 28.0)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Vertical elevation angle in degrees (default 18.0)."),
                    "focalLengthMM": MCPSchemaBuilder.number("Cinema lens focal length in mm (default 35.0)."),
                    "colorLook": MCPSchemaBuilder.string("Optional Cinema Color Grading LUT (default kodak2383).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_export_all_formats",
            description: "One-click Master Publisher: exports the active scene simultaneously to .macpoly, .glb, .usdz, .obj, and a hardware path-traced .png preview inside the specified output directory.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputDirectory": MCPSchemaBuilder.string("Destination directory where all 5 master deliverables will be written."),
                    "baseName": MCPSchemaBuilder.string("Base filename stem (defaults to active document name)."),
                    "width": MCPSchemaBuilder.integer("Preview PNG width (default 640)."),
                    "height": MCPSchemaBuilder.integer("Preview PNG height (default 400)."),
                    "spp": MCPSchemaBuilder.integer("Preview PNG path tracer samples per pixel (default 24).")
                ],
                required: ["outputDirectory"]
            )
        ),
        // V7.6 Andean Inca Sanctuary, Suspension Rope Bridge, Stepped Terraces, Material Usage Auditor & 52-Shader / 16-HDRI Suite (224 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_inca_sun_temple",
            description: "Create an iconic Machu Picchu curved Torreon Temple of the Sun atop 3 stepped Inca terraces with solstice windows, trapezoidal portal, Intihuatana sundial & beaten 24k gold Inti sun disc (3 material slots: 0=Inca polygonal masonry, 1=terrace/altar stone, 2=beaten sun gold).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default IncaSunTemple)."),
                    "width": MCPSchemaBuilder.number("Base width in meters (default 9.2)."),
                    "height": MCPSchemaBuilder.number("Total sanctuary height in meters (default 5.6)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (curved Inca polygonal granite walls)."),
                    "terraceMaterial": MCPSchemaBuilder.string("Material for slot 1 (stepped terraces, steps & Intihuatana stone)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 2 (beaten 24k sun disc & golden solstice trim)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_rope_bridge",
            description: "Create an authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging handrail ropes, vertical suspenders & weathered timber deck slats (3 material slots: 0=stone towers, 1=timber planks, 2=braided suspension ropes).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default SuspensionRopeBridge)."),
                    "span": MCPSchemaBuilder.number("Bridge span in meters (default 14.0)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (carved stone anchor towers)."),
                    "plankMaterial": MCPSchemaBuilder.string("Material for slot 1 (weathered timber walkway planks)."),
                    "ropeMaterial": MCPSchemaBuilder.string("Material for slot 2 (braided golden fiber cables & suspenders)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_terrace_steps",
            description: "Parametric mountain/garden agricultural terrace builder: spawns `tiers` stacked retaining masonry terraces with emerald grass tops ascending smoothly along -Z in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "tiers": MCPSchemaBuilder.integer("Number of ascending terrace tiers (2..10, default 4)."),
                    "baseWidth": MCPSchemaBuilder.number("Width of the widest bottom terrace in meters (default 22.0)."),
                    "tierDepth": MCPSchemaBuilder.number("Depth of each step along Z in meters (default 3.2)."),
                    "tierHeight": MCPSchemaBuilder.number("Vertical rise per tier in meters (default 0.95)."),
                    "startZ": MCPSchemaBuilder.number("Front Z position of the bottom terrace (default 2.0)."),
                    "wallMaterial": MCPSchemaBuilder.string("Optional retaining stone masonry material."),
                    "grassMaterial": MCPSchemaBuilder.string("Optional top meadow grass material."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix (default IncaTerrace).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_inspect_material_usage",
            description: "Audit all materials in the active scene: reports exact slot reference counts, 3D procedural shader codes, emissive status, and flags unused orphan materials for clean scene hygiene.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        // V7.7 Petra Nabataean Wonders, Caravan Tent, Orphan Material Purger, Siq Canyon Builder & 54-Shader Suite (228 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_petra_treasury",
            description: "Create the iconic Al-Khazneh Petra rose-red rock-cut Nabataean Treasury facade with 6 Corinthian columns, triangular pediment, broken upper pediment & circular tholos urn finial (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default PetraTreasury)."),
                    "width": MCPSchemaBuilder.number("Facade width in meters (default 11.4)."),
                    "height": MCPSchemaBuilder.number("Total facade height in meters (default 11.8)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (rose sandstone cliff & columns)."),
                    "trimMaterial": MCPSchemaBuilder.string("Material for slot 1 (carved capitals, pediments & urn)."),
                    "portalMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing recessed sanctuary chamber)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_caravan_tent",
            description: "Create a royal Silk-Road Bedouin oasis pavilion tent with scalloped tapestry canopy, carved cedar poles, brass finials & glowing hanging lantern (3 material slots: 0=woven tapestry canopy & carpet, 1=cedar poles & brass finials, 2=glowing hanging lantern).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default DesertCaravanTent)."),
                    "width": MCPSchemaBuilder.number("Tent width in meters (default 4.6)."),
                    "height": MCPSchemaBuilder.number("Center mast height in meters (default 3.2)."),
                    "fabricMaterial": MCPSchemaBuilder.string("Material for slot 0 (woven tapestry canopy & floor carpet)."),
                    "poleMaterial": MCPSchemaBuilder.string("Material for slot 1 (cedar poles & brass finials)."),
                    "lanternMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing hanging oasis lantern)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_purge_unused_materials",
            description: "Remove all unreferenced orphan materials from the active scene in a single undoable transaction, returning the exact count and names purged.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        MCPToolSchema(
            name: "scene_create_canyon_corridor",
            description: "One-click Siq / sandstone gorge builder: spawns towering layered left & right canyon cliff walls flanking a wind-rippled desert sand corridor in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "corridorWidth": MCPSchemaBuilder.number("Open width between canyon walls in meters (default 14.0)."),
                    "length": MCPSchemaBuilder.number("Corridor length along Z in meters (default 36.0)."),
                    "wallHeight": MCPSchemaBuilder.number("Cliff wall height in meters (default 16.0)."),
                    "cliffMaterial": MCPSchemaBuilder.string("Optional sandstone canyon cliff material."),
                    "sandMaterial": MCPSchemaBuilder.string("Optional desert sand floor material.")
                ]
            )
        ),
        // V7.8 Kyoto Zen Garden Teahouse, Sakura Cherry Tree, Stepping-Stone Path, Global Light Scaler & 56-Shader Suite (232 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_japanese_teahouse",
            description: "Create a lakeside Kyoto Zen Chashitsu teahouse raised on cedar pilings with wrap-around engawa veranda, backlit shoji lattice walls & upturned swept irimoya roof (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default JapaneseTeaHouse)."),
                    "width": MCPSchemaBuilder.number("Teahouse width in meters (default 6.2)."),
                    "height": MCPSchemaBuilder.number("Total roof ridge height in meters (default 4.6)."),
                    "timberMaterial": MCPSchemaBuilder.string("Material for slot 0 (cedar pilings, veranda & beams)."),
                    "roofMaterial": MCPSchemaBuilder.string("Material for slot 1 (swept slate pagoda roof)."),
                    "shojiMaterial": MCPSchemaBuilder.string("Material for slot 2 (backlit shoji paper lattice walls)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_sakura_tree",
            description: "Create a sculptural gnarled Japanese weeping Sakura cherry blossom tree with spreading boughs & lush cloud-like pink blossom clusters (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default SakuraCherryTree)."),
                    "height": MCPSchemaBuilder.number("Tree height in meters (default 4.8)."),
                    "barkMaterial": MCPSchemaBuilder.string("Material for slot 0 (gnarled dark cherry bark)."),
                    "blossomMaterial": MCPSchemaBuilder.string("Material for slot 1 (primary sakura canopy clusters)."),
                    "accentMaterial": MCPSchemaBuilder.string("Material for slot 2 (blush blossom puff highlights)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_stepping_stone_path",
            description: "Create an organic S-curved Zen garden stepping-stone walkway from `start` to `end` with natural seeded stone scale & yaw variation in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "start": MCPSchemaBuilder.vec3("Starting world position [x, y, z] (default [0, 0.05, 6])."),
                    "end": MCPSchemaBuilder.vec3("Ending world position [x, y, z] (default [0, 0.05, -6])."),
                    "count": MCPSchemaBuilder.integer("Number of stepping stones (3..32, default 9)."),
                    "curveAmplitude": MCPSchemaBuilder.number("Lateral S-curve meander amplitude in meters (default 1.1)."),
                    "stoneRadius": MCPSchemaBuilder.number("Average stone radius in meters (default 0.48)."),
                    "material": MCPSchemaBuilder.string("Optional stone material name or UUID."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix (default SteppingStone).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_set_all_lights_intensity_scale",
            description: "Multiply the intensity of every scene light by a scalar factor (0.05..10.0) in a single undoable batch — instant master lighting balance without touching individual lights.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "multiplier": MCPSchemaBuilder.number("Scalar multiplier applied to all lights' intensity (e.g. 1.25 or 0.75).")
                ],
                required: ["multiplier"]
            )
        ),
        // V7.9 Bavarian Alpine Fairytale Castle, Snowy Conifer Pine, Organic Pine Forest Generator, Camera Storyboard JSON Export & 58-Shader Suite (236 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_fairytale_castle",
            description: "Create a Neuschwanstein-inspired Bavarian Alpine fairytale palace with fortified stone bastion, gabled banquet Palas wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded finials (4 material slots: 0=limestone walls, 1=cobalt slate roof spires, 2=gilded finials, 3=warm glowing windows).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default FairytaleCastle)."),
                    "scaleFactor": MCPSchemaBuilder.number("Architectural scale multiplier (0.35..4.0, default 1.0)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (castle limestone & bastion walls)."),
                    "slateRoofMaterial": MCPSchemaBuilder.string("Material for slot 1 (conical slate spires & gable roof)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 2 (gilded ridge cresting & finials)."),
                    "windowGlowMaterial": MCPSchemaBuilder.string("Material for slot 3 (glowing Romanesque palace windows & lantern gallery)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_snowy_pine",
            description: "Create a snow-laden Alpine conifer spruce pine with tapered cedar trunk, scalloped evergreen needle skirts & glistening snow caps (3 material slots: 0=cedar bark, 1=evergreen needles, 2=frosted snow caps).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default SnowyPine)."),
                    "height": MCPSchemaBuilder.number("Tree height in meters (1.8..18.0, default 5.5)."),
                    "tiers": MCPSchemaBuilder.integer("Number of scalloped bough tiers (4..8, default 6)."),
                    "barkMaterial": MCPSchemaBuilder.string("Material for slot 0 (cedar trunk bark)."),
                    "foliageMaterial": MCPSchemaBuilder.string("Material for slot 1 (evergreen spruce needles)."),
                    "snowMaterial": MCPSchemaBuilder.string("Material for slot 2 (frosted snow drift caps)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_pine_forest",
            description: "Scatter a deterministic seeded ring/grove of snow-laden Alpine conifer pines around a central clearing (avoiding `innerRadius`) with organic height, yaw & spacing variation in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "center": MCPSchemaBuilder.vec3("Forest center [x, y, z] (default [0, 0, 0])."),
                    "count": MCPSchemaBuilder.integer("Number of pine trees (3..64, default 18)."),
                    "innerRadius": MCPSchemaBuilder.number("Central clearing radius kept clear in meters (default 8.0)."),
                    "outerRadius": MCPSchemaBuilder.number("Outer forest radius in meters (default 24.0)."),
                    "minHeight": MCPSchemaBuilder.number("Minimum tree height in meters (default 3.8)."),
                    "maxHeight": MCPSchemaBuilder.number("Maximum tree height in meters (default 7.6)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed (default 79)."),
                    "barkMaterial": MCPSchemaBuilder.string("Optional bark material name or UUID."),
                    "foliageMaterial": MCPSchemaBuilder.string("Optional foliage material name or UUID."),
                    "snowMaterial": MCPSchemaBuilder.string("Optional snow cap material name or UUID."),
                    "namePrefix": MCPSchemaBuilder.string("Optional tree name prefix (default AlpinePine).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_export_camera_presets_json",
            description: "Export all scene cameras (names, active flag, world translation/rotation, focal length, sensor width, f-stop, focus distance) to a deterministic JSON storyboard manifest on disk and return the full camera array inline.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Optional destination JSON file path on disk.")
                ]
            )
        ),
        // V8.0 GRAND MILESTONE (240 Native MCP Tools · 60 Built-In 3D Metal Shaders · 18 Procedural HDRI Sky Domes · 60 Flagship Showcases!)
        MCPToolSchema(
            name: "object_add_colosseum_arena",
            description: "Create a monumental Roman Flavian Colosseum Amphitheatre curved travertine colonnade with 2-4 stacked arched arcade stories, bronze medallions & glowing arena braziers (3 material slots: 0=travertine stone, 1=bronze accents, 2=brazier flames).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default ColosseumArena)."),
                    "radius": MCPSchemaBuilder.number("Amphitheatre outer radius in meters (4.0..24.0, default 8.5)."),
                    "tiers": MCPSchemaBuilder.integer("Number of stacked arched arcade stories (2..4, default 3)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (Roman travertine colonnade)."),
                    "bronzeMaterial": MCPSchemaBuilder.string("Material for slot 1 (imperial bronze medallions & braziers)."),
                    "flameMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing arena brazier fire)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_floating_citadel",
            description: "Create a levitating fantasy Crystal Spire Citadel perched atop a jagged inverted-pyramid floating sky-island rock mass with marble rotunda colonnade, soaring hexagonal crystal spires & gilded orbital halo rings (4 material slots: 0=floating crag rock, 1=marble rotunda, 2=luminous crystal spires, 3=gilded astral rings).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default FloatingCrystalCitadel)."),
                    "scaleFactor": MCPSchemaBuilder.number("Citadel scale multiplier (0.35..4.0, default 1.0)."),
                    "rockMaterial": MCPSchemaBuilder.string("Material for slot 0 (faceted floating island rock)."),
                    "marbleMaterial": MCPSchemaBuilder.string("Material for slot 1 (marble rotunda plinth & pillars)."),
                    "crystalMaterial": MCPSchemaBuilder.string("Material for slot 2 (soaring cosmic crystal spires)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 3 (levitating gilded astral halo rings)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_floating_islands",
            description: "Spawn a deterministic seeded archipelago of levitating faceted sky-island rocks crowned with glowing crystal shards orbiting a central point at varied elevations in a single atomic transaction (shares instanced mesh for fast GPU path tracing!).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "center": MCPSchemaBuilder.vec3("Archipelago center [x, y, z] (default [0, 6, -12])."),
                    "count": MCPSchemaBuilder.integer("Number of floating islands (3..32, default 9)."),
                    "innerRadius": MCPSchemaBuilder.number("Minimum horizontal orbit radius in meters (default 9.0)."),
                    "outerRadius": MCPSchemaBuilder.number("Maximum horizontal orbit radius in meters (default 24.0)."),
                    "minElevation": MCPSchemaBuilder.number("Minimum vertical offset from center.y in meters (default -2.5)."),
                    "maxElevation": MCPSchemaBuilder.number("Maximum vertical offset from center.y in meters (default 5.5)."),
                    "seed": MCPSchemaBuilder.integer("Deterministic PRNG seed (default 80)."),
                    "rockMaterial": MCPSchemaBuilder.string("Optional rock material name or UUID."),
                    "crystalMaterial": MCPSchemaBuilder.string("Optional crystal spire material name or UUID."),
                    "namePrefix": MCPSchemaBuilder.string("Optional name prefix (default SkyIsland).")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_v8_milestone_report",
            description: "Return the live MacPoly V8.0 Grand Milestone capability telemetry & scene readiness report (native MCP tool count, 60 built-in 3D Metal shaders, 18 procedural HDRI domes, self-illuminated shader list, live object/material/light/camera counts & bounds).",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),
        // V8.1 Parallel 14-Core HDRI Synthesis, Roman Triumphal Arch, Polynesian Overwater Bungalow, Lagoon Resort Pier, Lighting Contrast QA & 62-Shader Suite (244 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_triumphal_arch",
            description: "Create a monumental triple-bay Roman Triumphal Arch (Arch of Constantine / Arc de Triomphe) with engaged Corinthian columns, carved attic inscription & gilded quadriga chariot crown (3 material slots: 0=marble masonry, 1=gilded gold-leaf accents, 2=warm portal sconces).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default TriumphalArch)."),
                    "width": MCPSchemaBuilder.number("Total arch width in meters (6.0..28.0, default 11.5)."),
                    "height": MCPSchemaBuilder.number("Total arch height in meters (5.0..22.0, default 9.2)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (marble/travertine piers & attic)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 1 (gilded bronze plaque, medallions & quadriga)."),
                    "lanternMaterial": MCPSchemaBuilder.string("Material for slot 2 (warm central portal sconces)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_overwater_bungalow",
            description: "Create a Bora Bora / Maldives crystal-lagoon Overwater Bungalow villa raised on hardwood pilings with cantilevered sun deck, loungers, steep woven palm-thatch hipped roof & glowing warm interior (3 material slots: 0=teak timber, 1=woven palm thatch, 2=warm interior glass).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default OverwaterBungalow)."),
                    "width": MCPSchemaBuilder.number("Bungalow deck width in meters (3.4..12.0, default 5.4)."),
                    "depth": MCPSchemaBuilder.number("Bungalow deck depth in meters (3.8..14.0, default 6.2)."),
                    "timberMaterial": MCPSchemaBuilder.string("Material for slot 0 (teak pilings, deck & cabin walls)."),
                    "thatchMaterial": MCPSchemaBuilder.string("Material for slot 1 (woven palm-thatch roof & sun loungers)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 2 (glowing panoramic villa windows)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_lagoon_resort_pier",
            description: "Build a Bora Bora crystal-lagoon timber boardwalk pier flanked symmetrically on left and right by instanced Overwater Bungalows facing the turquoise lagoon in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "pairs": MCPSchemaBuilder.integer("Number of left/right bungalow pairs along the pier (1..6, default 3)."),
                    "spacingZ": MCPSchemaBuilder.number("Distance along -Z between bungalow pairs in meters (default 8.8)."),
                    "pierHalfOffset": MCPSchemaBuilder.number("Lateral offset of bungalows from pier centerline in meters (default 5.6)."),
                    "startZ": MCPSchemaBuilder.number("Starting Z coordinate of the pier (default 6.0)."),
                    "timberMaterial": MCPSchemaBuilder.string("Optional teak timber material."),
                    "thatchMaterial": MCPSchemaBuilder.string("Optional woven palm-thatch material."),
                    "glowMaterial": MCPSchemaBuilder.string("Optional warm villa window material.")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_analyze_lighting_contrast",
            description: "Audit scene lighting energy, key-to-ambient contrast ratio, shadow-casting light count, emissive surface count, HDRI exposure & tone-mapping configuration, returning actionable cinema lighting recommendations.",
            inputSchema: MCPSchemaBuilder.object(properties: [:])
        ),

        // V8.3 Silk Road Palace, Bioluminescent Canopy Flora, Catenary Lantern Garlands, Turntable Orbit Manifest, 64 3D Shaders & 20 HDRI Domes (248 Native MCP Tools!)
        MCPToolSchema(
            name: "object_add_oriental_palace",
            description: "Create a monumental Samarkand / Isfahan Timurid Oriental Iwan Palace Pavilion with soaring pishtaq archway, ribbed turquoise melon dome, twin corner tiled minarets & glowing sanctuary alcoves (4 material slots: 0=limestone masonry, 1=turquoise dome & tile, 2=gilded finials/trim, 3=warm glowing arch interiors).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default OrientalPalace)."),
                    "width": MCPSchemaBuilder.number("Palace width in meters (8.0..28.0, default 14.0)."),
                    "depth": MCPSchemaBuilder.number("Palace depth in meters (5.5..20.0, default 9.5)."),
                    "height": MCPSchemaBuilder.number("Palace overall height in meters (7.5..24.0, default 12.5)."),
                    "masonryMaterial": MCPSchemaBuilder.string("Material for slot 0 (stone masonry, plinth & minarets)."),
                    "domeMaterial": MCPSchemaBuilder.string("Material for slot 1 (ribbed turquoise melon dome & glazed friezes)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 2 (24k gilded finials, balconies & crests)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 3 (warm sanctuary arched portals & lantern windows)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_fantasy_mushroom_tree",
            description: "Create a sculpted giant bioluminescent canopy mushroom tree with flared buttress roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & companion baby mushrooms (3 material slots: 0=stalk/roots, 1=canopy cap, 2=luminous gills & spore beads).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default BiolumMushroomTree)."),
                    "height": MCPSchemaBuilder.number("Tree height in meters (1.6..16.0, default 5.4)."),
                    "capRadius": MCPSchemaBuilder.number("Canopy umbrella cap radius in meters (0.8..7.5, default 2.4)."),
                    "stalkMaterial": MCPSchemaBuilder.string("Material for slot 0 (flared organic stalk & roots)."),
                    "capMaterial": MCPSchemaBuilder.string("Material for slot 1 (domed canopy cap)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 2 (luminous gills & glowing spore nodules)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_lantern_garland",
            description: "String a catenary festoon lantern garland between two 3D world anchor points with configurable sag, glowing lantern count, optional warm point lights & shared instanced lantern geometry in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "namePrefix": MCPSchemaBuilder.string("Prefix for garland objects (default LanternGarland)."),
                    "start": MCPSchemaBuilder.vec3("Start anchor [x, y, z] in meters (required)."),
                    "end": MCPSchemaBuilder.vec3("End anchor [x, y, z] in meters (required)."),
                    "lanternCount": MCPSchemaBuilder.integer("Number of glowing hanging lanterns along the catenary (2..24, default 9)."),
                    "sag": MCPSchemaBuilder.number("Midpoint catenary drop sag in meters (0.0..6.0, default 1.1)."),
                    "lanternRadius": MCPSchemaBuilder.number("Lantern globe radius in meters (0.06..0.6, default 0.18)."),
                    "lanternMaterial": MCPSchemaBuilder.string("Optional glowing emissive lantern material."),
                    "addPointLights": MCPSchemaBuilder.boolean("Add subtle warm point lights along the garland (default true).")
                ],
                required: ["start", "end"]
            )
        ),
        MCPToolSchema(
            name: "scene_export_turntable_frames_manifest",
            description: "Export a deterministic multi-angle 360-degree turntable orbit camera manifest JSON (positions, targets, lens FOV, bounds & studio metadata) for WebGL, VisionOS, or automated batch rendering pipelines.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "path": MCPSchemaBuilder.string("Absolute or workspace-relative output JSON path (required)."),
                    "frameCount": MCPSchemaBuilder.integer("Number of evenly spaced orbit angles (4..72, default 24)."),
                    "elevationDegrees": MCPSchemaBuilder.number("Camera elevation angle in degrees above horizon (5..70, default 22).")
                ],
                required: ["path"]
            )
        ),

        // V8.4 250+ NATIVE MCP TOOLS GRAND MILESTONE (252 Tools · 66 3D Shaders · 20 HDRI Domes!)
        MCPToolSchema(
            name: "object_add_himalayan_stupa",
            description: "Create a monumental Nepalese / Tibetan Boudhanath Himalayan Stupa with 3-tier mandala plinth, smooth hemispherical Anda dome, gilded square Harmika tower, 13-stepped golden spire & butter-lamp niches (4 material slots: 0=whitewashed dome/plinth, 1=gilded mandala gold, 2=crimson/turquoise trim, 3=warm butter-lamp glow).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default HimalayanStupa)."),
                    "baseWidth": MCPSchemaBuilder.number("Mandala base width in meters (4.5..24.0, default 9.5)."),
                    "height": MCPSchemaBuilder.number("Overall stupa height in meters (5.5..26.0, default 11.8)."),
                    "masonryMaterial": MCPSchemaBuilder.string("Material for slot 0 (whitewashed mandala & Anda dome)."),
                    "goldMaterial": MCPSchemaBuilder.string("Material for slot 1 (gilded Harmika, 13-step spire & finial)."),
                    "accentMaterial": MCPSchemaBuilder.string("Material for slot 2 (crimson/turquoise frieze accents)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 3 (warm butter-lamp niches)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_alpine_cable_car",
            description: "Create an iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic bay windows, steel swan-neck hanger mast, twin cable pulley carriage & warm glowing cabin interior (4 material slots: 0=painted hull, 1=brushed steel hanger/carriage, 2=panoramic glass, 3=warm cabin interior).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default AlpineCableCar)."),
                    "length": MCPSchemaBuilder.number("Cabin length in meters (2.2..8.0, default 3.6)."),
                    "width": MCPSchemaBuilder.number("Cabin width in meters (1.6..5.0, default 2.4)."),
                    "height": MCPSchemaBuilder.number("Cabin body height in meters (1.8..4.5, default 2.5)."),
                    "hullMaterial": MCPSchemaBuilder.string("Material for slot 0 (painted alpine aluminum hull)."),
                    "steelMaterial": MCPSchemaBuilder.string("Material for slot 1 (brushed steel hanger arm & pulleys)."),
                    "glassMaterial": MCPSchemaBuilder.string("Material for slot 2 (panoramic bay window glass)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 3 (warm cabin interior glow)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_prayer_flag_canopy",
            description: "String a radiating multi-strand Tibetan / Himalayan 5-element Prayer Flag Canopy (Blue, White, Red, Green, Yellow) fanning gracefully from a central high apex down to surrounding radial anchors in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "namePrefix": MCPSchemaBuilder.string("Prefix for prayer flag objects (default PrayerFlags)."),
                    "apex": MCPSchemaBuilder.vec3("Central high spire anchor [x, y, z] in meters (required)."),
                    "radius": MCPSchemaBuilder.number("Horizontal radial span to outer anchors in meters (3.0..28.0, default 10.5)."),
                    "anchorY": MCPSchemaBuilder.number("Height of outer anchor points in meters (default 1.8)."),
                    "strandCount": MCPSchemaBuilder.integer("Number of radiating flag strands (3..12, default 6)."),
                    "flagsPerStrand": MCPSchemaBuilder.integer("Number of prayer flags per strand (4..18, default 10)."),
                    "sag": MCPSchemaBuilder.number("Catenary drop sag per strand in meters (default 1.2).")
                ],
                required: ["apex"]
            )
        ),
        MCPToolSchema(
            name: "scene_export_studio_portfolio_html",
            description: "Export a self-contained Apple-styled interactive HTML5 Studio Portfolio Page (.html) with an embedded base64 Hardware Path-Traced beauty render, scene geometry/material/shader/HDRI telemetry cards, and optional Apple Quick Look USDZ AR link.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination .html file path (required)."),
                    "title": MCPSchemaBuilder.string("Optional hero title displayed on the portfolio page."),
                    "usdzFilename": MCPSchemaBuilder.string("Optional companion .usdz filename for Apple Quick Look AR button."),
                    "width": MCPSchemaBuilder.integer("Embedded render width in px (320..1920, default 1280)."),
                    "height": MCPSchemaBuilder.integer("Embedded render height in px (240..1080, default 720)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel (4..128, default 48).")
                ],
                required: ["outputPath"]
            )
        ),

        // V8.5 256 NATIVE MCP TOOLS MILESTONE (2^8 Tools · 68 3D Shaders · 3-Mode Studio Previewer & Lookboard!)
        MCPToolSchema(
            name: "object_add_victorian_conservatory",
            description: "Create a monumental Kew Gardens / Crystal Palace Victorian Iron-and-Glass Botanical Conservatory Pavilion with carved limestone dwarf walls, arched wrought-iron rib trusses, central glazed cupola dome, portico & glowing warm botanical interior (4 material slots: 0=stone walls/plinth, 1=wrought iron trusses, 2=crystal conservatory glass, 3=warm interior glow).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default VictorianConservatory)."),
                    "width": MCPSchemaBuilder.number("Conservatory width in meters (10.0..32.0, default 18.0)."),
                    "depth": MCPSchemaBuilder.number("Conservatory depth in meters (6.0..18.0, default 9.0)."),
                    "height": MCPSchemaBuilder.number("Overall height in meters (7.0..20.0, default 11.5)."),
                    "stoneMaterial": MCPSchemaBuilder.string("Material for slot 0 (limestone plinth & dwarf walls)."),
                    "ironMaterial": MCPSchemaBuilder.string("Material for slot 1 (blackened Victorian wrought iron)."),
                    "glassMaterial": MCPSchemaBuilder.string("Material for slot 2 (crystal skylight glazing)."),
                    "glowMaterial": MCPSchemaBuilder.string("Material for slot 3 (warm glowing botanical interior)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "object_add_deep_sea_jellyfish",
            description: "Create a sculpted Bioluminescent Abyssal Moon-Jellyfish with scalloped translucent bell dome, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles (3 material slots: 0=bell dome, 1=luminous margin & oral arms, 2=trailing tentacles).",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "name": MCPSchemaBuilder.string("Object name (default BiolumJellyfish)."),
                    "bellRadius": MCPSchemaBuilder.number("Bell dome radius in meters (0.35..4.0, default 1.15)."),
                    "tentacleLength": MCPSchemaBuilder.number("Trailing tentacle length in meters (0.8..9.0, default 3.2)."),
                    "bellMaterial": MCPSchemaBuilder.string("Material for slot 0 (bioluminescent translucent bell)."),
                    "marginMaterial": MCPSchemaBuilder.string("Material for slot 1 (glowing margin ring & oral hood)."),
                    "tentacleMaterial": MCPSchemaBuilder.string("Material for slot 2 (waving trailing tentacles)."),
                    "translation": MCPSchemaBuilder.vec3("World position [x, y, z]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Euler XYZ rotation in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Scale [x, y, z].")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_create_hanging_botanical_planters",
            description: "Create a symmetrical row of Victorian wrought-iron hanging botanical planters with suspension rods, sculptural foliage canopies & warm Edison glow bulbs in a single atomic transaction.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "namePrefix": MCPSchemaBuilder.string("Prefix for planter objects (default HangingPlanter)."),
                    "count": MCPSchemaBuilder.integer("Number of hanging planters in the row (2..12, default 6)."),
                    "spanX": MCPSchemaBuilder.number("Total horizontal X span in meters (default 14.0)."),
                    "ceilingY": MCPSchemaBuilder.number("Ceiling anchor Y height in meters (default 6.8)."),
                    "zPosition": MCPSchemaBuilder.number("World Z coordinate of the row (default -5.0)."),
                    "ironMaterial": MCPSchemaBuilder.string("Optional wrought-iron basket/rod material."),
                    "foliageMaterial": MCPSchemaBuilder.string("Optional lush moss/foliage material.")
                ]
            )
        ),
        MCPToolSchema(
            name: "scene_export_lookboard_contact_sheet",
            description: "Render a 2x2 Cinema Film Look A/B/C/D Contact Sheet PNG comparing Kodak 2383 (TL), Fuji Velvia 50 (TR), Golden Hour (BL), and Moonlight Teal (BR) under AgX tone mapping in a single call.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "outputPath": MCPSchemaBuilder.string("Destination 2x2 PNG file path (required)."),
                    "tileWidth": MCPSchemaBuilder.integer("Width per quadrant tile in px (160..960, default 480)."),
                    "tileHeight": MCPSchemaBuilder.integer("Height per quadrant tile in px (90..540, default 270)."),
                    "spp": MCPSchemaBuilder.integer("Path tracer samples per pixel per tile (4..64, default 24).")
                ],
                required: ["outputPath"]
            )
        ),
        // V9.1 Blender Parity Edit-Mode & Proportional Editing Tools (263 Native MCP Tools!)
        MCPToolSchema(
            name: "mesh_poke_faces",
            description: "Blender-parity Poke Faces: inserts a center vertex at each target face centroid (optionally offset along face normal) and fans triangles to boundary edges.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "faceIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Face ID"), description: "Optional list of face IDs; omit or empty to poke all faces."),
                    "offset": MCPSchemaBuilder.number("Normal spike offset in meters (default 0.0).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_shrink_fatten",
            description: "Blender-parity Shrink/Fatten (Alt+S): displaces target vertices along their smooth vertex normals.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "vertexIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Vertex ID"), description: "Optional list of vertex IDs; omit to affect all vertices."),
                    "distance": MCPSchemaBuilder.number("Displacement distance along vertex normals in meters (+ fattens, - shrinks).")
                ],
                required: ["object", "distance"]
            )
        ),
        MCPToolSchema(
            name: "mesh_smooth_vertices",
            description: "Blender-parity Laplacian Smooth Vertices: relaxes target vertices toward neighbor averages.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "vertexIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Vertex ID"), description: "Optional list of vertex IDs; omit to smooth all vertices."),
                    "factor": MCPSchemaBuilder.number("Smoothing blend factor 0..1 (default 0.5)."),
                    "iterations": MCPSchemaBuilder.integer("Iteration count 1..64 (default 4).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_to_sphere",
            description: "Blender-parity To Sphere / Circularize (Shift+Alt+S): morphs target vertices smoothly toward a sphere of best-fit or explicit radius.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "vertexIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Vertex ID"), description: "Optional list of vertex IDs; omit to morph all vertices."),
                    "factor": MCPSchemaBuilder.number("Blend factor 0..1 (default 1.0)."),
                    "center": MCPSchemaBuilder.vec3("Optional sphere center in local coordinates."),
                    "radius": MCPSchemaBuilder.number("Optional explicit sphere radius in meters.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_symmetrize",
            description: "Blender-parity Symmetrize: bisects along an axis plane, keeps the chosen half, mirrors it, and welds center seam vertices.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "axis": MCPSchemaBuilder.string("Symmetry axis: 'x', 'y', or 'z' (default 'x').", enumValues: ["x", "y", "z"]),
                    "positiveToNegative": MCPSchemaBuilder.boolean("If true copies +axis to -axis; if false copies -axis to +axis (default true)."),
                    "weldTolerance": MCPSchemaBuilder.number("Center seam weld tolerance in meters (default 0.0001).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_subdivide_faces",
            description: "Blender-parity Local Subdivide Faces: splits target quad/tri/ngon faces into finer grids while preserving UVs and material slots.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "faceIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Face ID"), description: "Optional list of face IDs; omit to subdivide all faces."),
                    "cuts": MCPSchemaBuilder.integer("Number of interior edge cuts 1..4 (default 1).")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "mesh_proportional_transform",
            description: "Blender-parity Proportional Editing (O): transforms selected or spatially matched vertices with smooth/sphere/linear/sharp soft-selection falloff.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Target mesh object name or UUID."),
                    "vertexIDs": MCPSchemaBuilder.array(items: MCPSchemaBuilder.integer("Vertex ID"), description: "Optional seed vertex IDs; if omitted uses nearest vertex to 'center'."),
                    "center": MCPSchemaBuilder.vec3("Local-space center point used to find seed vertex if vertexIDs is omitted (default [0,0,0])."),
                    "translation": MCPSchemaBuilder.vec3("Local-space translation delta [dx, dy, dz]."),
                    "rotationDegrees": MCPSchemaBuilder.vec3("Local-space Euler rotation delta [rx, ry, rz] in degrees."),
                    "scale": MCPSchemaBuilder.vec3("Local-space scale multiplier [sx, sy, sz]."),
                    "radius": MCPSchemaBuilder.number("Proportional falloff radius in meters (default 1.0)."),
                    "falloff": MCPSchemaBuilder.string("Falloff curve: smooth, linear, sphere, sharp (default smooth).", enumValues: ["smooth", "linear", "sphere", "sharp"])
                ],
                required: ["object"]
            )
        ),
        // V9.2 Blender Parity Animation Constraints & F-Curve Tools (268 Native MCP Tools!)
        MCPToolSchema(
            name: "constraint_add",
            description: "Add a live Blender-parity Object Constraint (trackTo, copyLocation, copyRotation, copyScale, limitLocation, limitRotation, or orbitAround) to any camera, light, mesh, or empty.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Constrained object name or UUID."),
                    "kind": MCPSchemaBuilder.string("Constraint kind.", enumValues: ["trackTo", "copyLocation", "copyRotation", "copyScale", "limitLocation", "limitRotation", "orbitAround"]),
                    "targetObject": MCPSchemaBuilder.string("Optional target object name or UUID (for trackTo, copyLocation/Rotation/Scale, orbitAround)."),
                    "influence": MCPSchemaBuilder.number("Constraint blend influence 0..1 (default 1.0)."),
                    "trackAxis": MCPSchemaBuilder.string("Aim axis for trackTo: -Z (default for cameras/lights), +Z, +X, -X, +Y, -Y.", enumValues: ["-Z", "+Z", "+X", "-X", "+Y", "-Y"]),
                    "upAxis": MCPSchemaBuilder.string("Up axis for trackTo or orbit axis for orbitAround: x, y, z (default y).", enumValues: ["x", "y", "z"]),
                    "offset": MCPSchemaBuilder.vec3("World offset [x,y,z] for copyLocation."),
                    "min": MCPSchemaBuilder.vec3("Minimum [x,y,z] clamp for limitLocation/limitRotation."),
                    "max": MCPSchemaBuilder.vec3("Maximum [x,y,z] clamp for limitLocation/limitRotation."),
                    "radius": MCPSchemaBuilder.number("Orbit radius in meters for orbitAround (default 3.0)."),
                    "speedDegreesPerSecond": MCPSchemaBuilder.number("Angular velocity in deg/s for orbitAround (default 45.0)."),
                    "phaseDegrees": MCPSchemaBuilder.number("Initial orbit angle phase in degrees (default 0.0).")
                ],
                required: ["object", "kind"]
            )
        ),
        MCPToolSchema(
            name: "constraint_list",
            description: "List all active Object Constraints on an object.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID.")
                ],
                required: ["object"]
            )
        ),
        MCPToolSchema(
            name: "constraint_remove",
            description: "Remove an Object Constraint from an object by constraint UUID.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "object": MCPSchemaBuilder.string("Object name or UUID."),
                    "constraintID": MCPSchemaBuilder.string("Constraint UUID to remove.")
                ],
                required: ["object", "constraintID"]
            )
        ),
        MCPToolSchema(
            name: "fcurve_apply_easing",
            description: "Apply a Blender-parity F-Curve easing preset (step, linear, easeInOut, easeIn, easeOut, overshoot) across keyframes of an animation track.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "clip": MCPSchemaBuilder.string("Optional clip name or UUID (defaults to active clip)."),
                    "object": MCPSchemaBuilder.string("Animated object name or UUID."),
                    "property": MCPSchemaBuilder.string("Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation)."),
                    "preset": MCPSchemaBuilder.string("Easing preset.", enumValues: ["step", "linear", "easeInOut", "easeIn", "easeOut", "overshoot"])
                ],
                required: ["object", "preset"]
            )
        ),
        MCPToolSchema(
            name: "fcurve_set_extrapolation",
            description: "Set F-Curve extrapolation mode (constant, cycle, pingPong) on an animation track.",
            inputSchema: MCPSchemaBuilder.object(
                properties: [
                    "clip": MCPSchemaBuilder.string("Optional clip name or UUID (defaults to active clip)."),
                    "object": MCPSchemaBuilder.string("Animated object name or UUID."),
                    "property": MCPSchemaBuilder.string("Channel property: translation, rotation, scale, lightIntensity, cameraFocalLength (default translation)."),
                    "extrapolation": MCPSchemaBuilder.string("Extrapolation mode.", enumValues: ["constant", "cycle", "pingPong"])
                ],
                required: ["object", "extrapolation"]
            )
        )
    ]

    // MARK: - Tool Dispatch

    func callTool(name: String, arguments: [String: JSONValue]) async -> MCPToolCallResult {
        do {
            switch name {
            // Document & History
            case "scene_new": return try await handleSceneNew(arguments)
            case "scene_open": return try await handleSceneOpen(arguments)
            case "scene_save": return try await handleSceneSave(arguments)
            case "scene_inspect": return await handleSceneInspect()
            case "scene_validate": return await handleSceneValidate()
            case "scene_diff": return await handleSceneDiff(arguments)
            case "scene_undo": return try await handleSceneUndo()
            case "scene_redo": return try await handleSceneRedo()
            case "scene_history": return await handleSceneHistory()

            // Objects & Hierarchy
            case "object_add_primitive": return try await handleObjectAddPrimitive(arguments)
            case "object_add_camera": return try await handleObjectAddCamera(arguments)
            case "object_add_light": return try await handleObjectAddLight(arguments)
            case "object_add_empty": return try await handleObjectAddEmpty(arguments)
            case "object_transform": return try await handleObjectTransform(arguments)
            case "object_duplicate": return try await handleObjectDuplicate(arguments)
            case "object_reparent": return try await handleObjectReparent(arguments)
            case "object_delete": return try await handleObjectDelete(arguments)
            case "object_rename": return try await handleObjectRename(arguments)
            case "object_make_unique": return try await handleObjectMakeUnique(arguments)
            case "object_apply_transform": return try await handleObjectApplyTransform(arguments)

            // Mesh & Topology Editing
            case "mesh_select_faces": return try await handleMeshSelectFaces(arguments)
            case "mesh_extrude": return try await handleMeshExtrude(arguments)
            case "mesh_inset": return try await handleMeshInset(arguments)
            case "mesh_bevel": return try await handleMeshBevel(arguments)
            case "mesh_loop_cut": return try await handleMeshLoopCut(arguments)
            case "mesh_sculpt_stroke": return try await handleMeshSculptStroke(arguments)
            case "mesh_inspect": return try await handleMeshInspect(arguments)

            // Modifiers
            case "modifier_add": return try await handleModifierAdd(arguments)
            case "modifier_remove": return try await handleModifierRemove(arguments)
            case "modifier_apply_through": return try await handleModifierApplyThrough(arguments)

            // Surfaces, UVs, Materials & Environment
            case "uv_project": return try await handleUVProject(arguments)
            case "uv_unwrap_and_pack": return try await handleUVUnwrapAndPack(arguments)
            case "material_create": return try await handleMaterialCreate(arguments)
            case "material_assign": return try await handleMaterialAssign(arguments)
            case "environment_set": return try await handleEnvironmentSet(arguments)

            // Animation
            case "clip_create": return try await handleClipCreate(arguments)
            case "keyframe_insert": return try await handleKeyframeInsert(arguments)
            case "pose_evaluate": return try await handlePoseEvaluate(arguments)

            // Visual Feedback, Rendering & Exchange
            case "render_frame": return try await handleRenderFrame(arguments)
            case "render_multiview_contact_sheet": return try await handleRenderMultiviewContactSheet(arguments)
            case "render_movie": return try await handleRenderMovie(arguments)
            case "export_glb": return try await handleExportGLB(arguments)
            case "export_obj": return try await handleExportOBJ(arguments)
            case "export_usdz": return try await handleExportUSDZ(arguments)

            // V1.3 Advanced Modeling, Curves, 3D Text, Remeshing, Decimation & High-to-Low Baking
            case "mesh_boolean": return try await handleMeshBoolean(arguments)
            case "mesh_bisect": return try await handleMeshBisect(arguments)
            case "mesh_voxel_remesh": return try await handleMeshVoxelRemesh(arguments)
            case "mesh_decimate": return try await handleMeshDecimate(arguments)
            case "object_add_curve_sweep": return try await handleObjectAddCurveSweep(arguments)
            case "object_add_lathe": return try await handleObjectAddLathe(arguments)
            case "object_add_3d_text": return try await handleObjectAdd3DText(arguments)
            case "bake_maps": return try await handleBakeMaps(arguments)

            // V1.5 Character Rigging, Skinning, IK & Shape Keys
            case "rig_create_skeleton": return try await handleRigCreateSkeleton(arguments)
            case "rig_bind_automatic_weights": return try await handleRigBindAutomaticWeights(arguments)
            case "rig_pose_joint": return try await handleRigPoseJoint(arguments)
            case "rig_add_ik": return try await handleRigAddIK(arguments)
            case "shape_key_add": return try await handleShapeKeyAdd(arguments)
            case "shape_key_set_weight": return try await handleShapeKeySetWeight(arguments)

            // V1.6 Procedural Geometry & Shader Node Graphs
            case "geo_nodes_create_scatter": return try await handleGeoNodesCreateScatter(arguments)
            case "geo_nodes_create_noise_displace": return try await handleGeoNodesCreateNoiseDisplace(arguments)
            case "geo_nodes_clear": return try await handleGeoNodesClear(arguments)
            case "shader_nodes_create_preset": return try await handleShaderNodesCreatePreset(arguments)
            case "node_graph_validate": return try await handleNodeGraphValidate(arguments)
            case "shader_nodes_inspect_msl": return try await handleShaderNodesInspectMSL(arguments)

            // V1.8 Cinema Area Lights & Real-Time Post-Processing
            case "add_area_light": return try await handleAddAreaLight(arguments)
            case "configure_post_process": return try await handleConfigurePostProcess(arguments)

            // V1.9 One-Click Mesh Auto-Repair & 3D Weight Painting
            case "mesh_auto_repair": return try await handleMeshAutoRepair(arguments)
            case "rig_paint_weights": return try await handleRigPaintWeights(arguments)

            // V2.0 Deterministic Physics Simulation, USDZ Import & Deliver Asset Package
            case "physics_simulate_rigid_bodies": return try await handlePhysicsSimulateRigidBodies(arguments)
            case "physics_simulate_cloth": return try await handlePhysicsSimulateCloth(arguments)
            case "import_usdz": return try await handleImportUSDZ(arguments)
            case "deliver_asset_package": return try await handleDeliverAssetPackage(arguments)

            // V2.2 Parametric Hard-Surface Generators & Auto Studio Stage
            case "object_add_rounded_box": return try await handleObjectAddRoundedBox(arguments)
            case "object_add_gear": return try await handleObjectAddGear(arguments)
            case "object_add_helix": return try await handleObjectAddHelix(arguments)
            case "studio_stage_scene": return try await handleStudioStageScene(arguments)

            // V2.3 360° Turntable Generator
            case "animation_create_turntable": return try await handleAnimationCreateTurntable(arguments)

            // V2.4 Smart UV Auto-Seam & Texel Equalizer
            case "uv_smart_unwrap": return try await handleUVSmartUnwrap(arguments)

            // V2.5 Architectural & Organic Procedural Generators
            case "object_add_fluted_column": return try await handleObjectAddFlutedColumn(arguments)
            case "object_add_spiral_staircase": return try await handleObjectAddSpiralStaircase(arguments)
            case "object_add_procedural_tree": return try await handleObjectAddProceduralTree(arguments)

            // V2.6 Procedural Terrain & Articulated IK Character Rig
            case "object_add_terrain": return try await handleObjectAddTerrain(arguments)
            case "rig_add_articulated_character": return try await handleRigAddArticulatedCharacter(arguments)

            // V2.7 Precision Layout & Cinema Camera Framing
            case "scene_align_and_distribute": return try await handleSceneAlignAndDistribute(arguments)
            case "camera_frame_subject": return try await handleCameraFrameSubject(arguments)

            // V2.8 STL 3D-Printing Exchange & Print-Prep Validator
            case "export_stl": return try await handleExportSTL(arguments)
            case "import_stl": return try await handleImportSTL(arguments)
            case "scene_print_prep_check": return try await handleScenePrintPrepCheck(arguments)

            // V2.9 Physically-Based Volumetric Atmosphere & Exponential Height Fog
            case "configure_atmosphere": return try await handleConfigureAtmosphere(arguments)

            // V3.0 Precision Gemstone, Archway & Geodesic Dome Generators
            case "object_add_gemstone": return try await handleObjectAddGemstone(arguments)
            case "object_add_archway": return try await handleObjectAddArchway(arguments)
            case "object_add_geodesic_dome": return try await handleObjectAddGeodesicDome(arguments)

            // V3.2 Venetian Arched Bridge, Gondola Hull & Canal Lantern Post Generators
            case "object_add_arched_bridge": return try await handleObjectAddArchedBridge(arguments)
            case "object_add_boat_hull": return try await handleObjectAddBoatHull(arguments)
            case "object_add_lantern_post": return try await handleObjectAddLanternPost(arguments)

            // V3.3 Product & Interior Design Generators + Scene Automation (100 MCP Tools Milestone!)
            case "object_add_wine_glass": return try await handleObjectAddWineGlass(arguments)
            case "object_add_midcentury_chair": return try await handleObjectAddMidCenturyChair(arguments)
            case "object_add_pendant_lamp": return try await handleObjectAddPendantLamp(arguments)
            case "scene_scatter_objects": return try await handleSceneScatterObjects(arguments)
            case "scene_batch_material_replace": return try await handleSceneBatchMaterialReplace(arguments)

            // V3.5 Watertight Staunton Chess Piece & Luxury Chess Set Generators (102 Tools!)
            case "object_add_chess_piece": return try await handleObjectAddChessPiece(arguments)
            case "scene_add_chess_set": return try await handleSceneAddChessSet(arguments)

            // V3.6 Watertight Concert Grand Piano & Tufted Bench Generators (104 Tools!)
            case "object_add_grand_piano": return try await handleObjectAddGrandPiano(arguments)
            case "object_add_piano_bench": return try await handleObjectAddPianoBench(arguments)

            // V3.7 Watertight Striped Coastal Lighthouse & Basalt Cliff Island Generators (106 Tools!)
            case "object_add_lighthouse": return try await handleObjectAddLighthouse(arguments)
            case "object_add_cliff_island": return try await handleObjectAddCliffIsland(arguments)

            // V3.9 Watertight Botanical Conservatory Courtyard Generators (108 Tools!)
            case "object_add_fountain": return try await handleObjectAddFountain(arguments)
            case "object_add_planter": return try await handleObjectAddPlanter(arguments)

            // V4.0 Traditional East-Asian Architectural Generators (110 Tools!)
            case "object_add_pagoda_roof": return try await handleObjectAddPagodaRoof(arguments)
            case "object_add_torii_gate": return try await handleObjectAddToriiGate(arguments)

            // V4.1 Sculptural Tea Ceremony & SSS Generators (112 Tools!)
            case "object_add_ceramic_teapot": return try await handleObjectAddCeramicTeapot(arguments)
            case "object_add_pillar_candle": return try await handleObjectAddPillarCandle(arguments)

            // V4.2 Automotive Industrial Design Generators (114 Tools!)
            case "object_add_concept_supercar": return try await handleObjectAddConceptSupercar(arguments)
            case "object_add_alloy_wheel": return try await handleObjectAddAlloyWheel(arguments)

            // V4.3 Medieval Fortress & Castle Generators (116 Tools!)
            case "object_add_castle_tower": return try await handleObjectAddCastleTower(arguments)
            case "object_add_battlement_wall": return try await handleObjectAddBattlementWall(arguments)

            // V4.4 Precision Optical & Industrial Design Generators (118 Tools!)
            case "object_add_vintage_camera": return try await handleObjectAddVintageCamera(arguments)
            case "object_add_camera_lens": return try await handleObjectAddCameraLens(arguments)

            // V4.5 Classical Luthier & Stringed Instrument Generators (120 Native MCP Tools Milestone!)
            case "object_add_violin": return try await handleObjectAddViolin(arguments)
            case "object_add_violin_bow": return try await handleObjectAddViolinBow(arguments)

            // V4.6 Maritime & Nautical Generators (122 Native MCP Tools!)
            case "object_add_sailing_yacht": return try await handleObjectAddSailingYacht(arguments)
            case "object_add_harbor_pier": return try await handleObjectAddHarborPier(arguments)

            // V4.7 Scene Health Audit, One-Click Auto-Light & Art-Deco Metropolis (126 Native MCP Tools!)
            case "scene_health_audit": return try await handleSceneHealthAudit(arguments)
            case "scene_auto_light": return try await handleSceneAutoLight(arguments)
            case "object_add_art_deco_skyscraper": return try await handleObjectAddArtDecoSkyscraper(arguments)
            case "object_add_retro_rocket": return try await handleObjectAddRetroRocket(arguments)

            // V4.8 Alpine Railway Heritage Generators (128 Native MCP Tools!)
            case "object_add_steam_locomotive": return try await handleObjectAddSteamLocomotive(arguments)
            case "object_add_stone_viaduct": return try await handleObjectAddStoneViaduct(arguments)

            // V4.9 Ancient Monumental Architecture Generators (130 Native MCP Tools Milestone!)
            case "object_add_pyramid": return try await handleObjectAddPyramid(arguments)
            case "object_add_obelisk": return try await handleObjectAddObelisk(arguments)

            // V5.0 Grand Aviation & Palace Atelier Generators (132 Native MCP Tools!)
            case "object_add_hot_air_balloon": return try await handleObjectAddHotAirBalloon(arguments)
            case "object_add_chandelier": return try await handleObjectAddChandelier(arguments)

            // V5.1 Palace & Grand Library Architectural Generators (134 Native MCP Tools!)
            case "object_add_bookshelf": return try await handleObjectAddBookshelf(arguments)
            case "object_add_fireplace": return try await handleObjectAddFireplace(arguments)

            // V5.2 Deep-Sea & Abyssal Exploration Generators (136 Native MCP Tools!)
            case "object_add_submersible": return try await handleObjectAddSubmersible(arguments)
            case "object_add_coral_reef": return try await handleObjectAddCoralReef(arguments)

            // V5.3 Mastercraft Armory, Scholarly Atelier & 1-Click AI Director Tools (140 Native MCP Tools Milestone!)
            case "object_add_katana": return try await handleObjectAddKatana(arguments)
            case "object_add_antique_globe": return try await handleObjectAddAntiqueGlobe(arguments)
            case "render_turntable_mp4": return try await handleRenderTurntableMP4(arguments)
            case "scene_palette_harmonize": return try await handleScenePaletteHarmonize(arguments)

            // V5.4 Orbital Aerospace & Lunar Exploration Generators (142 Native MCP Tools!)
            case "object_add_satellite": return try await handleObjectAddSatellite(arguments)
            case "object_add_lunar_rover": return try await handleObjectAddLunarRover(arguments)

            // V5.5 Victorian Heritage & Grand Transit Generators (144 Native MCP Tools!)
            case "object_add_clock_tower": return try await handleObjectAddClockTower(arguments)
            case "object_add_streetcar": return try await handleObjectAddStreetcar(arguments)

            // V5.6 Golden-Age Aviation & Art-Nouveau Atelier Generators (146 Native MCP Tools!)
            case "object_add_biplane": return try await handleObjectAddBiplane(arguments)
            case "object_add_tiffany_lamp": return try await handleObjectAddTiffanyLamp(arguments)

            // V5.7 Grand Symphony, Celestial Observatory & Studio Director Tools (150 NATIVE MCP TOOLS MILESTONE!)
            case "object_add_concert_harp": return try await handleObjectAddConcertHarp(arguments)
            case "object_add_observatory_dome": return try await handleObjectAddObservatoryDome(arguments)
            case "camera_create_orbit_ring": return try await handleCameraCreateOrbitRing(arguments)
            case "scene_export_showcase_bundle": return try await handleSceneExportShowcaseBundle(arguments)

            // V5.8 Maritime Fantasy & Steampunk Fleet Generators (152 Native MCP Tools!)
            case "object_add_airship": return try await handleObjectAddAirship(arguments)
            case "object_add_galleon": return try await handleObjectAddGalleon(arguments)

            // V5.9 Cathedral Heritage, Stained-Glass Caustics & Smart Studio Tools (156 Native MCP Tools!)
            case "object_add_pipe_organ": return try await handleObjectAddPipeOrgan(arguments)
            case "object_add_rose_window": return try await handleObjectAddRoseWindow(arguments)
            case "scene_auto_place_on_ground": return try await handleSceneAutoPlaceOnGround(arguments)
            case "render_pathtraced_contact_sheet": return try await handleRenderPathTracedContactSheet(arguments)

            // V6.0 Grand Milestone: 160 Native MCP Tools — Royal Pavilion, Moon Bridge, Studio Cyclorama & Material QA Audit!
            case "object_add_gazebo": return try await handleObjectAddGazebo(arguments)
            case "object_add_pagoda_bridge": return try await handleObjectAddPagodaBridge(arguments)
            case "scene_create_studio_backdrop": return try await handleSceneCreateStudioBackdrop(arguments)
            case "scene_audit_materials": return await handleSceneAuditMaterials()

            // V6.1 Ancient Civilizations, Self-Illuminated Volcanic Magma & Vintage Acoustics (162 Native MCP Tools!)
            case "object_add_mayan_pyramid": return try await handleObjectAddMayanPyramid(arguments)
            case "object_add_gramophone": return try await handleObjectAddGramophone(arguments)

            // V6.2 Jazz Age, Café Atelier & Cyber Neon Shaders (164 Native MCP Tools!)
            case "object_add_jukebox": return try await handleObjectAddJukebox(arguments)
            case "object_add_espresso_machine": return try await handleObjectAddEspressoMachine(arguments)

            // V6.3 Cyberpunk Metropolis, 25th Built-In 3D Shader & Radial/Mirror Layout Tools (168 Native MCP Tools!)
            case "object_add_hover_bike": return try await handleObjectAddHoverBike(arguments)
            case "object_add_cyber_kiosk": return try await handleObjectAddCyberKiosk(arguments)
            case "scene_duplicate_radial": return try await handleSceneDuplicateRadial(arguments)
            case "scene_mirror_object": return try await handleSceneMirrorObject(arguments)

            // V6.4 170+ Native MCP Tools Milestone: Planetary Frontier, 10 HDRI Domes & Shaders #26-#27 (172 Native MCP Tools!)
            case "object_add_mars_habitat": return try await handleObjectAddMarsHabitat(arguments)
            case "object_add_mech_walker": return try await handleObjectAddMechWalker(arguments)
            case "scene_align_to_grid": return try await handleSceneAlignToGrid(arguments)
            case "scene_create_rim_backdrop_lights": return try await handleSceneCreateRimBackdropLights(arguments)

            // V6.5 30 Built-In 3D Shaders Milestone & Nordic Forest Fantasy (176 Native MCP Tools!)
            case "object_add_viking_longship": return try await handleObjectAddVikingLongship(arguments)
            case "object_add_nordic_hall": return try await handleObjectAddNordicHall(arguments)
            case "scene_scatter_circle": return try await handleSceneScatterCircle(arguments)
            case "camera_create_dolly_zoom_clip": return try await handleCameraCreateDollyZoomClip(arguments)

            // V6.6 180 Native MCP Tools Milestone: Mythic Relics, Carousel, Kintsugi & Arcane Runes (180 Native MCP Tools!)
            case "object_add_celestial_astrolabe": return try await handleObjectAddCelestialAstrolabe(arguments)
            case "object_add_victorian_carousel": return try await handleObjectAddVictorianCarousel(arguments)
            case "scene_replace_object_materials": return try await handleSceneReplaceObjectMaterials(arguments)
            case "scene_create_showcase_pedestal": return try await handleSceneCreateShowcasePedestal(arguments)

            // V6.7 Mediterranean Heritage, Baroque Coachwork & 1-Click Studio Look Director (184 Native MCP Tools!)
            case "object_add_mediterranean_villa": return try await handleObjectAddMediterraneanVilla(arguments)
            case "object_add_baroque_carriage": return try await handleObjectAddBaroqueCarriage(arguments)
            case "scene_clone_object_grid": return try await handleSceneCloneObjectGrid(arguments)
            case "scene_apply_studio_look": return try await handleSceneApplyStudioLook(arguments)

            // V6.8 Mythic Atlantis, Guardian Dragon, 3x Voronoi Bump Speedup & 36-Shader Suite (188 Native MCP Tools!)
            case "object_add_atlantis_temple": return try await handleObjectAddAtlantisTemple(arguments)
            case "object_add_guardian_dragon": return try await handleObjectAddGuardianDragon(arguments)
            case "material_list_patterns": return handleMaterialListPatterns()
            case "scene_export_glb_and_usdz": return try await handleSceneExportGLBAndUSDZ(arguments)

            // V6.9 Golden Age Transport, Swiss Alpine Chalet, Scale Normalizer & 38-Shader Suite (192 Native MCP Tools!)
            case "object_add_vintage_motorcycle": return try await handleObjectAddVintageMotorcycle(arguments)
            case "object_add_swiss_chalet": return try await handleObjectAddSwissChalet(arguments)
            case "scene_normalize_scale": return try await handleSceneNormalizeScale(arguments)
            case "scene_rename_objects_batch": return try await handleSceneRenameObjectsBatch(arguments)

            // V7.0 GRAND MILESTONE: 200 Native MCP Tools · 40 Built-In 3D Metal Shaders · 12 Procedural HDRI Domes!
            case "object_add_taj_mahal": return try await handleObjectAddTajMahal(arguments)
            case "object_add_suspension_bridge": return try await handleObjectAddSuspensionBridge(arguments)
            case "object_add_imperial_gate": return try await handleObjectAddImperialGate(arguments)
            case "object_add_royal_crown": return try await handleObjectAddRoyalCrown(arguments)
            case "scene_summary_stats": return await handleSceneSummaryStats()
            case "scene_focus_camera_on_object": return try await handleSceneFocusCameraOnObject(arguments)
            case "scene_create_reflection_pool": return try await handleSceneCreateReflectionPool(arguments)
            case "scene_v7_grand_showcase_audit": return await handleSceneV7GrandShowcaseAudit()

            // V7.1 Monumental Engineering, Linear Duplication, Batch Visibility & 42-Shader Suite (204 Native MCP Tools!)
            case "object_add_dutch_windmill": return try await handleObjectAddDutchWindmill(arguments)
            case "object_add_crystal_fountain": return try await handleObjectAddCrystalFountain(arguments)
            case "scene_duplicate_along_line": return try await handleSceneDuplicateAlongLine(arguments)
            case "scene_batch_set_visibility": return try await handleSceneBatchSetVisibility(arguments)

            // V7.2 Pastoral & Roman Wonders, Symmetric Boulevard Builder, Render Mode Comparator & 44-Shader / 14-HDRI Suite (208 Native MCP Tools!)
            case "object_add_tulip_bed": return try await handleObjectAddTulipBed(arguments)
            case "object_add_roman_aqueduct": return try await handleObjectAddRomanAqueduct(arguments)
            case "scene_create_boulevard": return try await handleSceneCreateBoulevard(arguments)
            case "scene_compare_render_modes": return try await handleSceneCompareRenderModes(arguments)

            // V7.3 Cyber Metropolis Transit, Holo Billboard Tower, Transform Randomizer, Procedural Neon Skyline & 46-Shader Suite (212 Native MCP Tools!)
            case "object_add_cyber_monorail": return try await handleObjectAddCyberMonorail(arguments)
            case "object_add_holo_billboard_tower": return try await handleObjectAddHoloBillboardTower(arguments)
            case "scene_randomize_transforms": return try await handleSceneRandomizeTransforms(arguments)
            case "scene_create_neon_skyline": return try await handleSceneCreateNeonSkyline(arguments)

            // V7.4 Venetian Gothic Heritage, Bounds-Exact Row Aligner, Canal Corridor Builder & 48-Shader Suite (216 Native MCP Tools!)
            case "object_add_venetian_palazzo": return try await handleObjectAddVenetianPalazzo(arguments)
            case "object_add_bell_campanile": return try await handleObjectAddBellCampanile(arguments)
            case "scene_align_objects_row": return try await handleSceneAlignObjectsRow(arguments)
            case "scene_create_canal_corridor": return try await handleSceneCreateCanalCorridor(arguments)

            // V7.5 GRAND MILESTONE: 220 Native MCP Tools · 50 Built-In 3D Metal Shaders · 14 Procedural HDRI Domes!
            case "object_add_eiffel_tower": return try await handleObjectAddEiffelTower(arguments)
            case "object_add_astral_portal": return try await handleObjectAddAstralPortal(arguments)
            case "scene_auto_compose_hero_shot": return try await handleSceneAutoComposeHeroShot(arguments)
            case "scene_export_all_formats": return try await handleSceneExportAllFormats(arguments)

            // V7.6 Andean Inca Sanctuary, Suspension Rope Bridge, Stepped Terraces, Material Usage Auditor & 52-Shader / 16-HDRI Suite (224 Native MCP Tools!)
            case "object_add_inca_sun_temple": return try await handleObjectAddIncaSunTemple(arguments)
            case "object_add_rope_bridge": return try await handleObjectAddRopeBridge(arguments)
            case "scene_create_terrace_steps": return try await handleSceneCreateTerraceSteps(arguments)
            case "scene_inspect_material_usage": return await handleSceneInspectMaterialUsage()

            // V7.7 Petra Nabataean Wonders, Caravan Tent, Orphan Material Purger, Siq Canyon Builder & 54-Shader Suite (228 Native MCP Tools!)
            case "object_add_petra_treasury": return try await handleObjectAddPetraTreasury(arguments)
            case "object_add_caravan_tent": return try await handleObjectAddCaravanTent(arguments)
            case "scene_purge_unused_materials": return try await handleScenePurgeUnusedMaterials()
            case "scene_create_canyon_corridor": return try await handleSceneCreateCanyonCorridor(arguments)

            // V7.8 Kyoto Zen Garden Teahouse, Sakura Cherry Tree, Stepping-Stone Path, Global Light Scaler & 56-Shader Suite (232 Native MCP Tools!)
            case "object_add_japanese_teahouse": return try await handleObjectAddJapaneseTeahouse(arguments)
            case "object_add_sakura_tree": return try await handleObjectAddSakuraTree(arguments)
            case "scene_create_stepping_stone_path": return try await handleSceneCreateSteppingStonePath(arguments)
            case "scene_set_all_lights_intensity_scale": return try await handleSceneSetAllLightsIntensityScale(arguments)

            // V7.9 Bavarian Alpine Fairytale Castle, Snowy Conifer Pine, Organic Pine Forest Generator, Camera Storyboard JSON Export & 58-Shader Suite (236 Native MCP Tools!)
            case "object_add_fairytale_castle": return try await handleObjectAddFairytaleCastle(arguments)
            case "object_add_snowy_pine": return try await handleObjectAddSnowyPine(arguments)
            case "scene_create_pine_forest": return try await handleSceneCreatePineForest(arguments)
            case "scene_export_camera_presets_json": return try await handleSceneExportCameraPresetsJSON(arguments)

            // V8.0 GRAND MILESTONE: Roman Colosseum, Floating Crystal Citadel, Sky Islands, V8 Milestone Report, 18 HDRI Domes & 60 3D Shaders (240 Native MCP Tools!)
            case "object_add_colosseum_arena": return try await handleObjectAddColosseumArena(arguments)
            case "object_add_floating_citadel": return try await handleObjectAddFloatingCitadel(arguments)
            case "scene_create_floating_islands": return try await handleSceneCreateFloatingIslands(arguments)
            case "scene_v8_milestone_report": return await handleSceneV8MilestoneReport()

            // V8.1 Parallel 14-Core HDRI Synthesis, Roman Triumphal Arch, Overwater Bungalow, Lagoon Resort Pier, Lighting Contrast QA & 62-Shader Suite (244 Native MCP Tools!)
            case "object_add_triumphal_arch": return try await handleObjectAddTriumphalArch(arguments)
            case "object_add_overwater_bungalow": return try await handleObjectAddOverwaterBungalow(arguments)
            case "scene_create_lagoon_resort_pier": return try await handleSceneCreateLagoonResortPier(arguments)
            case "scene_analyze_lighting_contrast": return await handleSceneAnalyzeLightingContrast()

            // V8.3 Silk Road Palace, Bioluminescent Canopy Flora, Catenary Lantern Garlands, Turntable Orbit Manifest, 64 Shaders & 20 HDRI Domes (248 Native MCP Tools!)
            case "object_add_oriental_palace": return try await handleObjectAddOrientalPalace(arguments)
            case "object_add_fantasy_mushroom_tree": return try await handleObjectAddFantasyMushroomTree(arguments)
            case "scene_create_lantern_garland": return try await handleSceneCreateLanternGarland(arguments)
            case "scene_export_turntable_frames_manifest": return try await handleSceneExportTurntableFramesManifest(arguments)

            // V8.4 250+ NATIVE MCP TOOLS GRAND MILESTONE (252 Native MCP Tools · 66 3D Shaders · 20 HDRI Domes!)
            case "object_add_himalayan_stupa": return try await handleObjectAddHimalayanStupa(arguments)
            case "object_add_alpine_cable_car": return try await handleObjectAddAlpineCableCar(arguments)
            case "scene_create_prayer_flag_canopy": return try await handleSceneCreatePrayerFlagCanopy(arguments)
            case "scene_export_studio_portfolio_html": return try await handleSceneExportStudioPortfolioHTML(arguments)

            // V8.5 256 NATIVE MCP TOOLS MILESTONE (2^8 Tools · 68 3D Shaders · 3-Mode Studio Previewer!)
            case "object_add_victorian_conservatory": return try await handleObjectAddVictorianConservatory(arguments)
            case "object_add_deep_sea_jellyfish": return try await handleObjectAddDeepSeaJellyfish(arguments)
            case "scene_create_hanging_botanical_planters": return try await handleSceneCreateHangingBotanicalPlanters(arguments)
            case "scene_export_lookboard_contact_sheet": return try await handleSceneExportLookboardContactSheet(arguments)

            // V9.1 Blender Parity Edit-Mode & Proportional Editing (263 Native MCP Tools!)
            case "mesh_poke_faces": return try await handleMeshPokeFaces(arguments)
            case "mesh_shrink_fatten": return try await handleMeshShrinkFatten(arguments)
            case "mesh_smooth_vertices": return try await handleMeshSmoothVertices(arguments)
            case "mesh_to_sphere": return try await handleMeshToSphere(arguments)
            case "mesh_symmetrize": return try await handleMeshSymmetrize(arguments)
            case "mesh_subdivide_faces": return try await handleMeshSubdivideFaces(arguments)
            case "mesh_proportional_transform": return try await handleMeshProportionalTransform(arguments)

            // V9.2 Blender Parity Animation Constraints & F-Curves (268 Native MCP Tools!)
            case "constraint_add": return try await handleConstraintAdd(arguments)
            case "constraint_list": return try await handleConstraintList(arguments)
            case "constraint_remove": return try await handleConstraintRemove(arguments)
            case "fcurve_apply_easing": return try await handleFCurveApplyEasing(arguments)
            case "fcurve_set_extrapolation": return try await handleFCurveSetExtrapolation(arguments)

            default:
                return .error(
                    code: "UNKNOWN_TOOL",
                    message: "Unknown tool '\(name)'.",
                    suggestedAction: "Call tools/list to inspect all available MacPoly MCP tools."
                )
            }
        } catch let err as MCPToolError {
            return .error(
                code: err.code,
                message: err.message,
                suggestedAction: err.suggestedAction,
                diagnostics: err.diagnostics
            )
        } catch let err as ExchangeError {
            switch err {
            case .unapprovedLosses(let codes, let report):
                let sorted = codes.map(\.rawValue).sorted()
                return .error(
                    code: "UNAPPROVED_EXCHANGE_LOSS",
                    message: err.localizedDescription,
                    suggestedAction: "Re-run with allowLoss: \(sorted) (or [\"all\"]) to approve expected conversion losses.",
                    diagnostics: report.warnings + report.errors
                )
            case .blocked(let report):
                return .error(
                    code: "EXCHANGE_BLOCKED",
                    message: err.localizedDescription,
                    suggestedAction: "Run scene_validate to inspect and resolve blocking scene errors before exporting.",
                    diagnostics: report.errors
                )
            default:
                return .error(code: "EXCHANGE_ERROR", message: err.localizedDescription)
            }
        } catch let err as PolyCoreError {
            if case .geometryFailure(_, let msg, let diags) = err {
                return .error(
                    code: "GEOMETRY_ERROR",
                    message: msg,
                    suggestedAction: "Inspect mesh topology with mesh_inspect and verify selection or parameter bounds.",
                    diagnostics: diags
                )
            }
            return .error(
                code: "POLYCORE_ERROR",
                message: err.localizedDescription,
                suggestedAction: "Run scene_inspect or scene_history to verify current scene state."
            )
        } catch let err as StorageError {
            return .error(
                code: "STORAGE_ERROR",
                message: err.localizedDescription,
                suggestedAction: "Verify the file path permissions and ensure no missing/corrupt resources block saving."
            )
        } catch let err as PolyMetalError {
            return .error(
                code: "RENDER_ERROR",
                message: err.localizedDescription,
                suggestedAction: "Verify render dimensions (16...4096), sample count (1 or 4), and Metal GPU availability."
            )
        } catch {
            return .error(
                code: "INTERNAL_ERROR",
                message: error.localizedDescription,
                suggestedAction: "Check tool parameters and inspect the scene state with scene_inspect."
            )
        }
    }

    // MARK: - 1-9: Document & History Handlers

    private func handleSceneNew(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let template = (args["template"]?.stringValue ?? "default").lowercased()
        let name = args["name"]?.stringValue ?? "Untitled"
        let snapshot: DocumentSnapshot
        switch template {
        case "default":
            snapshot = DocumentSnapshot.makeDefault(name: name)
        case "empty":
            snapshot = DocumentSnapshot.makeEmpty(name: name)
        default:
            throw MCPToolError(
                code: "INVALID_TEMPLATE",
                message: "Unknown scene template '\(template)'.",
                suggestedAction: "Use template 'default' or 'empty'."
            )
        }
        await host.replaceDocument(snapshot: snapshot, selection: snapshot.defaultInitialSelection, fileURL: nil)
        return .json(.object([
            "template": .string(template),
            "name": .string(snapshot.name),
            "documentID": .string(snapshot.documentID.uuidString),
            "objectCount": .int(Int64(snapshot.objects.count)),
            "semanticHash": .string(snapshot.semanticHash())
        ]))
    }

    private func handleSceneOpen(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let path = try requireString("path", in: args)
        let url = resolvePathURL(path)
        let loaded = try PackageReader().read(at: url)
        await host.replaceDocument(snapshot: loaded.snapshot, selection: loaded.snapshot.defaultInitialSelection, fileURL: url)
        return .json(.object([
            "path": .string(url.path),
            "name": .string(loaded.snapshot.name),
            "documentID": .string(loaded.snapshot.documentID.uuidString),
            "generation": .int(Int64(loaded.snapshot.generation)),
            "objectCount": .int(Int64(loaded.snapshot.objects.count)),
            "wasMigrated": .bool(loaded.wasMigrated),
            "requiresRepair": .bool(loaded.requiresRepair),
            "semanticHash": .string(loaded.snapshot.semanticHash()),
            "diagnostics": .array(loaded.diagnostics.map(JSONValue.from))
        ]))
    }

    private func handleSceneSave(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let saveCopy = args["saveCopy"]?.boolValue ?? false
        let existingURL = await host.readFileURL()
        let destinationURL: URL
        if let pathStr = args["path"]?.stringValue, !pathStr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            destinationURL = resolvePathURL(pathStr)
        } else if let existingURL {
            destinationURL = existingURL
        } else {
            throw MCPToolError(
                code: "MISSING_SAVE_PATH",
                message: "No destination path specified and the current document has never been saved.",
                suggestedAction: "Provide a 'path' ending in .macpoly."
            )
        }

        let options = PackageWriteOptions(
            isSaveCopy: saveCopy,
            includeSavedAtTimestamp: true
        )
        let result = try PackageWriter().write(snapshot: snapshot, to: destinationURL, options: options)

        if !saveCopy, let inMemHost = host as? InMemoryMCPDocumentHost {
            await inMemHost.markSaved(revision: result.writtenRevision, newGeneration: result.generation, fileURL: destinationURL)
        }

        return .json(.object([
            "path": .string(result.url.path),
            "documentID": .string(result.documentID.uuidString),
            "generation": .int(Int64(result.generation)),
            "writtenRevision": .int(Int64(result.writtenRevision)),
            "saveCopy": .bool(saveCopy),
            "inventoryCount": .int(Int64(result.manifest.inventory.count))
        ]))
    }

    func buildSceneInspectJSON() async -> JSONValue {
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let fileURL = await host.readFileURL()
        let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport, selection: selection)

        let orderedIDs = snapshot.objectOrder.filter { snapshot.objects[$0] != nil }
        let objectsJSON: [JSONValue] = orderedIDs.compactMap { oid in
            guard let obj = snapshot.objects[oid] else { return nil }
            var dict: [String: JSONValue] = [
                "id": .string(obj.id.uuidString),
                "name": .string(obj.name),
                "collectionID": .string(obj.collectionID.uuidString),
                "parentID": obj.parentID.map { .string($0.uuidString) } ?? .null,
                "translation": .from(obj.transform.translation),
                "rotationDegrees": .from(obj.transform.rotation.toEulerXYZDegrees()),
                "scale": .from(obj.transform.scale),
                "viewportVisible": .bool(obj.viewportVisible),
                "renderVisible": .bool(obj.renderVisible),
                "locked": .bool(obj.locked)
            ]
            switch obj.kind {
            case .empty:
                dict["kind"] = .string("empty")
            case .mesh(let m):
                dict["kind"] = .string("mesh")
                dict["meshID"] = .string(m.meshID.uuidString)
                if let mesh = snapshot.meshes[m.meshID] {
                    dict["vertexCount"] = .int(Int64(mesh.vertexCount))
                    dict["edgeCount"] = .int(Int64(mesh.edgeCount))
                    dict["faceCount"] = .int(Int64(mesh.faceCount))
                }
                dict["materialSlots"] = .array(m.materialSlots.map { matID in
                    if let matID {
                        return .object([
                            "id": .string(matID.uuidString),
                            "name": .string(snapshot.materials[matID]?.name ?? "Missing")
                        ])
                    }
                    return .null
                })
                dict["modifiers"] = .array(m.modifiers.map { mod in
                    .object([
                        "id": .string(mod.id.uuidString),
                        "name": .string(mod.name),
                        "enabled": .bool(mod.enabled),
                        "kind": .string(mod.kind.defaultName.lowercased())
                    ])
                })
                if let binding = m.skinBinding {
                    dict["skinBinding"] = .object([
                        "skeletonID": .string(binding.skeletonID.uuidString),
                        "skeletonName": .string(snapshot.skeletons[binding.skeletonID]?.name ?? "Missing"),
                        "useDualQuaternion": .bool(binding.useDualQuaternion),
                        "weightedVertexCount": .int(Int64(binding.vertexWeights.count))
                    ])
                }
                if !m.shapeKeys.isEmpty {
                    dict["shapeKeys"] = .array(m.shapeKeys.map { sk in
                        .object([
                            "id": .string(sk.id.uuidString),
                            "name": .string(sk.name),
                            "weight": .double(sk.weight),
                            "deltaCount": .int(Int64(sk.vertexDeltas.count))
                        ])
                    })
                }
            case .camera(let cam):
                dict["kind"] = .string("camera")
                switch cam.projection {
                case .perspective(let fl):
                    dict["projection"] = .string("perspective")
                    dict["focalLengthMM"] = .double(fl)
                case .orthographic(let w):
                    dict["projection"] = .string("orthographic")
                    dict["orthographicWidth"] = .double(w)
                }
                dict["nearClip"] = .double(cam.nearClip)
                dict["farClip"] = .double(cam.farClip)
            case .light(let l):
                dict["kind"] = .string("light")
                switch l.kind {
                case .directional: dict["lightKind"] = .string("directional")
                case .point: dict["lightKind"] = .string("point")
                case .spot(let inner, let outer):
                    dict["lightKind"] = .string("spot")
                    dict["innerConeDegrees"] = .double(inner)
                    dict["outerConeDegrees"] = .double(outer)
                case .area(let width, let height):
                    dict["lightKind"] = .string("area")
                    dict["areaWidth"] = .double(width)
                    dict["areaHeight"] = .double(height)
                }
                dict["color"] = .from(l.color)
                dict["intensity"] = .double(l.intensity)
                dict["castsShadows"] = .bool(l.castsShadows)
            }
            return .object(dict)
        }

        let materialsJSON: [JSONValue] = snapshot.materials.keys.sorted().compactMap { matID in
            guard let mat = snapshot.materials[matID] else { return nil }
            return .object([
                "id": .string(mat.id.uuidString),
                "name": .string(mat.name),
                "baseColor": .from(mat.baseColorFactor),
                "metallic": .double(mat.metallicFactor),
                "roughness": .double(mat.roughnessFactor),
                "clearcoat": .double(mat.clearcoatFactor),
                "clearcoatRoughness": .double(mat.clearcoatRoughness),
                "transmission": .double(mat.transmissionFactor),
                "ior": .double(mat.ior),
                "dispersion": .double(mat.dispersion),
                "iridescence": .double(mat.iridescenceFactor),
                "iridescenceThicknessNM": .double(mat.iridescenceThicknessNM),
                "surfacePattern": .string(mat.surfacePattern.rawValue),
                "patternScale": .double(mat.patternScale),
                "subsurface": .double(mat.subsurfaceFactor),
                "subsurfaceColor": .from(mat.subsurfaceColor),
                "emissive": .from(mat.emissiveFactor)
            ])
        }

        let clipsJSON: [JSONValue] = snapshot.clips.keys.sorted().compactMap { cid in
            guard let clip = snapshot.clips[cid] else { return nil }
            return .object([
                "id": .string(clip.id.uuidString),
                "name": .string(clip.name),
                "fps": .int(Int64(clip.fps)),
                "startFrame": .int(Int64(clip.startFrame)),
                "endFrame": .int(Int64(clip.endFrame)),
                "terminalKeyFrame": clip.terminalKeyFrame.map { .int(Int64($0)) } ?? .null,
                "trackCount": .int(Int64(clip.tracks.count))
            ])
        }

        let camerasJSON = orderedIDs.compactMap { oid -> JSONValue? in
            guard let obj = snapshot.objects[oid], case .camera(let cam) = obj.kind else { return nil }
            return .object([
                "id": .string(oid.uuidString),
                "name": .string(obj.name),
                "isActive": .bool(snapshot.renderSettings.activeCameraID == oid),
                "position": .from(obj.transform.translation),
                "projection": .string({
                    switch cam.projection {
                    case .perspective: return "perspective"
                    case .orthographic: return "orthographic"
                    }
                }())
            ])
        }

        let lightsJSON = orderedIDs.compactMap { oid -> JSONValue? in
            guard let obj = snapshot.objects[oid], case .light(let l) = obj.kind else { return nil }
            return .object([
                "id": .string(oid.uuidString),
                "name": .string(obj.name),
                "intensity": .double(l.intensity),
                "color": .from(l.color),
                "castsShadows": .bool(l.castsShadows)
            ])
        }

        let skeletonsJSON: [JSONValue] = snapshot.skeletons.keys.sorted().compactMap { sid in
            guard let skel = snapshot.skeletons[sid] else { return nil }
            return .object([
                "id": .string(skel.id.uuidString),
                "name": .string(skel.name),
                "jointCount": .int(Int64(skel.joints.count)),
                "joints": .array(skel.joints.map { j in
                    .object([
                        "id": .string(j.id.uuidString),
                        "name": .string(j.name),
                        "parentJointID": j.parentJointID.map { .string($0.uuidString) } ?? .null,
                        "boneLength": .double(j.boneLength)
                    ])
                }),
                "ikConstraintCount": .int(Int64(skel.ikConstraints.count))
            ])
        }

        return .object([
            "name": .string(snapshot.name),
            "documentID": .string(snapshot.documentID.uuidString),
            "revision": .int(Int64(snapshot.revision)),
            "generation": .int(Int64(snapshot.generation)),
            "fileURL": fileURL.map { .string($0.path) } ?? .null,
            "displayUnit": .string(snapshot.displayUnit.rawValue),
            "semanticHash": .string(snapshot.semanticHash()),
            "counts": .object([
                "objects": .int(Int64(snapshot.objects.count)),
                "meshes": .int(Int64(snapshot.meshes.count)),
                "materials": .int(Int64(snapshot.materials.count)),
                "images": .int(Int64(snapshot.images.count)),
                "clips": .int(Int64(snapshot.clips.count)),
                "skeletons": .int(Int64(snapshot.skeletons.count)),
                "collections": .int(Int64(snapshot.collections.count)),
                "visibleTriangles": .int(Int64(packet.stats.visibleTriangleCount))
            ]),
            "bounds": .from(packet.sceneBounds),
            "objects": .array(objectsJSON),
            "materials": .array(materialsJSON),
            "clips": .array(clipsJSON),
            "skeletons": .array(skeletonsJSON),
            "cameras": .array(camerasJSON),
            "lights": .array(lightsJSON),
            "environment": .object([
                "preset": .string(snapshot.environment.preset.rawValue),
                "backgroundColor": .from(snapshot.environment.backgroundColor),
                "exposureStops": .double(snapshot.environment.exposureStops),
                "ambientIntensity": .double(snapshot.environment.ambientIntensity),
                "hdriRotationDegrees": .double(snapshot.environment.hdriRotationDegrees),
                "hdriBackgroundBlur": .double(snapshot.environment.hdriBackgroundBlur),
                "hdriVisibleInBackground": .bool(snapshot.environment.hdriVisibleInBackground)
            ]),
            "renderSettings": .object([
                "width": .int(Int64(snapshot.renderSettings.width)),
                "height": .int(Int64(snapshot.renderSettings.height)),
                "samplesPerPixel": .int(Int64(snapshot.renderSettings.samplesPerPixel)),
                "transparentBackground": .bool(snapshot.renderSettings.transparentBackground),
                "activeCameraID": snapshot.renderSettings.activeCameraID.map { .string($0.uuidString) } ?? .null,
                "activeClipID": snapshot.renderSettings.activeClipID.map { .string($0.uuidString) } ?? .null
            ]),
            "selection": .object([
                "mode": .string(selection.mode.rawValue),
                "domain": .string(selection.domain.rawValue),
                "activeObjectID": selection.activeObjectID.map { .string($0.uuidString) } ?? .null,
                "selectedObjectIDs": .array(selection.selectedObjectIDs.map { .string($0.uuidString) }),
                "selectedFaceCount": .int(Int64(selection.selectedFaceIDs.count)),
                "selectedEdgeCount": .int(Int64(selection.selectedEdgeIDs.count)),
                "selectedVertexCount": .int(Int64(selection.selectedVertexIDs.count))
            ])
        ])
    }

    private func handleSceneInspect() async -> MCPToolCallResult {
        .json(await buildSceneInspectJSON())
    }

    func buildSceneValidateJSON() async -> JSONValue {
        let snapshot = await host.readSnapshot()
        var diagnostics: [DiagnosticItem] = snapshot.repairIssues

        // Validate every base mesh
        for mid in snapshot.meshes.keys.sorted() {
            guard let mesh = snapshot.meshes[mid] else { continue }
            let val = mesh.validate()
            diagnostics.append(contentsOf: val.diagnostics)
            if case .success(let report) = mesh.inspect() {
                if !report.nonManifoldEdges.isEmpty {
                    diagnostics.append(DiagnosticItem(
                        code: "MESH_NON_MANIFOLD",
                        severity: .warning,
                        message: "Mesh '\(snapshot.meshNames[mid] ?? mid.uuidString)' has \(report.nonManifoldEdges.count) non-manifold edge(s).",
                        targetEntity: mid.uuidString
                    ))
                }
                if !report.degenerateFaces.isEmpty {
                    diagnostics.append(DiagnosticItem(
                        code: "MESH_DEGENERATE_FACES",
                        severity: .warning,
                        message: "Mesh '\(snapshot.meshNames[mid] ?? mid.uuidString)' has \(report.degenerateFaces.count) degenerate face(s).",
                        targetEntity: mid.uuidString
                    ))
                }
            }
        }

        // Full-quality scene evaluation catches modifier failures, missing meshes, missing/corrupt textures
        let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full)
        diagnostics.append(contentsOf: packet.diagnostics)

        // Animation clip validation
        for cid in snapshot.clips.keys.sorted() {
            if let clip = snapshot.clips[cid] {
                diagnostics.append(contentsOf: AnimationEvaluator.validateClip(clip))
            }
        }

        let errorCount = diagnostics.filter { $0.severity == .error }.count
        let warningCount = diagnostics.filter { $0.severity == .warning }.count

        return .object([
            "isValid": .bool(errorCount == 0 && !packet.hasBlockingErrors),
            "errorCount": .int(Int64(errorCount)),
            "warningCount": .int(Int64(warningCount)),
            "semanticHash": .string(snapshot.semanticHash()),
            "diagnostics": .array(diagnostics.map(JSONValue.from))
        ])
    }

    private func handleSceneValidate() async -> MCPToolCallResult {
        .json(await buildSceneValidateJSON())
    }

    private func handleSceneDiff(_ args: [String: JSONValue]) async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let currentHash = snapshot.semanticHash()
        let baselineHash = args["baselineHash"]?.stringValue

        let currentNames = snapshot.objectOrder.compactMap { snapshot.objects[$0]?.name }
        let currentSummaries: [JSONValue] = snapshot.objectOrder.compactMap { oid in
            guard let obj = snapshot.objects[oid] else { return nil }
            var meshHash: JSONValue = .null
            if case .mesh(let m) = obj.kind, let mesh = snapshot.meshes[m.meshID] {
                meshHash = .string(mesh.contentHashHex)
            }
            return .object([
                "id": .string(oid.uuidString),
                "name": .string(obj.name),
                "translation": .from(obj.transform.translation),
                "meshHash": meshHash
            ])
        }

        var result: [String: JSONValue] = [
            "currentHash": .string(currentHash),
            "baselineHash": baselineHash.map { .string($0) } ?? .null,
            "changed": baselineHash.map { .bool($0 != currentHash) } ?? .bool(true),
            "objectCount": .int(Int64(snapshot.objects.count)),
            "objects": .array(currentSummaries)
        ]

        if let baselineArr = args["baselineObjects"]?.arrayValue {
            let baselineSet = Set(baselineArr.compactMap(\.stringValue))
            let currentSet = Set(currentNames)
            let added = currentSet.subtracting(baselineSet).sorted()
            let removed = baselineSet.subtracting(currentSet).sorted()
            let unchanged = currentSet.intersection(baselineSet).sorted()
            result["addedObjects"] = .array(added.map { .string($0) })
            result["removedObjects"] = .array(removed.map { .string($0) })
            result["unchangedObjects"] = .array(unchanged.map { .string($0) })
        }

        return .json(.object(result))
    }

    private func handleSceneUndo() async throws -> MCPToolCallResult {
        let (snapshot, _) = try await host.undo()
        let summary = await host.readHistorySummary()
        return .json(.object([
            "revision": .int(Int64(snapshot.revision)),
            "semanticHash": .string(snapshot.semanticHash()),
            "history": historySummaryJSON(summary)
        ]))
    }

    private func handleSceneRedo() async throws -> MCPToolCallResult {
        let (snapshot, _) = try await host.redo()
        let summary = await host.readHistorySummary()
        return .json(.object([
            "revision": .int(Int64(snapshot.revision)),
            "semanticHash": .string(snapshot.semanticHash()),
            "history": historySummaryJSON(summary)
        ]))
    }

    private func handleSceneHistory() async -> MCPToolCallResult {
        let summary = await host.readHistorySummary()
        return .json(historySummaryJSON(summary))
    }

    // MARK: - 10-20: Objects & Hierarchy Handlers

    private func handleObjectAddPrimitive(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let kindStr = try requireString("kind", in: args)
        let primitiveKind = try parsePrimitiveKind(kindStr, args: args)
        let transform = try parseTransform(from: args)
        let name = args["name"]?.stringValue
        var materialID: MaterialID? = nil
        if let matIdentifier = args["material"]?.stringValue {
            materialID = try resolveMaterial(matIdentifier, in: snapshot).id
        }

        let newObjectID = ObjectID()
        let newMeshID = MeshID()
        let (nextSnap, _, diags) = try await host.applyCommand(
            .addPrimitive(
                name: name,
                kind: primitiveKind,
                transform: transform,
                collectionID: nil,
                materialID: materialID,
                objectID: newObjectID,
                meshID: newMeshID
            ),
            label: nil
        )

        let createdObj = nextSnap.objects[newObjectID]
        let createdMesh = nextSnap.meshes[newMeshID]
        return .json(.object([
            "objectID": .string(newObjectID.uuidString),
            "meshID": .string(newMeshID.uuidString),
            "name": .string(createdObj?.name ?? primitiveKind.defaultName),
            "vertexCount": .int(Int64(createdMesh?.vertexCount ?? 0)),
            "edgeCount": .int(Int64(createdMesh?.edgeCount ?? 0)),
            "faceCount": .int(Int64(createdMesh?.faceCount ?? 0)),
            "bounds": .from(createdMesh?.bounds ?? .empty),
            "diagnostics": .array(diags.map(JSONValue.from))
        ]))
    }

    private func handleObjectAddCamera(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let position = args["position"]?.vec3Value ?? SIMD3<Double>(4.0, 3.0, 6.0)
        let target = args["target"]?.vec3Value ?? .zero
        let nearClip = args["nearClip"]?.doubleValue ?? 0.05
        let farClip = args["farClip"]?.doubleValue ?? 1000.0
        let setActive = args["setActive"]?.boolValue ?? true

        let projection: CameraProjection
        if let orthoW = args["orthographicWidth"]?.doubleValue {
            projection = .orthographic(width: orthoW)
        } else {
            let fl = args["focalLengthMM"]?.doubleValue ?? 36.0
            projection = .perspective(focalLengthMM: fl)
        }

        let camTransform = CameraMath.cameraWorldTransform(eye: position, target: target)
        let camID = ObjectID()
        let camName = args["name"]?.stringValue ?? makeUniqueName(base: "Camera", in: snapshot)
        let camObj = SceneObject(
            id: camID,
            name: camName,
            collectionID: snapshot.rootCollectionID,
            parentID: nil,
            childOrder: snapshot.objectOrder.count,
            transform: camTransform,
            kind: .camera(CameraData(
                projection: projection,
                nearClip: nearClip,
                farClip: farClip,
                showSafeFrame: true,
                lockedToView: false
            ))
        )

        _ = try await host.applyCommand(.addObject(object: camObj), label: "Add Camera")
        if setActive {
            _ = try await host.applyCommand(.setActiveCamera(camID), label: "Set Active Camera")
        }

        return .json(.object([
            "objectID": .string(camID.uuidString),
            "name": .string(camName),
            "position": .from(position),
            "target": .from(target),
            "isActive": .bool(setActive)
        ]))
    }

    private func handleObjectAddLight(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let kindStr = (args["kind"]?.stringValue ?? "directional").lowercased()
        let position = args["position"]?.vec3Value ?? SIMD3<Double>(4.0, 6.0, 4.0)
        let target = args["target"]?.vec3Value ?? .zero
        let color = args["color"]?.vec3Value ?? SIMD3<Double>(1.0, 1.0, 1.0)
        let range = args["range"]?.doubleValue

        let lightKind: LightKind
        let defaultIntensity: Double
        let defaultShadows: Bool
        switch kindStr {
        case "directional":
            lightKind = .directional
            defaultIntensity = 5.0
            defaultShadows = true
        case "point":
            lightKind = .point
            defaultIntensity = 50.0
            defaultShadows = false
        case "spot":
            let inner = args["innerConeDegrees"]?.doubleValue ?? 20.0
            let outer = args["outerConeDegrees"]?.doubleValue ?? 35.0
            lightKind = .spot(innerConeDegrees: inner, outerConeDegrees: outer)
            defaultIntensity = 80.0
            defaultShadows = false
        case "area":
            let w = max(0.05, args["width"]?.doubleValue ?? 2.0)
            let h = max(0.05, args["height"]?.doubleValue ?? 1.5)
            lightKind = .area(width: w, height: h)
            defaultIntensity = 18.0
            defaultShadows = true
        default:
            throw MCPToolError(code: "INVALID_LIGHT_KIND", message: "Unsupported light kind '\(kindStr)'.", suggestedAction: "Use 'directional', 'point', 'spot', or 'area'.")
        }

        let intensity = args["intensity"]?.doubleValue ?? defaultIntensity
        let castsShadows = args["castsShadows"]?.boolValue ?? defaultShadows
        let lightTransform = CameraMath.cameraWorldTransform(eye: position, target: target)
        let lightID = ObjectID()
        let lightName = args["name"]?.stringValue ?? makeUniqueName(base: "Light", in: snapshot)
        let lightObj = SceneObject(
            id: lightID,
            name: lightName,
            collectionID: snapshot.rootCollectionID,
            parentID: nil,
            childOrder: snapshot.objectOrder.count,
            transform: lightTransform,
            kind: .light(LightData(
                kind: lightKind,
                color: color,
                intensity: intensity,
                range: range,
                castsShadows: castsShadows
            ))
        )

        _ = try await host.applyCommand(.addObject(object: lightObj), label: "Add Light")
        return .json(.object([
            "objectID": .string(lightID.uuidString),
            "name": .string(lightName),
            "kind": .string(kindStr),
            "position": .from(position),
            "intensity": .double(intensity),
            "castsShadows": .bool(castsShadows)
        ]))
    }

    private func handleObjectAddEmpty(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let emptyID = ObjectID()
        let emptyName = args["name"]?.stringValue ?? makeUniqueName(base: "Empty", in: snapshot)
        let emptyObj = SceneObject(
            id: emptyID,
            name: emptyName,
            collectionID: snapshot.rootCollectionID,
            parentID: nil,
            childOrder: snapshot.objectOrder.count,
            transform: transform,
            kind: .empty
        )
        _ = try await host.applyCommand(.addObject(object: emptyObj), label: "Add Empty")
        return .json(.object([
            "objectID": .string(emptyID.uuidString),
            "name": .string(emptyName),
            "translation": .from(transform.translation)
        ]))
    }

    private func handleObjectTransform(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let relative = args["relative"]?.boolValue ?? false

        var nextTransform = obj.transform
        if let t = args["translation"]?.vec3Value {
            nextTransform.translation = relative ? (nextTransform.translation + t) : t
        }
        if let rotDeg = args["rotationDegrees"]?.vec3Value {
            let q = Quatd.fromEulerXYZDegrees(rotDeg)
            nextTransform.rotation = relative ? (q * nextTransform.rotation).normalized() ?? q : q
        }
        if let sVal = args["scale"] {
            let s = try parseScaleVec3(sVal)
            nextTransform.scale = relative ? (nextTransform.scale * s) : s
        }

        let (nextSnap, _, _) = try await host.applyCommand(.setTransform(objectID: obj.id, transform: nextTransform), label: nil)
        let updated = nextSnap.objects[obj.id]?.transform ?? nextTransform
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "translation": .from(updated.translation),
            "rotationDegrees": .from(updated.rotation.toEulerXYZDegrees()),
            "scale": .from(updated.scale)
        ]))
    }

    private func handleObjectDuplicate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let linked = args["linked"]?.boolValue ?? false
        let offset = args["offset"]?.vec3Value ?? .zero

        let (afterDup, dupSelection, _) = try await host.applyCommand(
            .duplicateObjects(objectIDs: [obj.id], linked: linked, offset: offset),
            label: nil
        )
        guard let newID = dupSelection.activeObjectID ?? dupSelection.selectedObjectIDs.last else {
            throw MCPToolError(code: "DUPLICATE_FAILED", message: "Duplicate did not produce a new object.")
        }
        var finalSnap = afterDup
        if let newName = args["newName"]?.stringValue, !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let (renamedSnap, _, _) = try await host.applyCommand(.renameObject(objectID: newID, newName: newName), label: nil)
            finalSnap = renamedSnap
        }
        let created = finalSnap.objects[newID]
        return .json(.object([
            "objectID": .string(newID.uuidString),
            "name": .string(created?.name ?? ""),
            "linked": .bool(linked),
            "translation": .from(created?.transform.translation ?? .zero)
        ]))
    }

    private func handleObjectReparent(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let preserveWorld = args["preserveWorld"]?.boolValue ?? true
        let newParentID: ObjectID?
        if let parentVal = args["parent"], !parentVal.isNull {
            guard let parentStr = parentVal.stringValue else {
                throw MCPToolError(code: "INVALID_PARENT", message: "'parent' must be an object name/UUID or null.")
            }
            newParentID = try resolveObject(parentStr, in: snapshot).id
        } else {
            newParentID = nil
        }

        _ = try await host.applyCommand(
            .reparentObject(objectID: obj.id, newParentID: newParentID, preserveWorld: preserveWorld),
            label: nil
        )
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "parentID": newParentID.map { .string($0.uuidString) } ?? .null,
            "preserveWorld": .bool(preserveWorld)
        ]))
    }

    private func handleObjectDelete(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let keepChildren = args["keepChildren"]?.boolValue ?? false
        let (nextSnap, _, _) = try await host.applyCommand(.deleteObjects(objectIDs: [obj.id], keepChildren: keepChildren), label: nil)
        return .json(.object([
            "deletedObjectID": .string(obj.id.uuidString),
            "deletedName": .string(obj.name),
            "remainingObjectCount": .int(Int64(nextSnap.objects.count))
        ]))
    }

    private func handleObjectRename(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let newName = try requireString("newName", in: args)
        _ = try await host.applyCommand(.renameObject(objectID: obj.id, newName: newName), label: nil)
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "oldName": .string(obj.name),
            "newName": .string(newName)
        ]))
    }

    private func handleObjectMakeUnique(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let (nextSnap, _, _) = try await host.applyCommand(.makeMeshUnique(objectID: obj.id), label: nil)
        let newMeshID = nextSnap.objects[obj.id]?.kind.meshData?.meshID
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "newMeshID": newMeshID.map { .string($0.uuidString) } ?? .null
        ]))
    }

    private func handleObjectApplyTransform(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let rotation = args["rotation"]?.boolValue ?? true
        let scale = args["scale"]?.boolValue ?? true
        let (nextSnap, _, diags) = try await host.applyCommand(
            .applyObjectTransform(objectID: obj.id, rotation: rotation, scale: scale, makeUniqueIfShared: true),
            label: nil
        )
        let updated = nextSnap.objects[obj.id]
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "rotationDegrees": .from(updated?.transform.rotation.toEulerXYZDegrees() ?? .zero),
            "scale": .from(updated?.transform.scale ?? SIMD3<Double>(1, 1, 1)),
            "diagnostics": .array(diags.map(JSONValue.from))
        ]))
    }

    // MARK: - 21-27: Mesh & Topology Editing Handlers

    private func handleMeshSelectFaces(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let direction = try requireString("direction", in: args)
        let tolerance = args["angleToleranceDegrees"]?.doubleValue ?? 35.0
        let matched = try selectFacesByDirection(mesh: mesh, direction: direction, angleToleranceDegrees: tolerance)

        var sel = await host.readSelection()
        sel.mode = .edit
        sel.domain = .face
        sel.selectedObjectIDs = [obj.id]
        sel.activeObjectID = obj.id
        sel.clearComponentSelection()
        sel.selectedFaceIDs = Set(matched)
        sel.activeElementID = matched.first
        await host.setSelection(sel)

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "direction": .string(direction),
            "count": .int(Int64(matched.count)),
            "faceIDs": .array(matched.map { .int(Int64($0)) })
        ]))
    }

    private func handleMeshExtrude(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let distance = try requireDouble("distance", in: args)
        let customDir = args["customDirection"]?.vec3Value
        let faceIDs = try resolveTargetFaces(args: args, objectID: obj.id, mesh: mesh, selection: selection)

        let editResult = try mesh.extrudeRegion(faceIDs: faceIDs, distance: distance, customDirection: customDir).get()
        var nextSelection = selection
        nextSelection.mode = .edit
        nextSelection.domain = .face
        nextSelection.selectedObjectIDs = [obj.id]
        nextSelection.activeObjectID = obj.id
        nextSelection.clearComponentSelection()
        nextSelection.selectedFaceIDs = Set(editResult.remap.selectedResult)
        nextSelection.activeElementID = editResult.remap.selectedResult.first

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: editResult.mesh, label: "Extrude Faces", newSelection: nextSelection),
            label: "Extrude Faces"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "meshID": .string(meshID.uuidString),
            "extrudedInputFaceCount": .int(Int64(faceIDs.count)),
            "distance": .double(distance),
            "vertexCount": .int(Int64(editResult.mesh.vertexCount)),
            "edgeCount": .int(Int64(editResult.mesh.edgeCount)),
            "faceCount": .int(Int64(editResult.mesh.faceCount)),
            "selectedResultFaceIDs": .array(editResult.remap.selectedResult.map { .int(Int64($0)) }),
            "bounds": .from(editResult.mesh.bounds)
        ]))
    }

    private func handleMeshInset(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let thickness = try requireDouble("thickness", in: args)
        let depth = args["depth"]?.doubleValue ?? 0.0
        let faceIDs = try resolveTargetFaces(args: args, objectID: obj.id, mesh: mesh, selection: selection)

        let editResult = try mesh.insetFaces(faceIDs: faceIDs, thickness: thickness, depth: depth).get()
        var nextSelection = selection
        nextSelection.mode = .edit
        nextSelection.domain = .face
        nextSelection.selectedObjectIDs = [obj.id]
        nextSelection.activeObjectID = obj.id
        nextSelection.clearComponentSelection()
        nextSelection.selectedFaceIDs = Set(editResult.remap.selectedResult)
        nextSelection.activeElementID = editResult.remap.selectedResult.first

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: editResult.mesh, label: "Inset Faces", newSelection: nextSelection),
            label: "Inset Faces"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "meshID": .string(meshID.uuidString),
            "insetInputFaceCount": .int(Int64(faceIDs.count)),
            "thickness": .double(thickness),
            "depth": .double(depth),
            "vertexCount": .int(Int64(editResult.mesh.vertexCount)),
            "edgeCount": .int(Int64(editResult.mesh.edgeCount)),
            "faceCount": .int(Int64(editResult.mesh.faceCount)),
            "selectedResultFaceIDs": .array(editResult.remap.selectedResult.map { .int(Int64($0)) })
        ]))
    }

    private func handleMeshBevel(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let width = try requireDouble("width", in: args)
        let segments = max(1, args["segments"]?.intValue ?? 1)

        let edgeIDs: [UInt64]
        if let explicit = args["edgeIDs"]?.arrayValue {
            edgeIDs = explicit.compactMap(\.uint64Value)
        } else if let dir = args["faceDirection"]?.stringValue {
            if dir.lowercased() == "all" {
                edgeIDs = mesh.edges.map(\.id)
            } else {
                let tol = args["angleToleranceDegrees"]?.doubleValue ?? 35.0
                let faces = try selectFacesByDirection(mesh: mesh, direction: dir, angleToleranceDegrees: tol)
                edgeIDs = try mesh.convertSelection(from: .face, ids: faces, to: .edge).get()
            }
        } else if selection.activeObjectID == obj.id && !selection.selectedEdgeIDs.isEmpty {
            edgeIDs = Array(selection.selectedEdgeIDs).sorted()
        } else {
            edgeIDs = mesh.edges.map(\.id)
        }

        guard !edgeIDs.isEmpty else {
            throw MCPToolError(code: "NO_EDGES_SELECTED", message: "No edges matched for bevel.", suggestedAction: "Pass edgeIDs or faceDirection (e.g. '+Y' or 'all').")
        }

        let editResult = try mesh.bevelEdges(edgeIDs: edgeIDs, width: width, segments: UInt32(segments)).get()
        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: editResult.mesh, label: "Bevel Edges"),
            label: "Bevel Edges"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "beveledEdgeCount": .int(Int64(edgeIDs.count)),
            "width": .double(width),
            "segments": .int(Int64(segments)),
            "maxFeasibleWidth": .double(editResult.remap.maxFeasibleWidth),
            "vertexCount": .int(Int64(editResult.mesh.vertexCount)),
            "edgeCount": .int(Int64(editResult.mesh.edgeCount)),
            "faceCount": .int(Int64(editResult.mesh.faceCount))
        ]))
    }

    private func handleMeshLoopCut(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let selection = await host.readSelection()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let cuts = max(1, args["cuts"]?.intValue ?? 1)
        let slide = args["slide"]?.doubleValue ?? 0.0

        let startEdgeID: UInt64
        if let explicit = args["edgeID"]?.uint64Value {
            startEdgeID = explicit
        } else if selection.activeObjectID == obj.id, let activeEdge = selection.selectedEdgeIDs.first {
            startEdgeID = activeEdge
        } else if let firstEdge = mesh.edges.first?.id {
            startEdgeID = firstEdge
        } else {
            throw MCPToolError(code: "NO_EDGES", message: "Mesh '\(obj.name)' has no edges to loop cut.")
        }

        let editResult = try mesh.loopCut(startEdgeID: startEdgeID, cutCount: UInt32(cuts), slide: slide).get()
        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: editResult.mesh, label: "Loop Cut"),
            label: "Loop Cut"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "startEdgeID": .int(Int64(startEdgeID)),
            "cuts": .int(Int64(cuts)),
            "slide": .double(slide),
            "vertexCount": .int(Int64(editResult.mesh.vertexCount)),
            "edgeCount": .int(Int64(editResult.mesh.edgeCount)),
            "faceCount": .int(Int64(editResult.mesh.faceCount))
        ]))
    }

    private func handleMeshSculptStroke(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let rawBrush = try requireString("brush", in: args)
        let brush: SculptBrushKind
        if let exact = SculptBrushKind(rawValue: rawBrush) {
            brush = exact
        } else {
            switch rawBrush.lowercased().replacingOccurrences(of: "_", with: "") {
            case "draw": brush = .draw
            case "smooth": brush = .smooth
            case "grab": brush = .grab
            case "inflate": brush = .inflate
            case "mask": brush = .mask
            case "crease": brush = .crease
            case "pinch": brush = .pinch
            case "claystrips", "clay": brush = .clayStrips
            case "flatten", "scrape": brush = .flatten
            default:
                throw MCPToolError(code: "INVALID_BRUSH", message: "Unsupported sculpt brush '\(rawBrush)'.", suggestedAction: "Use draw, smooth, grab, inflate, mask, crease, pinch, clayStrips, or flatten.")
            }
        }
        guard let rawPoints = args["points"]?.arrayValue, !rawPoints.isEmpty else {
            throw MCPToolError(code: "MISSING_POINTS", message: "mesh_sculpt_stroke requires a non-empty 'points' array of [x,y,z] coordinates.")
        }
        let worldPoints: [SIMD3<Double>] = try rawPoints.map { val in
            guard let v = val.vec3Value else {
                throw MCPToolError(code: "INVALID_POINT", message: "Each sculpt stroke point must be a [x,y,z] array of numbers.")
            }
            return v
        }

        let radius = args["radius"]?.doubleValue ?? 0.5
        let strength = args["strength"]?.doubleValue ?? 0.5
        let symmetryX = args["symmetryX"]?.boolValue ?? false
        let invert = args["invert"]?.boolValue ?? false
        let autoTriangulate = args["autoTriangulate"]?.boolValue ?? true

        var workingMesh = baseMesh
        let needsTriangulate = workingMesh.faces.contains { $0.cornerCount != 3 }
        var didTriangulate = false
        if needsTriangulate {
            if autoTriangulate {
                workingMesh = try workingMesh.commitTriangulate().get().mesh
                didTriangulate = true
            } else {
                throw MCPToolError(
                    code: "SCULPT_REQUIRES_TRIANGLES",
                    message: "Mesh '\(obj.name)' contains non-triangle faces and autoTriangulate is false.",
                    suggestedAction: "Set autoTriangulate: true to automatically triangulate before sculpting."
                )
            }
        }

        let worldMat = snapshot.worldMatrix(objectID: obj.id)
        let invWorld = worldMat.inverse
        let localPoints = worldPoints.map { invWorld.transformPoint($0) }
        let center = workingMesh.bounds.center
        let normals: [SIMD3<Double>] = localPoints.map { pt in
            (pt - center).normalized() ?? SIMD3<Double>(0, 1, 0)
        }
        let pressures = [Double](repeating: 1.0, count: localPoints.count)

        let session = try workingMesh.beginSculptSession().get()
        _ = try session.stroke(
            brush: brush,
            points: localPoints,
            normals: normals,
            pressures: pressures,
            radius: radius,
            strength: strength,
            symmetryX: symmetryX,
            frontFaceOnly: false,
            viewDirection: SIMD3<Double>(0, 0, -1),
            invert: invert
        ).get()
        let finished = try session.finish().get()

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: finished.mesh, label: "Sculpt \(brush.rawValue.capitalized)"),
            label: "Sculpt"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "brush": .string(brush.rawValue),
            "pointCount": .int(Int64(localPoints.count)),
            "autoTriangulated": .bool(didTriangulate),
            "vertexCount": .int(Int64(finished.mesh.vertexCount)),
            "faceCount": .int(Int64(finished.mesh.faceCount)),
            "bounds": .from(finished.mesh.bounds)
        ]))
    }

    private func handleMeshInspect(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let report = try mesh.inspect().get()
        let validation = mesh.validate()
        let triCount = ModifierStackEvaluator.derivedTriangleCount(of: mesh)

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "contentHash": .string(mesh.contentHashHex),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "edgeCount": .int(Int64(mesh.edgeCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "triangleCount": .int(Int64(triCount)),
            "bounds": .from(report.bounds),
            "signedVolume": .double(report.signedVolume),
            "surfaceArea": .double(report.surfaceArea),
            "isWatertight": .bool(report.isWatertight),
            "isValid": .bool(report.isValid && validation.isValid),
            "issues": .object([
                "boundaryEdgeCount": .int(Int64(report.boundaryEdges.count)),
                "degenerateFaceCount": .int(Int64(report.degenerateFaces.count)),
                "nonManifoldEdgeCount": .int(Int64(report.nonManifoldEdges.count)),
                "intersectingFaceCount": .int(Int64(report.intersectingFaces.count)),
                "unmappedCornerCount": .int(Int64(report.unmappedCorners.count)),
                "diagnostics": .array(validation.diagnostics.map(JSONValue.from))
            ])
        ]))
    }

    // MARK: - 28-30: Modifiers Handlers

    private func handleModifierAdd(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let kindStr = try requireString("kind", in: args).lowercased()
        let enabled = args["enabled"]?.boolValue ?? true
        let customName = args["name"]?.stringValue

        let modKind: ModifierKind
        switch kindStr {
        case "mirror":
            let axis = parseAxis(args["axis"]?.stringValue ?? "x")
            let weldCenter = args["weldCenter"]?.boolValue ?? true
            let weldTolerance = args["weldTolerance"]?.doubleValue ?? 0.001
            let bisect = args["bisect"]?.boolValue ?? true
            modKind = .mirror(axis: axis, weldCenter: weldCenter, weldTolerance: weldTolerance, bisect: bisect)
        case "array":
            let count = args["count"]?.intValue ?? 3
            let offset = args["offset"]?.vec3Value ?? SIMD3<Double>(2.5, 0, 0)
            let rotDeg = args["rotationDegrees"]?.vec3Value ?? .zero
            let scale = args["scale"]?.vec3Value ?? SIMD3<Double>(1, 1, 1)
            modKind = .array(count: count, offset: offset, rotationDegrees: rotDeg, scale: scale)
        case "bevel":
            let width = args["width"]?.doubleValue ?? 0.05
            let segments = max(1, args["segments"]?.intValue ?? 2)
            let filterStr = (args["filter"]?.stringValue ?? "angle").lowercased()
            let filter = BevelFilter(rawValue: filterStr) ?? .angle
            let angle = args["angleDegrees"]?.doubleValue ?? 30.0
            modKind = .bevel(width: width, segments: segments, filter: filter, angleDegrees: angle)
        case "solidify":
            let thickness = args["thickness"]?.doubleValue ?? 0.05
            let offset = args["solidifyOffset"]?.doubleValue ?? args["offset"]?.doubleValue ?? 0.0
            let createRim = args["createRim"]?.boolValue ?? true
            modKind = .solidify(thickness: thickness, offset: offset, createRim: createRim)
        case "subdivide":
            let levels = max(1, min(3, args["levels"]?.intValue ?? 1))
            let vpLevels = args["viewportLevels"]?.intValue
            let preserve = args["preserveBoundaries"]?.boolValue ?? true
            modKind = .subdivide(levels: levels, viewportLevels: vpLevels, preserveBoundaries: preserve)
        case "simpledeform", "simple_deform", "twist", "bend", "taper":
            let modeStr = (args["deformMode"]?.stringValue ?? (kindStr == "twist" || kindStr == "bend" || kindStr == "taper" ? kindStr : "twist")).lowercased()
            let mode = SimpleDeformMode(rawValue: modeStr) ?? .twist
            let axis = parseAxis(args["axis"]?.stringValue ?? "y")
            let angleDeg = args["angleDegrees"]?.doubleValue ?? (mode == .taper ? 0.0 : 90.0)
            let factor = args["factor"]?.doubleValue ?? (mode == .taper ? -0.45 : 0.0)
            modKind = .simpleDeform(mode: mode, axis: axis, angleDegrees: angleDeg, factor: factor)
        case "displace":
            let strength = args["strength"]?.doubleValue ?? 0.12
            let scale = args["noiseScale"]?.doubleValue ?? args["scale"]?.doubleValue ?? 2.5
            let octaves = max(1, min(8, args["octaves"]?.intValue ?? 4))
            let seed = UInt32(max(0, args["seed"]?.intValue ?? 421))
            modKind = .displace(strength: strength, scale: scale, octaves: octaves, seed: seed)
        case "boolean":
            let opStr = (args["booleanOp"]?.stringValue ?? args["operation"]?.stringValue ?? "difference").lowercased()
            let op = BooleanOperation.fromSchemaName(opStr) ?? .difference
            var targetID: ObjectID? = nil
            if let tName = args["targetObject"]?.stringValue ?? args["target"]?.stringValue {
                let (tObj, _, _) = try resolveMeshObject(tName, in: snapshot)
                targetID = tObj.id
            }
            modKind = .boolean(operation: op, targetObjectID: targetID)
        case "remesh":
            let voxelSize = max(0.005, min(5.0, args["voxelSize"]?.doubleValue ?? 0.08))
            let maxRes = max(16, min(192, args["maxResolution"]?.intValue ?? 96))
            modKind = .remesh(voxelSize: voxelSize, maxResolution: maxRes)
        case "decimate":
            let ratio = max(0.02, min(1.0, args["ratio"]?.doubleValue ?? 0.5))
            let preserve = args["preserveBoundaries"]?.boolValue ?? true
            modKind = .decimate(ratio: ratio, preserveBoundaries: preserve)
        case "smooth":
            let factor = max(0.0, min(1.0, args["factor"]?.doubleValue ?? 0.5))
            let iterations = max(1, min(50, args["iterations"]?.intValue ?? 3))
            modKind = .smooth(factor: factor, iterations: iterations)
        case "wireframe":
            let thickness = max(0.002, min(2.0, args["thickness"]?.doubleValue ?? 0.05))
            let replaceOriginal = args["replaceOriginal"]?.boolValue ?? true
            modKind = .wireframe(thickness: thickness, replaceOriginal: replaceOriginal)
        case "screw":
            let angleDeg = args["angleDegrees"]?.doubleValue ?? 360.0
            let steps = max(3, min(128, args["steps"]?.intValue ?? 24))
            let screwOffset = args["screwOffset"]?.doubleValue ?? 0.0
            let axis = parseAxis(args["axis"]?.stringValue ?? "y")
            modKind = .screw(angleDegrees: angleDeg, steps: steps, screwOffset: screwOffset, axis: axis)
        default:
            throw MCPToolError(
                code: "INVALID_MODIFIER_KIND",
                message: "Unknown modifier kind '\(kindStr)'.",
                suggestedAction: "Use mirror, array, bevel, solidify, subdivide, simpleDeform, displace, boolean, remesh, decimate, smooth, wireframe, or screw."
            )
        }

        let spec = ModifierSpec(name: customName, enabled: enabled, kind: modKind)
        _ = try await host.applyCommand(.addModifier(objectID: obj.id, modifier: spec, index: nil), label: nil)

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "modifierID": .string(spec.id.uuidString),
            "name": .string(spec.name),
            "kind": .string(kindStr),
            "enabled": .bool(spec.enabled)
        ]))
    }

    private func handleModifierRemove(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let mod = try resolveModifier(args: args, on: obj, defaultToLast: false)
        _ = try await host.applyCommand(.removeModifier(objectID: obj.id, modifierID: mod.id), label: nil)
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "removedModifierID": .string(mod.id.uuidString),
            "removedModifierName": .string(mod.name)
        ]))
    }

    private func handleModifierApplyThrough(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard case .mesh(let mData) = obj.kind else {
            throw MCPToolError(code: "NOT_A_MESH", message: "Object '\(obj.name)' is not a mesh.")
        }
        let targetMod = try resolveModifier(args: args, on: obj, defaultToLast: true)
        // Build live ModifierSceneContext for cross-object Boolean modifiers
        func computeWorld(_ oid: ObjectID) -> simd_double4x4 {
            var chain: [SceneObject] = []
            var cur: ObjectID? = oid
            var depth = 0
            while let c = cur, let o = snapshot.objects[c], depth < 64 {
                chain.append(o); cur = o.parentID; depth += 1
            }
            var m = matrix_identity_double4x4
            for o in chain.reversed() { m = m * o.transform.matrix }
            return m
        }
        var targets: [ObjectID: ModifierTargetMeshInfo] = [:]
        for mod in mData.modifiers where mod.enabled {
            if case .boolean(_, let tid) = mod.kind, let tid, tid != obj.id,
               let tObj = snapshot.objects[tid],
               case .mesh(let tData) = tObj.kind,
               let tMesh = snapshot.meshes[tData.meshID] {
                targets[tid] = ModifierTargetMeshInfo(mesh: tMesh, worldMatrix: computeWorld(tid), meshHash: tMesh.contentHashHex)
            }
        }
        let sceneCtx = targets.isEmpty ? nil : ModifierSceneContext(hostWorldMatrix: computeWorld(obj.id), targets: targets)
        let applied = try ModifierStackEvaluator.applyThrough(
            modifierID: targetMod.id,
            in: mData.modifiers,
            baseMesh: baseMesh,
            quality: .full,
            sceneContext: sceneCtx
        )
        let (nextSnap, _, _) = try await host.applyCommand(
            .applyModifiersThrough(objectID: obj.id, modifierID: targetMod.id, evaluatedMesh: applied.mesh),
            label: nil
        )
        let remaining = nextSnap.objects[obj.id]?.kind.meshData?.modifiers.count ?? 0
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "appliedThroughModifier": .string(targetMod.name),
            "appliedCount": .int(Int64(applied.appliedModifierIDs.count)),
            "remainingModifierCount": .int(Int64(remaining)),
            "vertexCount": .int(Int64(applied.mesh.vertexCount)),
            "faceCount": .int(Int64(applied.mesh.faceCount))
        ]))
    }

    // MARK: - 31-35: Surfaces, UVs, Materials & Environment Handlers

    private func handleUVProject(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let method = try requireString("method", in: args).lowercased()
        let axis = parseAxis(args["axis"]?.stringValue ?? "y")
        let scale = args["scale"]?.doubleValue ?? 1.0

        let projected: (mesh: MeshHandle, diagnostics: [DiagnosticItem])
        switch method {
        case "planar":
            projected = try mesh.uvProjectPlanar(faceIDs: nil, axis: axis, scale: scale).get()
        case "box":
            projected = try mesh.uvProjectBox(faceIDs: nil, scale: scale).get()
        case "cylindrical":
            projected = try mesh.uvProjectCylindrical(faceIDs: nil, axis: axis, scale: scale).get()
        default:
            throw MCPToolError(code: "INVALID_UV_METHOD", message: "Unknown UV projection method '\(method)'.", suggestedAction: "Use planar, box, or cylindrical.")
        }

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: projected.mesh, label: "UV Project (\(method))"),
            label: "UV Project"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "method": .string(method),
            "axis": .string(axis.rawValue),
            "scale": .double(scale),
            "diagnostics": .array(projected.diagnostics.map(JSONValue.from))
        ]))
    }

    private func handleUVUnwrapAndPack(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let autoMarkSeams = args["autoMarkSeams"]?.boolValue ?? true
        let textureSize = UInt32(max(64, min(8192, args["textureSize"]?.intValue ?? 2048)))
        let paddingPixels = UInt32(max(0, min(64, args["paddingPixels"]?.intValue ?? 4)))

        var workingMesh = baseMesh
        var markedSeamCount = 0

        if autoMarkSeams {
            let seamFlag = UInt32(PG_EDGE_SEAM.rawValue)
            let hasSeams = workingMesh.edges.contains { ($0.flags & seamFlag) != 0 }
            if !hasSeams {
                let candidateSeams = computeAutoSeamEdgeIDs(for: workingMesh)
                if !candidateSeams.isEmpty {
                    workingMesh = try workingMesh.setEdgeFlags(edgeIDs: candidateSeams, setFlags: seamFlag, clearFlags: 0).get().mesh
                    markedSeamCount = candidateSeams.count
                }
            }
        }

        let unwrappedMesh: MeshHandle
        switch workingMesh.uvUnwrapLSCM(faceIDs: nil) {
        case .success(let res):
            unwrappedMesh = res.mesh
        case .failure(let err):
            if autoMarkSeams {
                // Fallback for closed smooth topologies: mark all edges as chart seams or box-project before pack
                let allEdges = workingMesh.edges.map(\.id)
                let seamFlag = UInt32(PG_EDGE_SEAM.rawValue)
                let withAllSeams = try workingMesh.setEdgeFlags(edgeIDs: allEdges, setFlags: seamFlag, clearFlags: 0).get().mesh
                if case .success(let retryRes) = withAllSeams.uvUnwrapLSCM(faceIDs: nil) {
                    unwrappedMesh = retryRes.mesh
                    markedSeamCount = allEdges.count
                } else {
                    unwrappedMesh = try workingMesh.uvProjectBox(faceIDs: nil, scale: 1.0).get().mesh
                }
            } else {
                throw err
            }
        }

        let packed = try unwrappedMesh.uvPackIslands(textureSize: textureSize, paddingPixels: paddingPixels).get()
        let analysis = try? packed.mesh.uvAnalyze().get()

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: packed.mesh, label: "UV Unwrap & Pack"),
            label: "UV Unwrap & Pack"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "markedSeamCount": .int(Int64(markedSeamCount)),
            "textureSize": .int(Int64(textureSize)),
            "paddingPixels": .int(Int64(paddingPixels)),
            "islandCount": .int(Int64(analysis?.islandCount ?? 0)),
            "coverage": .double(analysis?.coverage ?? 0.0),
            "overlappingFaceCount": .int(Int64(analysis?.overlappingFaces.count ?? 0))
        ]))
    }

    private func handleMaterialCreate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        var mat = MaterialResource(name: "Material")
        if let preset = args["preset"]?.stringValue {
            mat = try makeMaterialPreset(preset)
        }
        if let customName = args["name"]?.stringValue, !customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mat.name = customName
        }
        if let color = args["baseColor"]?.vec4Value {
            mat.baseColorFactor = color
        }
        if let m = args["metallic"]?.doubleValue {
            mat.metallicFactor = min(max(m, 0.0), 1.0)
        }
        if let r = args["roughness"]?.doubleValue {
            mat.roughnessFactor = min(max(r, 0.04), 1.0)
        }
        if let cc = args["clearcoat"]?.doubleValue {
            mat.clearcoatFactor = min(max(cc, 0.0), 1.0)
        }
        if let ccr = args["clearcoatRoughness"]?.doubleValue {
            mat.clearcoatRoughness = min(max(ccr, 0.0), 1.0)
        }
        if let tr = args["transmission"]?.doubleValue {
            mat.transmissionFactor = min(max(tr, 0.0), 1.0)
        }
        if let ior = args["ior"]?.doubleValue {
            mat.ior = max(1.0, ior)
        }
        if let disp = args["dispersion"]?.doubleValue {
            mat.dispersion = min(max(disp, 0.0), 1.0)
        }
        if let irid = args["iridescence"]?.doubleValue {
            mat.iridescenceFactor = min(max(irid, 0.0), 1.0)
        }
        if let iridNM = args["iridescenceThicknessNM"]?.doubleValue {
            mat.iridescenceThicknessNM = min(max(iridNM, 100.0), 1200.0)
        }
        if let patStr = args["surfacePattern"]?.stringValue {
            guard let parsedPat = ProceduralSurfacePattern(rawValue: patStr) else {
                throw MCPToolError(
                    code: "INVALID_SURFACE_PATTERN",
                    message: "Unsupported surfacePattern '\(patStr)'.",
                    suggestedAction: "Use one of: none, marble, woodGrain, checker, brushedMetal, terrazzo, brick, carbonWeave, waterRipples, hammeredMetal, hexMosaic, stainedGlass, damascusSteel, circuitTrace, scales, herringbone, goldFiligree, crackedIce, knittedFabric, cobblestone, moroccanZellige, obsidianLava, aztecCarving, bioluminescentCircuit, artDecoChevron, holographicPrism, crackedEarth, wovenRattan, emeraldMoss, celticKnot, motherOfPearl, porcelainKintsugi, bioluminescentRunes, terracottaRoofTile, bioluminescentCoral, venetianPlaster, starryOpal, quiltedLeather, stainedOakPlanks, cloisonneEnamel, celestialStarfield."
                )
            }
            mat.surfacePattern = parsedPat
        }
        if let patScale = args["patternScale"]?.doubleValue {
            mat.patternScale = min(max(patScale, 0.05), 100.0)
        }
        if let sss = args["subsurface"]?.doubleValue {
            mat.subsurfaceFactor = min(max(sss, 0.0), 1.0)
        }
        if let sssCol = args["subsurfaceColor"]?.vec3Value {
            mat.subsurfaceColor = sssCol
        }
        if let em = args["emissive"]?.vec3Value {
            mat.emissiveFactor = em
        }
        if let ds = args["doubleSided"]?.boolValue {
            mat.doubleSided = ds
        }

        _ = try await host.applyCommand(.createMaterial(material: mat), label: nil)
        return .json(.object([
            "materialID": .string(mat.id.uuidString),
            "name": .string(mat.name),
            "baseColor": .from(mat.baseColorFactor),
            "metallic": .double(mat.metallicFactor),
            "roughness": .double(mat.roughnessFactor),
            "clearcoat": .double(mat.clearcoatFactor),
            "clearcoatRoughness": .double(mat.clearcoatRoughness),
            "transmission": .double(mat.transmissionFactor),
            "ior": .double(mat.ior),
            "dispersion": .double(mat.dispersion),
            "iridescence": .double(mat.iridescenceFactor),
            "iridescenceThicknessNM": .double(mat.iridescenceThicknessNM),
            "surfacePattern": .string(mat.surfacePattern.rawValue),
            "patternScale": .double(mat.patternScale),
            "subsurface": .double(mat.subsurfaceFactor),
            "subsurfaceColor": .from(mat.subsurfaceColor),
            "emissive": .from(mat.emissiveFactor)
        ]))
    }

    private func handleMaterialAssign(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, _) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let slot = max(0, args["slot"]?.intValue ?? 0)
        let matID: MaterialID?
        let matName: String?
        if let matVal = args["material"], !matVal.isNull {
            guard let matStr = matVal.stringValue else {
                throw MCPToolError(code: "INVALID_MATERIAL", message: "'material' must be a material name, UUID, or null.")
            }
            let mat = try resolveMaterial(matStr, in: snapshot)
            matID = mat.id
            matName = mat.name
        } else {
            matID = nil
            matName = nil
        }

        _ = try await host.applyCommand(.assignMaterial(objectID: obj.id, slotIndex: slot, materialID: matID), label: nil)
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "slot": .int(Int64(slot)),
            "materialID": matID.map { .string($0.uuidString) } ?? .null,
            "materialName": matName.map { .string($0) } ?? .null
        ]))
    }

    private func handleEnvironmentSet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var env = snapshot.environment
        if let presetStr = args["preset"]?.stringValue {
            guard let preset = EnvironmentPreset(rawValue: presetStr) else {
                throw MCPToolError(
                    code: "INVALID_ENVIRONMENT_PRESET",
                    message: "Unknown environment preset '\(presetStr)'.",
                    suggestedAction: "Use studio, daylight, keyFillRim, sunset, courtyard, auroraNight, cosmicNebula, marsDustSky, emeraldForest, alpineDawn, imperialTwilight, tropicalLagoon, cyberRainStorm, andeanCloudSea, goldenSaharaDunes, bioluminescentTwilight, sunlitCoralAtoll, snowyMountainPeak, enchantedBiolumForest, or transparent."
                )
            }
            env.preset = preset
        }
        if let bg = args["backgroundColor"]?.vec3Value {
            env.backgroundColor = bg
        }
        if let exp = args["exposureStops"]?.doubleValue {
            env.exposureStops = exp
        }
        if let amb = args["ambientIntensity"]?.doubleValue {
            env.ambientIntensity = amb
        }
        if let rot = args["hdriRotationDegrees"]?.doubleValue {
            env.hdriRotationDegrees = rot
        }
        if let blur = args["hdriBackgroundBlur"]?.doubleValue {
            env.hdriBackgroundBlur = min(max(blur, 0.0), 1.0)
        }
        if let vis = args["hdriVisibleInBackground"]?.boolValue {
            env.hdriVisibleInBackground = vis
        }

        _ = try await host.applyCommand(.updateEnvironment(env), label: nil)
        return .json(.object([
            "preset": .string(env.preset.rawValue),
            "backgroundColor": .from(env.backgroundColor),
            "exposureStops": .double(env.exposureStops),
            "ambientIntensity": .double(env.ambientIntensity),
            "hdriRotationDegrees": .double(env.hdriRotationDegrees),
            "hdriBackgroundBlur": .double(env.hdriBackgroundBlur),
            "hdriVisibleInBackground": .bool(env.hdriVisibleInBackground)
        ]))
    }

    // MARK: - 36-38: Animation Handlers

    private func handleClipCreate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let name = try requireString("name", in: args)
        let fps = args["fps"]?.intValue ?? 24
        let startFrame = args["startFrame"]?.intValue ?? 0
        let endFrame = args["endFrame"]?.intValue ?? 47
        let terminalKeyFrame = args["terminalKeyFrame"]?.intValue

        let clip = AnimationClip(
            name: name,
            fps: fps,
            startFrame: startFrame,
            endFrame: endFrame,
            terminalKeyFrame: terminalKeyFrame
        )
        _ = try await host.applyCommand(.createClip(clip: clip), label: nil)
        return .json(.object([
            "clipID": .string(clip.id.uuidString),
            "name": .string(clip.name),
            "fps": .int(Int64(clip.fps)),
            "startFrame": .int(Int64(clip.startFrame)),
            "endFrame": .int(Int64(clip.endFrame)),
            "terminalKeyFrame": clip.terminalKeyFrame.map { .int(Int64($0)) } ?? .null
        ]))
    }

    private func handleKeyframeInsert(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let clip = try resolveClip(args["clip"]?.stringValue, in: snapshot)
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let channelStr = try requireString("channel", in: args)
        let frame = try requireInt("frame", in: args)
        guard let rawValue = args["value"] else {
            throw MCPToolError(code: "MISSING_VALUE", message: "keyframe_insert requires a 'value' parameter.")
        }
        let interpStr = args["interpolation"]?.stringValue ?? "linear"
        guard let interp = InterpolationMode(rawValue: interpStr) else {
            throw MCPToolError(code: "INVALID_INTERPOLATION", message: "Unknown interpolation '\(interpStr)'.", suggestedAction: "Use step, linear, or cubicHermite.")
        }

        let target: TrackTarget
        let keyValue: KeyframeValue
        switch channelStr {
        case "translation":
            guard let v = rawValue.vec3Value else {
                throw MCPToolError(code: "INVALID_VALUE", message: "translation channel expects [x,y,z].")
            }
            target = .objectTranslation(obj.id)
            keyValue = .vec3(v)
        case "scale":
            let v = try parseScaleVec3(rawValue)
            target = .objectScale(obj.id)
            keyValue = .vec3(v)
        case "rotation":
            let q: Quatd
            if let arr = rawValue.arrayValue, arr.count == 4,
               let x = arr[0].doubleValue, let y = arr[1].doubleValue,
               let z = arr[2].doubleValue, let w = arr[3].doubleValue {
                q = Quatd(x: x, y: y, z: z, w: w).normalized() ?? .identity
            } else if let eulerDeg = rawValue.vec3Value {
                q = Quatd.fromEulerXYZDegrees(eulerDeg)
            } else {
                throw MCPToolError(code: "INVALID_VALUE", message: "rotation channel expects [rx,ry,rz] Euler degrees or [x,y,z,w] quaternion.")
            }
            target = .objectRotation(obj.id)
            keyValue = .quat(q)
        case "lightIntensity":
            guard let s = rawValue.doubleValue else {
                throw MCPToolError(code: "INVALID_VALUE", message: "lightIntensity channel expects a numeric scalar.")
            }
            target = .lightIntensity(obj.id)
            keyValue = .scalar(s)
        case "cameraFocalLength":
            guard let s = rawValue.doubleValue else {
                throw MCPToolError(code: "INVALID_VALUE", message: "cameraFocalLength channel expects a numeric scalar.")
            }
            target = .cameraFocalLength(obj.id)
            keyValue = .scalar(s)
        default:
            throw MCPToolError(code: "INVALID_CHANNEL", message: "Unknown animation channel '\(channelStr)'.", suggestedAction: "Use translation, rotation, scale, lightIntensity, or cameraFocalLength.")
        }

        let tick = TimeClock.frameToTicks(frame: frame, fps: clip.fps)
        let keyframe = Keyframe(tick: tick, value: keyValue, interpolation: interp)
        _ = try await host.applyCommand(
            .insertKeyframe(clipID: clip.id, target: target, keyframe: keyframe, replaceExisting: true),
            label: nil
        )

        return .json(.object([
            "clipID": .string(clip.id.uuidString),
            "objectID": .string(obj.id.uuidString),
            "channel": .string(channelStr),
            "frame": .int(Int64(frame)),
            "tick": .int(tick),
            "interpolation": .string(interp.rawValue),
            "keyframeID": .string(keyframe.id.uuidString)
        ]))
    }

    private func handlePoseEvaluate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let clipID: ClipID?
        if let clipStr = args["clip"]?.stringValue {
            clipID = try resolveClip(clipStr, in: snapshot).id
        } else {
            clipID = snapshot.renderSettings.activeClipID
        }
        let frame = args["frame"]?.intValue ?? 0
        let packet = renderEngine.evaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame, quality: .full)
        let worldMats = AnimationEvaluator.worldMatrices(snapshot: snapshot, pose: packet.evaluatedPose)

        if let objStr = args["object"]?.stringValue {
            let obj = try resolveObject(objStr, in: snapshot)
            let worldMat = worldMats[obj.id] ?? obj.transform.matrix
            let worldPos = SIMD3<Double>(worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z)
            let instanceBounds = packet.instances.first(where: { $0.objectID == obj.id })?.worldBounds ?? .empty
            let flatMatrix: [JSONValue] = [
                worldMat.columns.0.x, worldMat.columns.0.y, worldMat.columns.0.z, worldMat.columns.0.w,
                worldMat.columns.1.x, worldMat.columns.1.y, worldMat.columns.1.z, worldMat.columns.1.w,
                worldMat.columns.2.x, worldMat.columns.2.y, worldMat.columns.2.z, worldMat.columns.2.w,
                worldMat.columns.3.x, worldMat.columns.3.y, worldMat.columns.3.z, worldMat.columns.3.w
            ].map { .double($0) }

            return .json(.object([
                "objectID": .string(obj.id.uuidString),
                "name": .string(obj.name),
                "frame": .int(Int64(frame)),
                "tick": .int(packet.evaluatedTick),
                "worldPosition": .from(worldPos),
                "worldMatrixColumnMajor": .array(flatMatrix),
                "worldBounds": .from(instanceBounds)
            ]))
        }

        let poses: [JSONValue] = snapshot.objectOrder.compactMap { oid in
            guard let obj = snapshot.objects[oid] else { return nil }
            let wm = worldMats[oid] ?? obj.transform.matrix
            let pos = SIMD3<Double>(wm.columns.3.x, wm.columns.3.y, wm.columns.3.z)
            let instBounds = packet.instances.first(where: { $0.objectID == oid })?.worldBounds
            return .object([
                "objectID": .string(oid.uuidString),
                "name": .string(obj.name),
                "worldPosition": .from(pos),
                "worldBounds": instBounds.map(JSONValue.from) ?? .null
            ])
        }

        return .json(.object([
            "frame": .int(Int64(frame)),
            "tick": .int(packet.evaluatedTick),
            "sceneBounds": .from(packet.sceneBounds),
            "objects": .array(poses)
        ]))
    }

    // MARK: - 39-43: Visual Feedback, Rendering & Exchange Handlers

    private func handleRenderFrame(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let width = args["width"]?.intValue ?? 512
        let height = args["height"]?.intValue ?? 512
        let samples = args["samples"]?.intValue ?? 1
        let frame = args["frame"]?.intValue ?? 0
        let transparent = args["transparent"]?.boolValue ?? false
        let includeBase64 = args["includeBase64Image"]?.boolValue ?? true

        let shadingMode = try parseShadingMode(args["shadingMode"]?.stringValue)
        let clipID: ClipID? = try args["clip"]?.stringValue.map { try resolveClip($0, in: snapshot).id }
        let cameraID: ObjectID? = try args["camera"]?.stringValue.map { try resolveObject($0, in: snapshot).id }

        let resolvedEngine: RenderEngineKind
        if let rawEngine = args["engine"]?.stringValue {
            switch rawEngine.lowercased() {
            case "raster":
                resolvedEngine = .raster
            case "pathtracer", "path_tracer", "path-tracer":
                resolvedEngine = .pathTracer
            default:
                throw MCPToolError(
                    code: "INVALID_RENDER_ENGINE",
                    message: "Unknown engine '\(rawEngine)'.",
                    suggestedAction: "Use 'raster' or 'pathtracer'."
                )
            }
        } else if shadingMode == .pathTraced {
            resolvedEngine = .pathTracer
        } else {
            resolvedEngine = .raster
        }

        if resolvedEngine == .pathTracer {
            let spp = args["spp"]?.intValue ?? 32
            guard (1...4096).contains(spp) else {
                throw MCPToolError(
                    code: "INVALID_SPP",
                    message: "Path tracer spp \(spp) must be between 1 and 4096."
                )
            }
            let bounces = args["bounces"]?.intValue ?? 6
            guard (1...16).contains(bounces) else {
                throw MCPToolError(
                    code: "INVALID_BOUNCES",
                    message: "Path tracer bounces \(bounces) must be between 1 and 16."
                )
            }
            let denoise = args["denoise"]?.boolValue ?? true
            let apertureFStop = args["apertureFStop"]?.doubleValue ?? 0.0
            guard apertureFStop.isFinite && apertureFStop >= 0.0 else {
                throw MCPToolError(
                    code: "INVALID_APERTURE_FSTOP",
                    message: "apertureFStop must be finite and >= 0 (0 = sharp pinhole)."
                )
            }
            let focusDistance = args["focusDistance"]?.doubleValue ?? 6.0
            guard focusDistance.isFinite && focusDistance > 0.0 else {
                throw MCPToolError(
                    code: "INVALID_FOCUS_DISTANCE",
                    message: "focusDistance must be finite and > 0 meters."
                )
            }
            let trimmedAOVDir = args["aovDir"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let aovDirPath = (trimmedAOVDir?.isEmpty == false) ? trimmedAOVDir : nil

            let ptSettings = PathTracerSettings(
                samplesPerPixel: spp,
                maxBounces: bounces,
                enableDenoiser: denoise,
                apertureFStop: apertureFStop,
                focusDistance: max(0.05, focusDistance),
                enableAOVExport: aovDirPath != nil
            )

            let output = try renderEngine.renderPathTracedFrame(
                snapshot: snapshot,
                clipID: clipID,
                frame: frame,
                cameraObjectID: cameraID,
                width: width,
                height: height,
                pathTracerSettings: ptSettings,
                transparent: transparent
            )

            var savedPath: String? = nil
            if let outPath = args["outputPath"]?.stringValue, !outPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let outURL = resolvePathURL(outPath)
                try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try output.pngData.write(to: outURL, options: .atomic)
                savedPath = outURL.path
            }

            var aovPathsJSON: [String: JSONValue] = [:]
            if let aovDirPath, let aovs = output.aovs {
                let aovDirURL = resolvePathURL(aovDirPath)
                let written = try PathTracedFrameRenderBackend.writeAOVBundle(aovs, to: aovDirURL)
                for (key, url) in written {
                    aovPathsJSON[key] = .string(url.path)
                }
            }

            var meta: [String: JSONValue] = [
                "engine": .string("pathtracer"),
                "width": .int(Int64(output.width)),
                "height": .int(Int64(output.height)),
                "samples": .int(Int64(output.samplesRendered)),
                "samplesRendered": .int(Int64(output.samplesRendered)),
                "usedHardwareRayTracing": .bool(output.usedHardwareRayTracing),
                "bounces": .int(Int64(ptSettings.maxBounces)),
                "denoise": .bool(ptSettings.enableDenoiser),
                "apertureFStop": .double(ptSettings.apertureFStop),
                "focusDistance": .double(ptSettings.focusDistance),
                "frame": .int(Int64(frame)),
                "shadingMode": .string(ShadingMode.pathTraced.rawValue),
                "transparent": .bool(output.transparent),
                "camera": .string(output.cameraName),
                "renderTimeMs": .double(output.renderTimeMs),
                "byteCount": .int(Int64(output.pngData.count)),
                "visibleTriangles": .int(Int64(output.visibleTriangles)),
                "sceneBounds": .from(output.sceneBounds),
                "aovPaths": .object(aovPathsJSON)
            ]
            if let savedPath {
                meta["outputPath"] = .string(savedPath)
            }

            var extra: [MCPContent] = []
            if includeBase64 {
                extra.append(.image(base64Data: output.pngData.base64EncodedString(), mimeType: "image/png"))
            }
            return .json(.object(meta), extraContent: extra)
        }

        let rasterShading: ShadingMode = (shadingMode == .pathTraced) ? .sceneLit : shadingMode
        let output = try renderEngine.renderFrame(
            snapshot: snapshot,
            clipID: clipID,
            frame: frame,
            cameraObjectID: cameraID,
            width: width,
            height: height,
            samples: samples,
            shadingMode: rasterShading,
            transparent: transparent
        )

        var savedPath: String? = nil
        if let outPath = args["outputPath"]?.stringValue, !outPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let outURL = resolvePathURL(outPath)
            try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.pngData.write(to: outURL, options: .atomic)
            savedPath = outURL.path
        }

        var meta: [String: JSONValue] = [
            "engine": .string("raster"),
            "width": .int(Int64(output.width)),
            "height": .int(Int64(output.height)),
            "samples": .int(Int64(output.samples)),
            "samplesRendered": .int(Int64(output.samples)),
            "usedHardwareRayTracing": .bool(false),
            "frame": .int(Int64(frame)),
            "shadingMode": .string(output.shadingMode.rawValue),
            "transparent": .bool(output.transparent),
            "camera": .string(output.cameraName),
            "renderTimeMs": .double(output.renderTimeMs),
            "byteCount": .int(Int64(output.pngData.count)),
            "visibleTriangles": .int(Int64(output.visibleTriangles)),
            "sceneBounds": .from(output.sceneBounds),
            "aovPaths": .object([:])
        ]
        if let savedPath {
            meta["outputPath"] = .string(savedPath)
        }

        var extra: [MCPContent] = []
        if includeBase64 {
            extra.append(.image(base64Data: output.pngData.base64EncodedString(), mimeType: "image/png"))
        }
        return .json(.object(meta), extraContent: extra)
    }

    private func handleRenderMultiviewContactSheet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let width = args["width"]?.intValue ?? 1024
        let height = args["height"]?.intValue ?? 1024
        let frame = args["frame"]?.intValue ?? 0
        let samples = args["samples"]?.intValue ?? 1
        let includeBase64 = args["includeBase64Image"]?.boolValue ?? true
        let shadingMode = try parseShadingMode(args["shadingMode"]?.stringValue)
        let clipID: ClipID? = try args["clip"]?.stringValue.map { try resolveClip($0, in: snapshot).id }

        let output = try renderEngine.renderMultiviewContactSheet(
            snapshot: snapshot,
            clipID: clipID,
            frame: frame,
            width: width,
            height: height,
            samples: samples,
            shadingMode: shadingMode
        )

        var savedPath: String? = nil
        if let outPath = args["outputPath"]?.stringValue, !outPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let outURL = resolvePathURL(outPath)
            try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try output.pngData.write(to: outURL, options: .atomic)
            savedPath = outURL.path
        }

        var meta: [String: JSONValue] = [
            "width": .int(Int64(output.width)),
            "height": .int(Int64(output.height)),
            "quadrantWidth": .int(Int64(output.quadrantWidth)),
            "quadrantHeight": .int(Int64(output.quadrantHeight)),
            "frame": .int(Int64(frame)),
            "shadingMode": .string(output.shadingMode.rawValue),
            "views": .array(output.views.map { .string($0) }),
            "renderTimeMs": .double(output.renderTimeMs),
            "byteCount": .int(Int64(output.pngData.count)),
            "sceneBounds": .from(output.sceneBounds)
        ]
        if let savedPath {
            meta["outputPath"] = .string(savedPath)
        }

        var extra: [MCPContent] = []
        if includeBase64 {
            extra.append(.image(base64Data: output.pngData.base64EncodedString(), mimeType: "image/png"))
        }
        return .json(.object(meta), extraContent: extra)
    }

    private func handleRenderMovie(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        let overwrite = args["overwrite"]?.boolValue ?? true
        let width = args["width"]?.intValue ?? 640
        let height = args["height"]?.intValue ?? 360
        let samples = args["samples"]?.intValue ?? 1
        let shadingMode = try parseShadingMode(args["shadingMode"]?.stringValue)
        let formatStr = args["format"]?.stringValue ?? "mp4H264"
        guard let format = MovieOutputFormat(rawValue: formatStr), format != .pngSequence else {
            throw MCPToolError(code: "INVALID_MOVIE_FORMAT", message: "Unsupported movie format '\(formatStr)'.", suggestedAction: "Use mp4H264, mp4HEVC, proRes422, or proRes4444.")
        }

        let clip: AnimationClip?
        if let clipStr = args["clip"]?.stringValue {
            clip = try resolveClip(clipStr, in: snapshot)
        } else if let activeID = snapshot.renderSettings.activeClipID {
            clip = snapshot.clips[activeID]
        } else {
            clip = snapshot.clips.values.first
        }

        let fps = clip?.fps ?? 24
        let startFrame = args["startFrame"]?.intValue ?? clip?.startFrame ?? 0
        let endFrame = args["endFrame"]?.intValue ?? clip?.endFrame ?? 23
        guard startFrame <= endFrame else {
            throw MCPToolError(code: "INVALID_FRAME_RANGE", message: "startFrame (\(startFrame)) must be <= endFrame (\(endFrame)).")
        }

        let cameraID: ObjectID? = try args["camera"]?.stringValue.map { try resolveObject($0, in: snapshot).id }
        let transparent = (format == .proRes4444) && snapshot.renderSettings.transparentBackground

        var framePNGs: [Data] = []
        framePNGs.reserveCapacity(endFrame - startFrame + 1)
        for frame in startFrame...endFrame {
            let rendered = try renderEngine.renderFrame(
                snapshot: snapshot,
                clipID: clip?.id,
                frame: frame,
                cameraObjectID: cameraID,
                width: width,
                height: height,
                samples: samples,
                shadingMode: shadingMode,
                transparent: transparent
            )
            framePNGs.append(rendered.pngData)
        }

        let request = MovieExportRequest(
            outputURL: outURL,
            format: format,
            width: width,
            height: height,
            fps: fps,
            overwrite: overwrite
        )
        let result = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: request)

        return .json(.object([
            "outputPath": .string(result.outputURL.path),
            "format": .string(result.format.rawValue),
            "frameCount": .int(Int64(result.frameCount)),
            "fps": .int(Int64(fps)),
            "durationSeconds": .double(result.durationSeconds),
            "bytes": .int(result.bytes),
            "sha256": .string(result.sha256)
        ]))
    }

    private func handleExportGLB(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        let overwrite = args["overwrite"]?.boolValue ?? true
        if !overwrite && FileManager.default.fileExists(atPath: outURL.path) {
            throw MCPToolError(code: "FILE_EXISTS", message: "Destination '\(outURL.path)' already exists.", suggestedAction: "Set overwrite: true or choose a new outputPath.")
        }
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let approvedLosses = parseLossCodes(args["allowLoss"])
        let options = GLBExportOptions(approvedLosses: approvedLosses, evaluator: renderEngine.evaluator)
        let report = try GLBExporter.exportGLB(snapshot: snapshot, to: outURL, options: options)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0

        return .json(.object([
            "outputPath": .string(outURL.path),
            "bytes": .int(fileSize),
            "approvedLosses": .array(report.requiredLossCodes.map(\.rawValue).sorted().map { .string($0) }),
            "notes": .array(report.informationalNotes.map { .string($0) }),
            "warnings": .array(report.warnings.map(JSONValue.from))
        ]))
    }

    private func handleExportOBJ(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        let overwrite = args["overwrite"]?.boolValue ?? true
        if !overwrite && FileManager.default.fileExists(atPath: outURL.path) {
            throw MCPToolError(code: "FILE_EXISTS", message: "Destination '\(outURL.path)' already exists.", suggestedAction: "Set overwrite: true or choose a new outputPath.")
        }
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let selectedIDs: Set<ObjectID>?
        if let objStr = args["object"]?.stringValue {
            let obj = try resolveObject(objStr, in: snapshot)
            selectedIDs = [obj.id]
        } else {
            selectedIDs = nil
        }

        let approvedLosses = parseLossCodes(args["allowLoss"])
        let options = OBJExportOptions(selectedObjectIDs: selectedIDs, approvedLosses: approvedLosses, evaluator: renderEngine.evaluator)
        let report = try OBJExchange.exportOBJ(snapshot: snapshot, to: outURL, options: options)
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: outURL.path)[.size] as? Int64) ?? 0

        return .json(.object([
            "outputPath": .string(outURL.path),
            "bytes": .int(fileSize),
            "approvedLosses": .array(report.requiredLossCodes.map(\.rawValue).sorted().map { .string($0) }),
            "notes": .array(report.informationalNotes.map { .string($0) }),
            "warnings": .array(report.warnings.map(JSONValue.from))
        ]))
    }

    private func handleExportUSDZ(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        let overwrite = args["overwrite"]?.boolValue ?? true
        if !overwrite && FileManager.default.fileExists(atPath: outURL.path) {
            throw MCPToolError(code: "FILE_EXISTS", message: "Destination '\(outURL.path)' already exists.", suggestedAction: "Set overwrite: true or choose a new outputPath.")
        }
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let includeAnimation = args["includeAnimation"]?.boolValue ?? true
        let approvedLosses = parseLossCodes(args["allowLoss"])
        let options = USDExportOptions(
            selectedObjectIDs: nil,
            includeAnimation: includeAnimation,
            approvedLosses: approvedLosses,
            evaluator: renderEngine.evaluator
        )
        let (data, report) = try USDExporter.exportUSDZ(snapshot: snapshot, options: options)
        try data.write(to: outURL, options: .atomic)

        return .json(.object([
            "outputPath": .string(outURL.path),
            "bytes": .int(Int64(data.count)),
            "format": .string("usdz"),
            "approvedLosses": .array(report.requiredLossCodes.map(\.rawValue).sorted().map { .string($0) }),
            "notes": .array(report.informationalNotes.map { .string($0) }),
            "warnings": .array(report.warnings.map(JSONValue.from))
        ]))
    }

    // MARK: - 44-51: V1.3 Advanced Modeling, Curves, 3D Text, Remeshing, Decimation & Baking Handlers

    private func handleMeshBoolean(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (objA, meshIDA, meshA) = try resolveMeshObject(try requireString("objectA", in: args), in: snapshot)
        let (objB, _, meshB) = try resolveMeshObject(try requireString("objectB", in: args), in: snapshot)
        guard objA.id != objB.id else {
            throw MCPToolError(code: "SAME_OBJECT", message: "objectA and objectB must be two distinct mesh objects.")
        }

        let opStr = try requireString("operation", in: args).lowercased()
        let op: BooleanOperation
        switch opStr {
        case "union": op = .union
        case "difference", "subtract": op = .difference
        case "intersection", "intersect": op = .intersection
        default:
            throw MCPToolError(
                code: "INVALID_BOOLEAN_OP",
                message: "Unknown Boolean operation '\(opStr)'.",
                suggestedAction: "Use union, difference, or intersection."
            )
        }
        let deleteB = args["deleteB"]?.boolValue ?? false

        let worldA = snapshot.worldMatrix(objectID: objA.id)
        let worldB = snapshot.worldMatrix(objectID: objB.id)
        let bToA = worldA.inverse * worldB

        let resultMesh = try meshA.boolean(with: meshB, otherToSelf: bToA, op: op).get()
        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshIDA, newMesh: resultMesh, label: "Boolean \(op.displayName)"),
            label: "Boolean \(op.displayName)"
        )
        if deleteB {
            _ = try await host.applyCommand(
                .deleteObjects(objectIDs: [objB.id], keepChildren: false),
                label: "Delete Boolean Operand"
            )
        }

        return .json(.object([
            "objectID": .string(objA.id.uuidString),
            "name": .string(objA.name),
            "meshID": .string(meshIDA.uuidString),
            "operation": .string(opStr),
            "deletedB": .bool(deleteB),
            "vertexCount": .int(Int64(resultMesh.vertexCount)),
            "edgeCount": .int(Int64(resultMesh.edgeCount)),
            "faceCount": .int(Int64(resultMesh.faceCount)),
            "bounds": .from(resultMesh.bounds)
        ]))
    }

    private func handleMeshBisect(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let rawOrigin = args["planeOrigin"]?.vec3Value ?? .zero
        let rawNormal = args["planeNormal"]?.vec3Value ?? SIMD3<Double>(0, 1, 0)
        let clearInner = args["clearInner"]?.boolValue ?? false
        let clearOuter = args["clearOuter"]?.boolValue ?? false
        let fillCap = args["fillCap"]?.boolValue ?? true
        let space = (args["space"]?.stringValue ?? "world").lowercased()

        let localOrigin: SIMD3<Double>
        let localNormal: SIMD3<Double>
        if space == "local" {
            localOrigin = rawOrigin
            guard let n = rawNormal.normalized() else {
                throw MCPToolError(code: "INVALID_NORMAL", message: "planeNormal cannot be zero-length.")
            }
            localNormal = n
        } else {
            let invWorld = snapshot.worldMatrix(objectID: obj.id).inverse
            localOrigin = invWorld.transformPoint(rawOrigin)
            guard let n = invWorld.transformNormal(rawNormal).normalized() else {
                throw MCPToolError(code: "INVALID_NORMAL", message: "planeNormal cannot be zero-length.")
            }
            localNormal = n
        }

        let resultMesh = try mesh.bisect(
            planeOrigin: localOrigin,
            planeNormal: localNormal,
            clearInner: clearInner,
            clearOuter: clearOuter,
            fillCap: fillCap
        ).get()

        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: resultMesh, label: "Bisect Mesh"),
            label: "Bisect Mesh"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "planeOrigin": .from(localOrigin),
            "planeNormal": .from(localNormal),
            "clearInner": .bool(clearInner),
            "clearOuter": .bool(clearOuter),
            "fillCap": .bool(fillCap),
            "vertexCount": .int(Int64(resultMesh.vertexCount)),
            "edgeCount": .int(Int64(resultMesh.edgeCount)),
            "faceCount": .int(Int64(resultMesh.faceCount)),
            "bounds": .from(resultMesh.bounds)
        ]))
    }

    private func handleMeshVoxelRemesh(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let voxelSize = args["voxelSize"]?.doubleValue ?? 0.1
        let maxResolution = UInt32(max(16, min(256, args["maxResolution"]?.intValue ?? 128)))

        let resultMesh = try mesh.voxelRemesh(voxelSize: voxelSize, maxResolution: maxResolution).get()
        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: resultMesh, label: "Voxel Remesh"),
            label: "Voxel Remesh"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "voxelSize": .double(voxelSize),
            "maxResolution": .int(Int64(maxResolution)),
            "vertexCount": .int(Int64(resultMesh.vertexCount)),
            "edgeCount": .int(Int64(resultMesh.edgeCount)),
            "faceCount": .int(Int64(resultMesh.faceCount)),
            "bounds": .from(resultMesh.bounds)
        ]))
    }

    private func handleMeshDecimate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let targetRatio = try requireDouble("targetRatio", in: args)
        let preserveBoundaries = args["preserveBoundaries"]?.boolValue ?? true
        let originalFaceCount = mesh.faceCount

        let resultMesh = try mesh.decimateQEM(targetRatio: targetRatio, preserveBoundaries: preserveBoundaries).get()
        _ = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: resultMesh, label: "Decimate Mesh"),
            label: "Decimate Mesh"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "targetRatio": .double(targetRatio),
            "preserveBoundaries": .bool(preserveBoundaries),
            "originalFaceCount": .int(Int64(originalFaceCount)),
            "vertexCount": .int(Int64(resultMesh.vertexCount)),
            "edgeCount": .int(Int64(resultMesh.edgeCount)),
            "faceCount": .int(Int64(resultMesh.faceCount))
        ]))
    }

    private func handleObjectAddCurveSweep(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let rawPoints = args["points"]?.arrayValue, rawPoints.count >= 2 else {
            throw MCPToolError(code: "INVALID_POINTS", message: "object_add_curve_sweep requires 'points' with at least 2 [x,y,z] coordinates.")
        }
        let pathPoints: [SIMD3<Double>] = try rawPoints.map { val in
            guard let v = val.vec3Value else {
                throw MCPToolError(code: "INVALID_POINT", message: "Each curve sweep point must be a [x,y,z] array of numbers.")
            }
            return v
        }
        let closed = args["closed"]?.boolValue ?? false
        let radius = args["radius"]?.doubleValue ?? 0.1
        guard radius.isFinite && radius > 1e-6 else {
            throw MCPToolError(code: "INVALID_RADIUS", message: "Curve sweep radius must be finite and greater than 1e-6 m.")
        }
        let segments = UInt32(max(3, min(128, args["segments"]?.intValue ?? 16)))
        let capEnds = args["capEnds"]?.boolValue ?? true
        let transform = try parseTransform(from: args)

        let matID: MaterialID?
        if let matRef = args["material"]?.stringValue {
            matID = try resolveMaterial(matRef, in: snapshot).id
        } else {
            matID = snapshot.materials.keys.sorted().first
        }

        let meshID = MeshID()
        let mesh = MeshHandle.curveSweep(
            id: meshID,
            pathPoints: pathPoints,
            closedPath: closed,
            profilePoints: nil,
            defaultRadius: radius,
            defaultProfileSegments: segments,
            capEnds: capEnds
        )
        guard mesh.faceCount > 0 else {
            throw MCPToolError(code: "EMPTY_CURVE_SWEEP", message: "Curve sweep generated an empty mesh. Check that path points are non-degenerate.")
        }

        let objName = args["name"]?.stringValue ?? makeUniqueName(base: "Curve Sweep", in: snapshot)
        let obj = SceneObject(
            name: objName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [matID]))
        )
        _ = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: objName), label: "Add Curve Sweep")

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "pointCount": .int(Int64(pathPoints.count)),
            "closed": .bool(closed),
            "radius": .double(radius),
            "segments": .int(Int64(segments)),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds)
        ]))
    }

    private func handleObjectAddLathe(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let rawProfile = args["profile"]?.arrayValue, rawProfile.count >= 2 else {
            throw MCPToolError(code: "INVALID_PROFILE", message: "object_add_lathe requires 'profile' with at least 2 [radius, y] pairs.")
        }
        let profileRY: [SIMD2<Float>] = try rawProfile.map { val in
            guard let pair = val.arrayValue, pair.count == 2,
                  let r = pair[0].doubleValue, let y = pair[1].doubleValue,
                  r.isFinite, y.isFinite, r >= 0.0 else {
                throw MCPToolError(code: "INVALID_PROFILE_POINT", message: "Each lathe profile point must be [radius >= 0, y].")
            }
            return SIMD2<Float>(Float(r), Float(y))
        }
        let radialSegments = UInt32(max(3, min(256, args["radialSegments"]?.intValue ?? 32)))
        let sweepDegrees = args["sweepDegrees"]?.doubleValue ?? 360.0
        guard sweepDegrees.isFinite && sweepDegrees > 1.0 && sweepDegrees <= 360.0 else {
            throw MCPToolError(code: "INVALID_SWEEP", message: "sweepDegrees must be in (1, 360].")
        }
        let capEnds = args["capEnds"]?.boolValue ?? true
        let transform = try parseTransform(from: args)

        let matID: MaterialID?
        if let matRef = args["material"]?.stringValue {
            matID = try resolveMaterial(matRef, in: snapshot).id
        } else {
            matID = snapshot.materials.keys.sorted().first
        }

        let meshID = MeshID()
        let mesh = MeshHandle.lathe(
            id: meshID,
            profileRY: profileRY,
            radialSegments: radialSegments,
            sweepRadians: sweepDegrees * .pi / 180.0,
            capEnds: capEnds
        )
        guard mesh.faceCount > 0 else {
            throw MCPToolError(code: "EMPTY_LATHE", message: "Lathe generated an empty mesh. Check that profile points are non-degenerate.")
        }

        let objName = args["name"]?.stringValue ?? makeUniqueName(base: "Lathe", in: snapshot)
        let obj = SceneObject(
            name: objName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [matID]))
        )
        _ = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: objName), label: "Add Lathe")

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "profilePointCount": .int(Int64(profileRY.count)),
            "radialSegments": .int(Int64(radialSegments)),
            "sweepDegrees": .double(sweepDegrees),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds)
        ]))
    }

    private func handleObjectAdd3DText(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let text = try requireString("text", in: args)
        let fontName = args["fontName"]?.stringValue ?? "Helvetica Neue Bold"
        let heightMeters = args["heightMeters"]?.doubleValue ?? 1.0
        let depth = args["depth"]?.doubleValue ?? 0.2
        let bevelSize = args["bevelSize"]?.doubleValue ?? 0.02
        let transform = try parseTransform(from: args)

        let matID: MaterialID?
        if let matRef = args["material"]?.stringValue {
            matID = try resolveMaterial(matRef, in: snapshot).id
        } else {
            matID = snapshot.materials.keys.sorted().first
        }

        let meshID = MeshID()
        let mesh = try Text3DGenerator.generateMesh(
            id: meshID,
            text: text,
            fontName: fontName,
            heightMeters: heightMeters,
            depth: depth,
            bevelSize: bevelSize
        ).get()

        let objName = args["name"]?.stringValue ?? makeUniqueName(base: "3D Text", in: snapshot)
        let obj = SceneObject(
            name: objName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [matID]))
        )
        _ = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: objName), label: "Add 3D Text")

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "name": .string(obj.name),
            "meshID": .string(meshID.uuidString),
            "text": .string(text),
            "fontName": .string(fontName),
            "heightMeters": .double(heightMeters),
            "depth": .double(depth),
            "bevelSize": .double(bevelSize),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds)
        ]))
    }

    private func handleBakeMaps(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (lowObj, _, lowMesh) = try resolveMeshObject(try requireString("lowPolyObject", in: args), in: snapshot)
        let (highObj, _, highMesh) = try resolveMeshObject(try requireString("highPolyObject", in: args), in: snapshot)

        let mapTypeStr = try requireString("mapType", in: args)
        let mapType: BakeMapType
        let targetSlot: TextureMapSlot
        switch mapTypeStr {
        case "tangentNormal":
            mapType = .tangentNormal
            targetSlot = .normal
        case "ambientOcclusion":
            mapType = .ambientOcclusion
            targetSlot = .occlusion
        case "curvature":
            mapType = .curvature
            targetSlot = .baseColor
        case "height":
            mapType = .height
            targetSlot = .baseColor
        default:
            throw MCPToolError(
                code: "INVALID_BAKE_MAP_TYPE",
                message: "Unknown mapType '\(mapTypeStr)'.",
                suggestedAction: "Use tangentNormal, ambientOcclusion, curvature, or height."
            )
        }

        let width = max(16, min(8192, args["width"]?.intValue ?? 1024))
        let height = max(16, min(8192, args["height"]?.intValue ?? 1024))
        let cageDistance = args["cageDistance"]?.doubleValue ?? 0.15
        let aoSamples = max(1, min(512, args["aoSamples"]?.intValue ?? 32))
        let marginPixels = max(0, min(64, args["marginPixels"]?.intValue ?? 8))
        let assignToMaterial = args["assignToMaterial"]?.boolValue ?? true
        let includeBase64 = args["includeBase64Image"]?.boolValue ?? false

        let lowWorld = snapshot.worldMatrix(objectID: lowObj.id)
        let highWorld = snapshot.worldMatrix(objectID: highObj.id)
        let highToLow = lowWorld.inverse * highWorld

        let pngData = try lowMesh.bakeMapPNG(
            from: highMesh,
            highToLow: highToLow,
            mapType: mapType,
            width: width,
            height: height,
            cageDistance: cageDistance,
            aoSamples: aoSamples,
            marginPixels: marginPixels
        ).get()

        var savedPath: String? = nil
        if let outPath = args["outputPath"]?.stringValue, !outPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let outURL = resolvePathURL(outPath)
            try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try pngData.write(to: outURL, options: .atomic)
            savedPath = outURL.path
        }

        var assignedImageID: ImageID? = nil
        if assignToMaterial {
            let imgResource = ImageResource(
                name: "\(lowObj.name)_\(mapTypeStr).png",
                format: .png,
                width: width,
                height: height,
                encodedBytes: pngData
            )
            _ = try await host.applyCommand(
                .applyMaterialTexture(
                    objectID: lowObj.id,
                    slotIndex: 0,
                    channel: targetSlot,
                    image: imgResource,
                    label: "Bake \(mapType.displayName) Map"
                ),
                label: "Bake \(mapType.displayName) Map"
            )
            assignedImageID = imgResource.id
        }

        var meta: [String: JSONValue] = [
            "lowPolyObjectID": .string(lowObj.id.uuidString),
            "highPolyObjectID": .string(highObj.id.uuidString),
            "mapType": .string(mapTypeStr),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "cageDistance": .double(cageDistance),
            "aoSamples": .int(Int64(aoSamples)),
            "byteCount": .int(Int64(pngData.count)),
            "assignedToMaterial": .bool(assignToMaterial)
        ]
        if let assignedImageID {
            meta["assignedImageID"] = .string(assignedImageID.uuidString)
            meta["assignedSlot"] = .string(targetSlot.rawValue)
        }
        if let savedPath {
            meta["outputPath"] = .string(savedPath)
        }

        var extra: [MCPContent] = []
        if includeBase64 {
            extra.append(.image(base64Data: pngData.base64EncodedString(), mimeType: "image/png"))
        }
        return .json(.object(meta), extraContent: extra)
    }

    // MARK: - 52-57: V1.5 Character Rigging, Skinning, IK & Shape Key Handlers

    private func handleRigCreateSkeleton(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let origin = args["origin"]?.vec3Value ?? .zero
        guard origin.isFinite else {
            throw MCPToolError(code: "INVALID_ORIGIN", message: "Skeleton origin must contain finite coordinates.")
        }

        let skeleton: SkeletonResource
        if let jointArray = args["joints"]?.arrayValue, !jointArray.isEmpty {
            let baseName = args["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let skelName = (baseName?.isEmpty == false) ? baseName! : makeUniqueSkeletonName(base: "Armature", in: snapshot)

            var builtJoints: [JointNode] = []
            builtJoints.reserveCapacity(jointArray.count)
            var nameToID: [String: JointID] = [:]
            var lowerNameToID: [String: JointID] = [:]

            for (idx, item) in jointArray.enumerated() {
                guard let obj = item.objectValue else {
                    throw MCPToolError(code: "INVALID_JOINT", message: "Joint entry at index \(idx) must be an object.")
                }
                guard let rawName = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawName.isEmpty else {
                    throw MCPToolError(code: "INVALID_JOINT_NAME", message: "Joint at index \(idx) requires a non-empty 'name'.")
                }
                var parentID: JointID? = nil
                if let parentName = obj["parentName"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !parentName.isEmpty {
                    if let exact = nameToID[parentName] {
                        parentID = exact
                    } else if let lower = lowerNameToID[parentName.lowercased()] {
                        parentID = lower
                    } else {
                        throw MCPToolError(
                            code: "PARENT_JOINT_NOT_FOUND",
                            message: "Parent joint '\(parentName)' for joint '\(rawName)' was not defined earlier in the joints array.",
                            suggestedAction: "Order joints parent-before-child so parentName references a preceding joint."
                        )
                    }
                }
                let translation: SIMD3<Double>
                if let explicitT = obj["translation"]?.vec3Value {
                    translation = explicitT
                } else if parentID == nil && idx == 0 {
                    translation = origin
                } else {
                    translation = .zero
                }
                guard translation.isFinite else {
                    throw MCPToolError(code: "INVALID_TRANSLATION", message: "Joint '\(rawName)' translation must be finite.")
                }
                let rotation: Quatd
                if let rotDeg = obj["rotationDegrees"]?.vec3Value {
                    guard rotDeg.isFinite else {
                        throw MCPToolError(code: "INVALID_ROTATION", message: "Joint '\(rawName)' rotationDegrees must be finite.")
                    }
                    rotation = Quatd.fromEulerXYZDegrees(rotDeg)
                } else {
                    rotation = .identity
                }
                let boneLength = obj["boneLength"]?.doubleValue ?? 0.5
                guard boneLength.isFinite && boneLength > 0.0 else {
                    throw MCPToolError(code: "INVALID_BONE_LENGTH", message: "Joint '\(rawName)' boneLength must be finite and > 0.")
                }
                let joint = JointNode(
                    name: rawName,
                    parentJointID: parentID,
                    restLocalTransform: Transform(translation: translation, rotation: rotation, scale: .one),
                    boneLength: boneLength
                )
                builtJoints.append(joint)
                nameToID[rawName] = joint.id
                lowerNameToID[rawName.lowercased()] = joint.id
            }

            var custom = SkeletonResource(name: skelName, joints: builtJoints)
            custom.recomputeInverseBindMatrices()
            skeleton = custom
        } else {
            let preset = (args["preset"]?.stringValue ?? "twoBone").lowercased()
            guard preset == "twobone" || preset == "two_bone" || preset == "custom" else {
                throw MCPToolError(
                    code: "INVALID_PRESET",
                    message: "Unknown skeleton preset '\(preset)'.",
                    suggestedAction: "Use preset 'twoBone' or provide an explicit 'joints' array."
                )
            }
            let upperLength = args["upperLength"]?.doubleValue ?? 1.0
            let lowerLength = args["lowerLength"]?.doubleValue ?? 1.0
            guard upperLength.isFinite && upperLength > 0.0 && lowerLength.isFinite && lowerLength > 0.0 else {
                throw MCPToolError(code: "INVALID_BONE_LENGTH", message: "upperLength and lowerLength must be finite and > 0.")
            }
            let baseName = args["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            let skelName = (baseName?.isEmpty == false) ? baseName! : makeUniqueSkeletonName(base: "ArmRig", in: snapshot)
            skeleton = SkeletonResource.makeTwoBoneRig(
                name: skelName,
                origin: origin,
                upperLength: upperLength,
                lowerLength: lowerLength
            )
        }

        _ = try await host.applyCommand(.createSkeleton(skeleton: skeleton), label: "Create Armature \(skeleton.name)")

        var jointIDMap: [String: JSONValue] = [:]
        let jointsJSON: [JSONValue] = skeleton.joints.map { j in
            jointIDMap[j.name] = .string(j.id.uuidString)
            return .object([
                "id": .string(j.id.uuidString),
                "name": .string(j.name),
                "parentJointID": j.parentJointID.map { .string($0.uuidString) } ?? .null,
                "boneLength": .double(j.boneLength)
            ])
        }

        return .json(.object([
            "skeletonID": .string(skeleton.id.uuidString),
            "name": .string(skeleton.name),
            "jointCount": .int(Int64(skeleton.joints.count)),
            "jointIDs": .object(jointIDMap),
            "joints": .array(jointsJSON)
        ]))
    }

    private func handleRigBindAutomaticWeights(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let skelIdent = try requireString("skeleton", in: args)
        let useDQS = args["useDualQuaternion"]?.boolValue ?? false

        let (obj, _, mesh) = try resolveMeshObject(objIdent, in: snapshot)
        let skeleton = try resolveSkeleton(skelIdent, in: snapshot)

        let meshWorld = snapshot.worldMatrix(objectID: obj.id)
        let binding = MeshSkinBinding.computeAutomaticWeights(
            mesh: mesh,
            meshWorldMatrix: meshWorld,
            skeleton: skeleton,
            useDualQuaternion: useDQS
        )

        _ = try await host.applyCommand(
            .bindMeshToSkeleton(objectID: obj.id, binding: binding),
            label: "Bind \(obj.name) to \(skeleton.name)"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "skeletonID": .string(skeleton.id.uuidString),
            "skeletonName": .string(skeleton.name),
            "useDualQuaternion": .bool(binding.useDualQuaternion),
            "weightedVertexCount": .int(Int64(binding.vertexWeights.count)),
            "jointCount": .int(Int64(skeleton.joints.count))
        ]))
    }

    private func handleRigPoseJoint(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let skelIdent = try requireString("skeleton", in: args)
        let jointIdent = try requireString("joint", in: args)
        let resetToRest = args["resetToRest"]?.boolValue ?? false

        let skeleton = try resolveSkeleton(skelIdent, in: snapshot)
        let joint = try resolveJoint(jointIdent, in: skeleton)

        var transform = resetToRest
            ? joint.restLocalTransform
            : (skeleton.poseOverrides[joint.id] ?? joint.restLocalTransform)

        if let t = args["translation"]?.vec3Value {
            guard t.isFinite else {
                throw MCPToolError(code: "INVALID_TRANSLATION", message: "Joint translation must be finite.")
            }
            transform.translation = t
        }
        if let rotDeg = args["rotationDegrees"]?.vec3Value {
            guard rotDeg.isFinite else {
                throw MCPToolError(code: "INVALID_ROTATION", message: "Joint rotationDegrees must be finite.")
            }
            transform.rotation = Quatd.fromEulerXYZDegrees(rotDeg)
        }
        if let sVal = args["scale"] {
            transform.scale = try parseScaleVec3(sVal)
        }

        _ = try await host.applyCommand(
            .poseJoint(skeletonID: skeleton.id, jointID: joint.id, transform: transform),
            label: "Pose Joint \(joint.name)"
        )

        return .json(.object([
            "skeletonID": .string(skeleton.id.uuidString),
            "skeletonName": .string(skeleton.name),
            "jointID": .string(joint.id.uuidString),
            "jointName": .string(joint.name),
            "translation": .from(transform.translation),
            "rotationDegrees": .from(transform.rotation.toEulerXYZDegrees()),
            "scale": .from(transform.scale)
        ]))
    }

    private func handleRigAddIK(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let skelIdent = try requireString("skeleton", in: args)
        let eeIdent = try requireString("endEffectorJoint", in: args)

        let skeleton = try resolveSkeleton(skelIdent, in: snapshot)
        let eeJoint = try resolveJoint(eeIdent, in: skeleton)

        let chainLength = args["chainLength"]?.intValue ?? 2
        guard (1...32).contains(chainLength) else {
            throw MCPToolError(code: "INVALID_CHAIN_LENGTH", message: "chainLength must be between 1 and 32.")
        }
        let weight = args["weight"]?.doubleValue ?? 1.0
        guard weight.isFinite else {
            throw MCPToolError(code: "INVALID_WEIGHT", message: "IK weight must be finite.")
        }
        let maxIterations = args["maxIterations"]?.intValue ?? 12

        var targetObjectID: ObjectID? = nil
        if let targetObjIdent = args["targetObject"]?.stringValue, !targetObjIdent.isEmpty {
            targetObjectID = try resolveObject(targetObjIdent, in: snapshot).id
        }

        let targetWorldPos: SIMD3<Double>
        if let explicitPos = args["targetPosition"]?.vec3Value {
            guard explicitPos.isFinite else {
                throw MCPToolError(code: "INVALID_TARGET_POSITION", message: "targetPosition must contain finite numbers.")
            }
            targetWorldPos = explicitPos
        } else if let tid = targetObjectID {
            targetWorldPos = snapshot.worldMatrix(objectID: tid).transformPoint(.zero)
        } else {
            let restMats = skeleton.restWorldMatrices()
            if let m = restMats[eeJoint.id] {
                targetWorldPos = SIMD3<Double>(m.columns.3.x, m.columns.3.y, m.columns.3.z)
            } else {
                targetWorldPos = .zero
            }
        }

        var polePos: SIMD3<Double>? = nil
        if let p = args["polePosition"]?.vec3Value {
            guard p.isFinite else {
                throw MCPToolError(code: "INVALID_POLE_POSITION", message: "polePosition must contain finite numbers.")
            }
            polePos = p
        }

        let existing = skeleton.ikConstraints.first(where: { $0.endEffectorJointID == eeJoint.id })
        let constraintID = existing?.id ?? UUID()
        let constraintName = args["name"]?.stringValue ?? existing?.name ?? "IK_\(eeJoint.name)"

        let constraint = IKConstraint(
            id: constraintID,
            name: constraintName,
            endEffectorJointID: eeJoint.id,
            chainLength: chainLength,
            targetObjectID: targetObjectID,
            targetWorldPosition: targetWorldPos,
            poleTargetPosition: polePos ?? existing?.poleTargetPosition,
            weight: max(0.0, min(1.0, weight)),
            maxIterations: maxIterations
        )

        _ = try await host.applyCommand(
            .setIKConstraint(skeletonID: skeleton.id, constraint: constraint),
            label: "Set IK Constraint \(constraint.name)"
        )

        return .json(.object([
            "constraintID": .string(constraint.id.uuidString.lowercased()),
            "name": .string(constraint.name),
            "skeletonID": .string(skeleton.id.uuidString),
            "endEffectorJointID": .string(eeJoint.id.uuidString),
            "endEffectorJointName": .string(eeJoint.name),
            "chainLength": .int(Int64(constraint.chainLength)),
            "targetWorldPosition": .from(constraint.targetWorldPosition),
            "targetObjectID": constraint.targetObjectID.map { .string($0.uuidString) } ?? .null,
            "poleTargetPosition": constraint.poleTargetPosition.map { .from($0) } ?? .null,
            "weight": .double(constraint.weight),
            "updatedExisting": .bool(existing != nil)
        ]))
    }

    private func handleShapeKeyAdd(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let name = try requireString("name", in: args).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw MCPToolError(code: "INVALID_NAME", message: "Shape key name cannot be empty.")
        }
        let weight = args["weight"]?.doubleValue ?? 0.0
        guard weight.isFinite else {
            throw MCPToolError(code: "INVALID_WEIGHT", message: "Shape key weight must be finite.")
        }

        let (obj, _, mesh) = try resolveMeshObject(objIdent, in: snapshot)

        var deltas: [UInt64: SIMD3<Double>] = [:]
        let verts = mesh.vertices
        let bounds = mesh.bounds
        let center = bounds.isValid ? bounds.center : .zero

        // Ergonomic procedural morphs: scaleDelta, offsetDelta, inflateAmount, taperAmount
        let scaleVec: SIMD3<Double>?
        if let sVal = args["scaleDelta"] {
            scaleVec = try parseScaleVec3(sVal)
        } else {
            scaleVec = nil
        }

        let offsetVec = args["offsetDelta"]?.vec3Value
        if let off = offsetVec, !off.isFinite {
            throw MCPToolError(code: "INVALID_OFFSET_DELTA", message: "offsetDelta must contain finite coordinates.")
        }

        let inflateAmount = args["inflateAmount"]?.doubleValue
        if let inf = inflateAmount, !inf.isFinite {
            throw MCPToolError(code: "INVALID_INFLATE_AMOUNT", message: "inflateAmount must be finite.")
        }

        let taperAmount = args["taperAmount"]?.doubleValue
        if let tap = taperAmount, !tap.isFinite {
            throw MCPToolError(code: "INVALID_TAPER_AMOUNT", message: "taperAmount must be finite.")
        }

        var smoothNormals: [UInt64: SIMD3<Double>] = [:]
        if inflateAmount != nil {
            let corners = mesh.corners
            for face in mesh.faces {
                let n = mesh.faceNormal(faceID: face.id)
                let start = Int(face.cornerStart)
                let end = min(start + Int(face.cornerCount), corners.count)
                guard start >= 0 && start < end else { continue }
                for ci in start..<end {
                    let vid = corners[ci].vertexID
                    smoothNormals[vid, default: .zero] += n
                }
            }
        }

        if scaleVec != nil || offsetVec != nil || inflateAmount != nil || taperAmount != nil {
            let minY = bounds.isValid ? bounds.min.y : 0.0
            let height = bounds.isValid ? max(bounds.max.y - bounds.min.y, 1e-6) : 1.0
            for i in 0..<verts.count {
                let v = verts[i]
                let p = SIMD3<Double>(pgVec3d: v.position)
                var d = SIMD3<Double>.zero
                if let s = scaleVec {
                    d += (p - center) * (s - SIMD3<Double>(1, 1, 1))
                }
                if let off = offsetVec {
                    d += off
                }
                if let inf = inflateAmount {
                    let rawN = smoothNormals[v.id] ?? (p - center)
                    let dir = rawN.normalized() ?? SIMD3<Double>(0, 1, 0)
                    d += dir * inf
                }
                if let tap = taperAmount {
                    let t = max(0.0, min(1.0, (p.y - minY) / height))
                    let factor = -tap * t
                    d += SIMD3<Double>((p.x - center.x) * factor, 0.0, (p.z - center.z) * factor)
                }
                if simd_length_squared(d) > 1e-18 {
                    deltas[v.id] = d
                }
            }
        }

        // Explicit vertexDeltas (map {"<vid>": [dx,dy,dz]} or array [{"vertexID": 1, "delta": [dx,dy,dz]}])
        if let rawDeltas = args["vertexDeltas"] {
            if let objMap = rawDeltas.objectValue {
                for (k, val) in objMap {
                    guard let vid = UInt64(k), let vec = val.vec3Value, vec.isFinite else {
                        throw MCPToolError(code: "INVALID_VERTEX_DELTAS", message: "Invalid vertexDeltas entry for key '\(k)'.")
                    }
                    deltas[vid, default: .zero] += vec
                }
            } else if let arr = rawDeltas.arrayValue {
                for (idx, item) in arr.enumerated() {
                    guard let entry = item.objectValue,
                          let vid = entry["vertexID"]?.uint64Value,
                          let vec = entry["delta"]?.vec3Value,
                          vec.isFinite else {
                        throw MCPToolError(code: "INVALID_VERTEX_DELTAS", message: "Invalid vertexDeltas array item at index \(idx); expected {vertexID, delta: [dx,dy,dz]}.")
                    }
                    deltas[vid, default: .zero] += vec
                }
            } else if !rawDeltas.isNull {
                throw MCPToolError(code: "INVALID_VERTEX_DELTAS", message: "vertexDeltas must be an object map or array of {vertexID, delta}.")
            }
        }

        let shapeKey = ShapeKey(
            name: name,
            weight: max(0.0, min(1.0, weight)),
            vertexDeltas: deltas
        )
        _ = try await host.applyCommand(
            .addShapeKey(objectID: obj.id, shapeKey: shapeKey),
            label: "Add Shape Key \(shapeKey.name)"
        )

        return .json(.object([
            "shapeKeyID": .string(shapeKey.id.uuidString),
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "name": .string(shapeKey.name),
            "weight": .double(shapeKey.weight),
            "affectedVertexCount": .int(Int64(shapeKey.vertexDeltas.count))
        ]))
    }

    private func handleShapeKeySetWeight(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let keyIdent = try requireString("shapeKey", in: args)
        let weight = try requireDouble("weight", in: args)
        guard weight.isFinite else {
            throw MCPToolError(code: "INVALID_WEIGHT", message: "Shape key weight must be finite.")
        }

        let (obj, _, _) = try resolveMeshObject(objIdent, in: snapshot)
        guard case .mesh(let mData) = obj.kind else {
            throw MCPToolError(code: "NOT_A_MESH", message: "Object '\(obj.name)' is not a mesh.")
        }

        let matched: ShapeKey
        if let skid = ShapeKeyID(uuidString: keyIdent),
           let found = mData.shapeKeys.first(where: { $0.id == skid }) {
            matched = found
        } else if let exact = mData.shapeKeys.first(where: { $0.name == keyIdent }) {
            matched = exact
        } else if let lower = mData.shapeKeys.first(where: { $0.name.lowercased() == keyIdent.lowercased() }) {
            matched = lower
        } else {
            let available = mData.shapeKeys.map(\.name).joined(separator: ", ")
            throw MCPToolError(
                code: "SHAPE_KEY_NOT_FOUND",
                message: "Shape key '\(keyIdent)' was not found on '\(obj.name)'.",
                suggestedAction: available.isEmpty ? "Add one first with shape_key_add." : "Available shape keys: \(available)."
            )
        }

        let clamped = max(0.0, min(1.0, weight))
        _ = try await host.applyCommand(
            .setShapeKeyWeight(objectID: obj.id, shapeKeyID: matched.id, weight: clamped),
            label: "Adjust Shape Key \(matched.name)"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "shapeKeyID": .string(matched.id.uuidString),
            "shapeKeyName": .string(matched.name),
            "weight": .double(clamped)
        ]))
    }

    private func resolveSkeleton(_ identifier: String, in snapshot: DocumentSnapshot) throws -> SkeletonResource {
        if let sid = SkeletonID(uuidString: identifier), let skel = snapshot.skeletons[sid] {
            return skel
        }
        for sid in snapshot.skeletons.keys.sorted() {
            if let skel = snapshot.skeletons[sid], skel.name == identifier {
                return skel
            }
        }
        let lowered = identifier.lowercased()
        for sid in snapshot.skeletons.keys.sorted() {
            if let skel = snapshot.skeletons[sid], skel.name.lowercased() == lowered {
                return skel
            }
        }
        let available = snapshot.skeletons.values.map(\.name).sorted().joined(separator: ", ")
        throw MCPToolError(
            code: "SKELETON_NOT_FOUND",
            message: "Skeleton '\(identifier)' was not found.",
            suggestedAction: available.isEmpty ? "Create one first with rig_create_skeleton." : "Available skeletons: \(available)."
        )
    }

    private func resolveJoint(_ identifier: String, in skeleton: SkeletonResource) throws -> JointNode {
        if let jid = JointID(uuidString: identifier),
           let joint = skeleton.joints.first(where: { $0.id == jid }) {
            return joint
        }
        if let exact = skeleton.joints.first(where: { $0.name == identifier }) {
            return exact
        }
        let lowered = identifier.lowercased()
        if let lower = skeleton.joints.first(where: { $0.name.lowercased() == lowered }) {
            return lower
        }
        let available = skeleton.joints.map(\.name).joined(separator: ", ")
        throw MCPToolError(
            code: "JOINT_NOT_FOUND",
            message: "Joint '\(identifier)' was not found in skeleton '\(skeleton.name)'.",
            suggestedAction: "Available joints: \(available)."
        )
    }

    private func makeUniqueSkeletonName(base: String, in snapshot: DocumentSnapshot) -> String {
        let existing = Set(snapshot.skeletons.values.map(\.name))
        if !existing.contains(base) { return base }
        var idx = 1
        while true {
            let candidate = String(format: "%@.%03d", base, idx)
            if !existing.contains(candidate) { return candidate }
            idx += 1
        }
    }

    // MARK: - 58-63: V1.6 Procedural Geometry & Shader Node Graph Handlers

    private func handleGeoNodesCreateScatter(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let (obj, _, baseMesh) = try resolveMeshObject(objIdent, in: snapshot)

        let seed = args["seed"]?.intValue ?? 421
        let count = args["count"]?.intValue ?? 24
        guard (1...10_000).contains(count) else {
            throw MCPToolError(
                code: "INVALID_SCATTER_COUNT",
                message: "Scatter count must be between 1 and 10000 (got \(count)).",
                suggestedAction: "Provide an integer count in 1...10000."
            )
        }

        let minScale = args["minScale"]?.doubleValue ?? 0.15
        let maxScale = args["maxScale"]?.doubleValue ?? 0.35
        guard minScale.isFinite, maxScale.isFinite, minScale > 0.0, maxScale >= minScale else {
            throw MCPToolError(
                code: "INVALID_SCALE_RANGE",
                message: "Scatter scale range requires finite values with 0 < minScale <= maxScale.",
                suggestedAction: "Provide positive minScale and maxScale >= minScale."
            )
        }

        let rawKind = (args["instanceKind"]?.stringValue ?? "cone").trimmingCharacters(in: .whitespacesAndNewlines)
        let instanceKind: GeometryNodeKind
        let canonicalKind: String
        switch rawKind.lowercased() {
        case "cone", "primitivecone":
            instanceKind = .primitiveCone
            canonicalKind = "cone"
        case "cube", "box", "primitivecube":
            instanceKind = .primitiveCube
            canonicalKind = "cube"
        case "sphere", "uvsphere", "primitivesphere":
            instanceKind = .primitiveSphere
            canonicalKind = "sphere"
        case "cylinder", "primitivecylinder":
            instanceKind = .primitiveCylinder
            canonicalKind = "cylinder"
        default:
            throw MCPToolError(
                code: "INVALID_INSTANCE_KIND",
                message: "Unknown scatter instanceKind '\(rawKind)'.",
                suggestedAction: "Use 'cone', 'cube', 'sphere', or 'cylinder'."
            )
        }

        let graph = GeometryNodeGraph.makeScatterPreset(
            seed: seed,
            count: count,
            minScale: minScale,
            maxScale: maxScale,
            instanceKind: instanceKind
        )

        let evalResult = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: baseMesh).get()

        _ = try await host.applyCommand(
            .setGeometryGraph(objectID: obj.id, graph: graph),
            label: "Attach Scatter Geometry Nodes"
        )

        let evaluatedTriangleCount = ModifierStackEvaluator.derivedTriangleCount(of: evalResult.mesh)

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "graphID": .string(graph.id.uuidString),
            "graphName": .string(graph.name),
            "nodeCount": .int(Int64(graph.nodes.count)),
            "linkCount": .int(Int64(graph.links.count)),
            "seed": .int(Int64(seed)),
            "count": .int(Int64(count)),
            "minScale": .double(minScale),
            "maxScale": .double(maxScale),
            "instanceKind": .string(canonicalKind),
            "placementHashHex": .string(evalResult.placementHashHex),
            "instanceCount": .int(Int64(evalResult.distributedPoints.count)),
            "evaluatedVertexCount": .int(Int64(evalResult.mesh.vertexCount)),
            "evaluatedFaceCount": .int(Int64(evalResult.mesh.faceCount)),
            "evaluatedTriangleCount": .int(Int64(evaluatedTriangleCount)),
            "diagnostics": .array(evalResult.diagnostics.map(JSONValue.from))
        ]))
    }

    private func handleGeoNodesCreateNoiseDisplace(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let (obj, _, baseMesh) = try resolveMeshObject(objIdent, in: snapshot)

        let seed = args["seed"]?.intValue ?? 42
        let scale = args["scale"]?.doubleValue ?? 1.5
        let amplitude = args["amplitude"]?.doubleValue ?? 0.25
        let detail = args["detail"]?.intValue ?? 3

        guard scale.isFinite, scale > 0.0 else {
            throw MCPToolError(
                code: "INVALID_NOISE_SCALE",
                message: "Noise scale must be finite and greater than 0.",
                suggestedAction: "Provide a positive finite 'scale' (e.g. 1.5)."
            )
        }
        guard amplitude.isFinite else {
            throw MCPToolError(
                code: "INVALID_NOISE_AMPLITUDE",
                message: "Noise amplitude must be finite.",
                suggestedAction: "Provide a finite 'amplitude' in meters (e.g. 0.25)."
            )
        }
        guard (1...8).contains(detail) else {
            throw MCPToolError(
                code: "INVALID_NOISE_DETAIL",
                message: "Noise detail must be between 1 and 8 (got \(detail)).",
                suggestedAction: "Provide an integer detail in 1...8."
            )
        }

        let graph = GeometryNodeGraph.makeNoiseDisplacePreset(
            seed: seed,
            scale: scale,
            amplitude: amplitude,
            detail: detail
        )

        let evalResult = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: baseMesh).get()

        _ = try await host.applyCommand(
            .setGeometryGraph(objectID: obj.id, graph: graph),
            label: "Attach Noise Displace Geometry Nodes"
        )

        let evaluatedTriangleCount = ModifierStackEvaluator.derivedTriangleCount(of: evalResult.mesh)

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "graphID": .string(graph.id.uuidString),
            "graphName": .string(graph.name),
            "nodeCount": .int(Int64(graph.nodes.count)),
            "linkCount": .int(Int64(graph.links.count)),
            "seed": .int(Int64(seed)),
            "scale": .double(scale),
            "amplitude": .double(amplitude),
            "detail": .int(Int64(detail)),
            "evaluatedVertexCount": .int(Int64(evalResult.mesh.vertexCount)),
            "evaluatedFaceCount": .int(Int64(evalResult.mesh.faceCount)),
            "evaluatedTriangleCount": .int(Int64(evaluatedTriangleCount)),
            "evaluatedBounds": .from(evalResult.mesh.bounds),
            "diagnostics": .array(evalResult.diagnostics.map(JSONValue.from))
        ]))
    }

    private func handleGeoNodesClear(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objIdent = try requireString("object", in: args)
        let (obj, _, _) = try resolveMeshObject(objIdent, in: snapshot)

        let previousGraph = obj.kind.meshData?.geometryGraph
        _ = try await host.applyCommand(
            .setGeometryGraph(objectID: obj.id, graph: nil),
            label: "Remove Geometry Nodes"
        )

        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "hadGeometryGraph": .bool(previousGraph != nil),
            "clearedGraphName": previousGraph.map { .string($0.name) } ?? .null
        ]))
    }

    private func handleShaderNodesCreatePreset(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let rawPreset = try requireString("preset", in: args).trimmingCharacters(in: .whitespacesAndNewlines)

        let canonicalPreset: String
        switch rawPreset.lowercased() {
        case "marble":
            canonicalPreset = "marble"
        case "voronoi", "cellular", "alien":
            canonicalPreset = "voronoi"
        case "wood", "woodgrain":
            canonicalPreset = "wood"
        case "brushedmetal", "metal":
            canonicalPreset = "brushedMetal"
        case "checker":
            canonicalPreset = "checker"
        default:
            throw MCPToolError(
                code: "INVALID_SHADER_PRESET",
                message: "Unknown shader node preset '\(rawPreset)'.",
                suggestedAction: "Use 'marble', 'voronoi', 'wood', 'brushedMetal', or 'checker'."
            )
        }

        let resolution = args["resolution"]?.intValue ?? 256
        guard (16...2048).contains(resolution) else {
            throw MCPToolError(
                code: "INVALID_RESOLUTION",
                message: "Procedural shader bake resolution must be between 16 and 2048 (got \(resolution)).",
                suggestedAction: "Provide an integer resolution in 16...2048 (default 256)."
            )
        }

        // Validate optional object assignment up front before mutating document state
        var targetObject: SceneObject? = nil
        if let objIdent = args["object"]?.stringValue, !objIdent.isEmpty {
            let (obj, _, _) = try resolveMeshObject(objIdent, in: snapshot)
            targetObject = obj
        }
        let slot = max(0, args["slot"]?.intValue ?? 0)

        let graph = ShaderNodeGraph.makePreset(canonicalPreset)
        let customName = args["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Resolve existing material to update, or create a new MaterialResource
        var material: MaterialResource
        let createdNewMaterial: Bool
        if let matIdent = args["material"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
           !matIdent.isEmpty {
            if let existing = try? resolveMaterial(matIdent, in: snapshot) {
                material = existing
                createdNewMaterial = false
                if let customName, !customName.isEmpty {
                    material.name = customName
                }
            } else if MaterialID(uuidString: matIdent) != nil {
                let available = snapshot.materials.values.map(\.name).sorted().joined(separator: ", ")
                throw MCPToolError(
                    code: "MATERIAL_NOT_FOUND",
                    message: "Material '\(matIdent)' was not found.",
                    suggestedAction: available.isEmpty ? "Omit 'material' or pass a name to create a new procedural material." : "Available materials: \(available)."
                )
            } else {
                let matName = (customName?.isEmpty == false) ? customName! : matIdent
                material = MaterialResource(name: matName)
                createdNewMaterial = true
            }
        } else {
            let matName = (customName?.isEmpty == false) ? customName! : graph.name
            material = MaterialResource(name: matName)
            createdNewMaterial = true
        }

        // Compile to MSL and bake procedural baseColor + metallicRoughness PNG textures
        let compiledMSL = try ShaderGraphCompiler.compileToMSL(graph: graph).get()
        let baked = try ShaderGraphCompiler.bakeProceduralMaps(graph: graph, width: resolution, height: resolution).get()

        let baseColorImage = ImageResource(
            name: "\(material.name)_\(canonicalPreset)_baseColor.png",
            format: .png,
            width: resolution,
            height: resolution,
            encodedBytes: baked.baseColorPNG
        )
        let metallicRoughnessImage = ImageResource(
            name: "\(material.name)_\(canonicalPreset)_metallicRoughness.png",
            format: .png,
            width: resolution,
            height: resolution,
            encodedBytes: baked.metallicRoughnessPNG
        )

        _ = try await host.applyCommand(.addImage(image: baseColorImage), label: "Embed Procedural Base Color Texture")
        _ = try await host.applyCommand(.addImage(image: metallicRoughnessImage), label: "Embed Procedural Metallic-Roughness Texture")

        material.shaderGraph = graph
        material.baseColorFactor = SIMD4<Double>(1.0, 1.0, 1.0, 1.0)
        material.metallicFactor = 1.0
        material.roughnessFactor = 1.0
        material.baseColorTexture = TextureBinding(imageID: baseColorImage.id)
        material.metallicRoughnessTexture = TextureBinding(imageID: metallicRoughnessImage.id)

        if createdNewMaterial {
            _ = try await host.applyCommand(.createMaterial(material: material), label: "Create Procedural Shader Material")
        } else {
            _ = try await host.applyCommand(.updateMaterial(material: material), label: "Update Procedural Shader Material")
        }

        if let targetObject {
            _ = try await host.applyCommand(
                .assignMaterial(objectID: targetObject.id, slotIndex: slot, materialID: material.id),
                label: "Assign Procedural Shader Material"
            )
        }

        var response: [String: JSONValue] = [
            "materialID": .string(material.id.uuidString),
            "materialName": .string(material.name),
            "preset": .string(canonicalPreset),
            "graphID": .string(graph.id.uuidString),
            "graphName": .string(graph.name),
            "nodeCount": .int(Int64(graph.nodes.count)),
            "linkCount": .int(Int64(graph.links.count)),
            "resolution": .int(Int64(resolution)),
            "compiledMSLLength": .int(Int64(compiledMSL.count)),
            "baseColorImageID": .string(baseColorImage.id.uuidString),
            "baseColorSHA256": .string(baseColorImage.sha256),
            "baseColorByteCount": .int(Int64(baseColorImage.encodedBytes.count)),
            "metallicRoughnessImageID": .string(metallicRoughnessImage.id.uuidString),
            "metallicRoughnessSHA256": .string(metallicRoughnessImage.sha256),
            "metallicRoughnessByteCount": .int(Int64(metallicRoughnessImage.encodedBytes.count)),
            "imageDigests": .object([
                "baseColor": .string(baseColorImage.sha256),
                "metallicRoughness": .string(metallicRoughnessImage.sha256)
            ]),
            "defaultMetallic": .double(baked.defaultMetallic),
            "defaultRoughness": .double(baked.defaultRoughness),
            "createdNewMaterial": .bool(createdNewMaterial)
        ]

        if let targetObject {
            response["assignedObjectID"] = .string(targetObject.id.uuidString)
            response["assignedObjectName"] = .string(targetObject.name)
            response["assignedSlot"] = .int(Int64(slot))
        }

        return .json(.object(response))
    }

    private func handleNodeGraphValidate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()

        // 1. Validate an object's attached geometryGraph
        if let objIdent = args["object"]?.stringValue, !objIdent.isEmpty {
            let (obj, _, _) = try resolveMeshObject(objIdent, in: snapshot)
            guard let graph = obj.kind.meshData?.geometryGraph else {
                throw MCPToolError(
                    code: "NO_GEOMETRY_GRAPH",
                    message: "Object '\(obj.name)' does not have an attached geometry node graph.",
                    suggestedAction: "Attach one with geo_nodes_create_scatter or geo_nodes_create_noise_displace."
                )
            }
            let nodeNames = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.name) })
            let nodeKeys = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.id.uuidString) })
            return formatNodeGraphValidationResult(
                result: graph.topologicalOrder(),
                source: "geometryGraph",
                nodeCount: graph.nodes.count,
                linkCount: graph.links.count,
                nodeNames: nodeNames,
                nodeKeys: nodeKeys,
                extraFields: [
                    "objectID": .string(obj.id.uuidString),
                    "objectName": .string(obj.name),
                    "graphID": .string(graph.id.uuidString),
                    "graphName": .string(graph.name)
                ]
            )
        }

        // 2. Validate a material's attached shaderGraph
        if let matIdent = args["material"]?.stringValue, !matIdent.isEmpty {
            let mat = try resolveMaterial(matIdent, in: snapshot)
            guard let graph = mat.shaderGraph else {
                throw MCPToolError(
                    code: "NO_SHADER_GRAPH",
                    message: "Material '\(mat.name)' does not have an attached shader node graph.",
                    suggestedAction: "Attach one with shader_nodes_create_preset."
                )
            }
            let nodeNames = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.name) })
            let nodeKeys = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0.id.uuidString) })
            return formatNodeGraphValidationResult(
                result: graph.topologicalOrder(),
                source: "shaderGraph",
                nodeCount: graph.nodes.count,
                linkCount: graph.links.count,
                nodeNames: nodeNames,
                nodeKeys: nodeKeys,
                extraFields: [
                    "materialID": .string(mat.id.uuidString),
                    "materialName": .string(mat.name),
                    "graphID": .string(graph.id.uuidString),
                    "graphName": .string(graph.name)
                ]
            )
        }

        // 3. Validate a custom JSON graph ({ nodes: [...], links: [...] } either nested in 'graph' or top-level)
        let graphObj = args["graph"]?.objectValue
        let rawNodes = graphObj?["nodes"]?.arrayValue ?? args["nodes"]?.arrayValue
        let rawLinks = graphObj?["links"]?.arrayValue ?? args["links"]?.arrayValue

        guard rawNodes != nil || rawLinks != nil else {
            throw MCPToolError(
                code: "MISSING_VALIDATION_TARGET",
                message: "Specify 'object', 'material', or custom 'nodes'/'links' (or 'graph': {nodes, links}) to validate.",
                suggestedAction: "Provide 'object', 'material', or custom JSON {nodes: [...], links: [...]}."
            )
        }

        var nodeIDs: [NodeID] = []
        var nodeNames: [NodeID: String] = [:]
        var nodeKeys: [NodeID: String] = [:]
        var keyToNodeID: [String: NodeID] = [:]

        if let rawNodes {
            nodeIDs.reserveCapacity(rawNodes.count)
            for (idx, item) in rawNodes.enumerated() {
                if let label = item.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
                    let nid = NodeID(uuidString: label) ?? NodeID()
                    nodeIDs.append(nid)
                    nodeNames[nid] = label
                    nodeKeys[nid] = label
                    keyToNodeID[label] = nid
                } else if let obj = item.objectValue {
                    let idStr = obj["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let nameStr = obj["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let primaryKey = (idStr?.isEmpty == false) ? idStr! : (nameStr?.isEmpty == false ? nameStr! : "")
                    guard !primaryKey.isEmpty else {
                        throw MCPToolError(
                            code: "INVALID_CUSTOM_NODE",
                            message: "Custom node at index \(idx) requires a non-empty 'id' or 'name'."
                        )
                    }
                    let displayName = (nameStr?.isEmpty == false) ? nameStr! : primaryKey
                    let nid = idStr.flatMap(NodeID.init(uuidString:)) ?? NodeID()
                    nodeIDs.append(nid)
                    nodeNames[nid] = displayName
                    nodeKeys[nid] = primaryKey
                    if let idStr, !idStr.isEmpty {
                        keyToNodeID[idStr] = nid
                    }
                    if let nameStr, !nameStr.isEmpty, keyToNodeID[nameStr] == nil {
                        keyToNodeID[nameStr] = nid
                    }
                } else {
                    throw MCPToolError(
                        code: "INVALID_CUSTOM_NODE",
                        message: "Custom node at index \(idx) must be a string or an object with 'id' and/or 'name'."
                    )
                }
            }
        }

        let linksArray = rawLinks ?? []
        var parsedLinks: [NodeLink] = []
        parsedLinks.reserveCapacity(linksArray.count)

        for (idx, item) in linksArray.enumerated() {
            guard let obj = item.objectValue else {
                throw MCPToolError(
                    code: "INVALID_CUSTOM_LINK",
                    message: "Custom link at index \(idx) must be an object."
                )
            }
            let fromKey = (obj["fromNodeID"]?.stringValue ?? obj["fromNode"]?.stringValue ?? obj["from"]?.stringValue)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let toKey = (obj["toNodeID"]?.stringValue ?? obj["toNode"]?.stringValue ?? obj["to"]?.stringValue)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let fromKey, !fromKey.isEmpty, let toKey, !toKey.isEmpty else {
                throw MCPToolError(
                    code: "INVALID_CUSTOM_LINK",
                    message: "Custom link at index \(idx) requires non-empty source ('fromNodeID'/'from') and target ('toNodeID'/'to') node identifiers."
                )
            }

            let fromSocket = obj["fromSocket"]?.stringValue ?? obj["fromPort"]?.stringValue ?? obj["output"]?.stringValue ?? "Out"
            let toSocket = obj["toSocket"]?.stringValue ?? obj["toPort"]?.stringValue ?? obj["input"]?.stringValue ?? "In"

            let fromID: NodeID
            if let existing = keyToNodeID[fromKey] {
                fromID = existing
            } else if rawNodes == nil {
                let nid = NodeID(uuidString: fromKey) ?? NodeID()
                nodeIDs.append(nid)
                nodeNames[nid] = fromKey
                nodeKeys[nid] = fromKey
                keyToNodeID[fromKey] = nid
                fromID = nid
            } else {
                throw MCPToolError(
                    code: "UNKNOWN_NODE_REFERENCE",
                    message: "Custom link at index \(idx) references unknown source node '\(fromKey)'.",
                    suggestedAction: "Ensure every link's source node is listed in 'nodes'."
                )
            }

            let toID: NodeID
            if let existing = keyToNodeID[toKey] {
                toID = existing
            } else if rawNodes == nil {
                let nid = NodeID(uuidString: toKey) ?? NodeID()
                nodeIDs.append(nid)
                nodeNames[nid] = toKey
                nodeKeys[nid] = toKey
                keyToNodeID[toKey] = nid
                toID = nid
            } else {
                throw MCPToolError(
                    code: "UNKNOWN_NODE_REFERENCE",
                    message: "Custom link at index \(idx) references unknown target node '\(toKey)'.",
                    suggestedAction: "Ensure every link's target node is listed in 'nodes'."
                )
            }

            parsedLinks.append(NodeLink(
                fromNodeID: fromID,
                fromSocket: fromSocket,
                toNodeID: toID,
                toSocket: toSocket
            ))
        }

        let topoResult = NodeGraphTopology.topologicalOrder(
            nodeIDs: nodeIDs,
            nodeNames: nodeNames,
            links: parsedLinks
        )

        return formatNodeGraphValidationResult(
            result: topoResult,
            source: "custom",
            nodeCount: nodeIDs.count,
            linkCount: parsedLinks.count,
            nodeNames: nodeNames,
            nodeKeys: nodeKeys
        )
    }

    private func formatNodeGraphValidationResult(
        result: Result<[NodeID], NodeGraphCycleError>,
        source: String,
        nodeCount: Int,
        linkCount: Int,
        nodeNames: [NodeID: String],
        nodeKeys: [NodeID: String],
        extraFields: [String: JSONValue] = [:]
    ) -> MCPToolCallResult {
        var payload = extraFields
        payload["source"] = .string(source)
        payload["nodeCount"] = .int(Int64(nodeCount))
        payload["linkCount"] = .int(Int64(linkCount))

        switch result {
        case .success(let order):
            payload["isValid"] = .bool(true)
            payload["topologicalOrder"] = .array(order.map { .string(nodeNames[$0] ?? $0.uuidString) })
            payload["topologicalOrderIDs"] = .array(order.map { .string(nodeKeys[$0] ?? $0.uuidString) })
            payload["cyclePorts"] = .array([])
        case .failure(let cycleError):
            payload["isValid"] = .bool(false)
            payload["topologicalOrder"] = .array([])
            payload["cycleNodeIDs"] = .array(cycleError.cycleNodeIDs.map { .string(nodeKeys[$0] ?? $0.uuidString) })
            payload["cyclePorts"] = .array(cycleError.cyclePorts.map { .string($0) })
            payload["message"] = .string(cycleError.message)
        }

        return .json(.object(payload))
    }

    private func handleShaderNodesInspectMSL(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let matIdent = try requireString("material", in: args)
        let material = try resolveMaterial(matIdent, in: snapshot)

        guard let graph = material.shaderGraph else {
            throw MCPToolError(
                code: "NO_SHADER_GRAPH",
                message: "Material '\(material.name)' does not have an attached shader node graph.",
                suggestedAction: "Create or attach a shader graph first with shader_nodes_create_preset."
            )
        }

        let msl = try ShaderGraphCompiler.compileToMSL(graph: graph).get()

        return .json(.object([
            "materialID": .string(material.id.uuidString),
            "materialName": .string(material.name),
            "graphID": .string(graph.id.uuidString),
            "graphName": .string(graph.name),
            "nodeCount": .int(Int64(graph.nodes.count)),
            "linkCount": .int(Int64(graph.links.count)),
            "mslLength": .int(Int64(msl.count)),
            "msl": .string(msl)
        ]))
    }

    // MARK: - Resolution & Parsing Helpers

    private func requireString(_ key: String, in args: [String: JSONValue]) throws -> String {
        guard let value = args[key]?.stringValue, !value.isEmpty else {
            throw MCPToolError(code: "MISSING_PARAM", message: "Required string parameter '\(key)' is missing or empty.")
        }
        return value
    }

    private func requireDouble(_ key: String, in args: [String: JSONValue]) throws -> Double {
        guard let value = args[key]?.doubleValue else {
            throw MCPToolError(code: "MISSING_PARAM", message: "Required numeric parameter '\(key)' is missing or invalid.")
        }
        return value
    }

    private func requireInt(_ key: String, in args: [String: JSONValue]) throws -> Int {
        guard let value = args[key]?.intValue else {
            throw MCPToolError(code: "MISSING_PARAM", message: "Required integer parameter '\(key)' is missing or invalid.")
        }
        return value
    }

    private func resolvePathURL(_ path: String) -> URL {
        let expanded = NSString(string: path).expandingTildeInPath
        return URL(fileURLWithPath: expanded)
    }

    private func resolveObject(_ identifier: String, in snapshot: DocumentSnapshot) throws -> SceneObject {
        if let oid = ObjectID(uuidString: identifier), let obj = snapshot.objects[oid] {
            return obj
        }
        for oid in snapshot.objectOrder {
            if let obj = snapshot.objects[oid], obj.name == identifier {
                return obj
            }
        }
        let lowered = identifier.lowercased()
        for oid in snapshot.objectOrder {
            if let obj = snapshot.objects[oid], obj.name.lowercased() == lowered {
                return obj
            }
        }
        let available = snapshot.objectOrder.compactMap { snapshot.objects[$0]?.name }.joined(separator: ", ")
        throw MCPToolError(
            code: "OBJECT_NOT_FOUND",
            message: "Object '\(identifier)' was not found.",
            suggestedAction: available.isEmpty ? "Scene has no objects. Add one with object_add_primitive." : "Available objects: \(available)."
        )
    }

    private func resolveMeshObject(_ identifier: String, in snapshot: DocumentSnapshot) throws -> (SceneObject, MeshID, MeshHandle) {
        let obj = try resolveObject(identifier, in: snapshot)
        guard case .mesh(let mData) = obj.kind else {
            throw MCPToolError(
                code: "NOT_A_MESH",
                message: "Object '\(obj.name)' is not a mesh object.",
                suggestedAction: "Choose a mesh object from scene_inspect."
            )
        }
        guard let mesh = snapshot.meshes[mData.meshID] else {
            throw MCPToolError(code: "MESH_NOT_FOUND", message: "Mesh data \(mData.meshID.uuidString) for '\(obj.name)' is missing.")
        }
        return (obj, mData.meshID, mesh)
    }

    private func resolveMaterial(_ identifier: String, in snapshot: DocumentSnapshot) throws -> MaterialResource {
        if let mid = MaterialID(uuidString: identifier), let mat = snapshot.materials[mid] {
            return mat
        }
        for mid in snapshot.materials.keys.sorted() {
            if let mat = snapshot.materials[mid], mat.name == identifier {
                return mat
            }
        }
        let lowered = identifier.lowercased()
        for mid in snapshot.materials.keys.sorted() {
            if let mat = snapshot.materials[mid], mat.name.lowercased() == lowered {
                return mat
            }
        }
        let available = snapshot.materials.values.map(\.name).sorted().joined(separator: ", ")
        throw MCPToolError(
            code: "MATERIAL_NOT_FOUND",
            message: "Material '\(identifier)' was not found.",
            suggestedAction: available.isEmpty ? "Create one first with material_create." : "Available materials: \(available)."
        )
    }

    private func resolveClip(_ identifier: String?, in snapshot: DocumentSnapshot) throws -> AnimationClip {
        if let identifier, !identifier.isEmpty {
            if let cid = ClipID(uuidString: identifier), let clip = snapshot.clips[cid] {
                return clip
            }
            for cid in snapshot.clips.keys.sorted() {
                if let clip = snapshot.clips[cid], clip.name == identifier || clip.name.lowercased() == identifier.lowercased() {
                    return clip
                }
            }
            throw MCPToolError(
                code: "CLIP_NOT_FOUND",
                message: "Animation clip '\(identifier)' was not found.",
                suggestedAction: "Create a clip with clip_create or inspect clips with scene_inspect."
            )
        }
        if let active = snapshot.renderSettings.activeClipID, let clip = snapshot.clips[active] {
            return clip
        }
        if let first = snapshot.clips.keys.sorted().first.flatMap({ snapshot.clips[$0] }) {
            return first
        }
        throw MCPToolError(
            code: "NO_CLIPS",
            message: "Scene has no animation clips.",
            suggestedAction: "Create one first with clip_create."
        )
    }

    private func resolveModifier(args: [String: JSONValue], on obj: SceneObject, defaultToLast: Bool) throws -> ModifierSpec {
        guard case .mesh(let mData) = obj.kind else {
            throw MCPToolError(code: "NOT_A_MESH", message: "Object '\(obj.name)' is not a mesh.")
        }
        guard !mData.modifiers.isEmpty else {
            throw MCPToolError(code: "NO_MODIFIERS", message: "Object '\(obj.name)' has no modifiers.")
        }
        if let idStr = args["modifierID"]?.stringValue, let mid = ModifierID(uuidString: idStr) {
            if let mod = mData.modifiers.first(where: { $0.id == mid }) {
                return mod
            }
            throw MCPToolError(code: "MODIFIER_NOT_FOUND", message: "Modifier ID '\(idStr)' not found on '\(obj.name)'.")
        }
        if let nameStr = args["modifierName"]?.stringValue {
            if let mod = mData.modifiers.first(where: { $0.name == nameStr || $0.name.lowercased() == nameStr.lowercased() }) {
                return mod
            }
            let available = mData.modifiers.map(\.name).joined(separator: ", ")
            throw MCPToolError(
                code: "MODIFIER_NOT_FOUND",
                message: "Modifier '\(nameStr)' not found on '\(obj.name)'.",
                suggestedAction: "Available modifiers: \(available)."
            )
        }
        if defaultToLast, let last = mData.modifiers.last {
            return last
        }
        throw MCPToolError(code: "MISSING_MODIFIER_SELECTOR", message: "Specify modifierID or modifierName.")
    }

    private func parsePrimitiveKind(_ rawKind: String, args: [String: JSONValue]) throws -> PrimitiveKind {
        switch rawKind.lowercased() {
        case "cube", "box":
            let size: SIMD3<Double>
            if let v = args["size"]?.vec3Value {
                size = v
            } else if let s = args["size"]?.doubleValue {
                size = SIMD3<Double>(s, s, s)
            } else {
                size = SIMD3<Double>(2, 2, 2)
            }
            return .cube(size: size)
        case "plane":
            let defaultSize = args["size"]?.doubleValue ?? 2.0
            let w = args["width"]?.doubleValue ?? defaultSize
            let d = args["depth"]?.doubleValue ?? defaultSize
            let sx = UInt32(max(1, args["segX"]?.intValue ?? args["segments"]?.intValue ?? 1))
            let sz = UInt32(max(1, args["segZ"]?.intValue ?? args["segments"]?.intValue ?? 1))
            return .plane(width: w, depth: d, segX: sx, segZ: sz)
        case "uvsphere", "sphere":
            let radius = args["radius"]?.doubleValue ?? 1.0
            let segs = UInt32(max(3, args["segments"]?.intValue ?? 32))
            let rings = UInt32(max(2, args["rings"]?.intValue ?? 16))
            return .uvSphere(radius: radius, segments: segs, rings: rings)
        case "cylinder":
            let radius = args["radius"]?.doubleValue ?? 1.0
            let height = args["height"]?.doubleValue ?? 2.0
            let segs = UInt32(max(3, args["segments"]?.intValue ?? 32))
            let capEnds = args["capEnds"]?.boolValue ?? true
            return .cylinder(radius: radius, height: height, segments: segs, capEnds: capEnds)
        case "cone":
            let rb = args["radiusBottom"]?.doubleValue ?? args["radius"]?.doubleValue ?? 1.0
            let rt = args["radiusTop"]?.doubleValue ?? 0.0
            let height = args["height"]?.doubleValue ?? 2.0
            let segs = UInt32(max(3, args["segments"]?.intValue ?? 32))
            let capEnds = args["capEnds"]?.boolValue ?? true
            return .cone(radiusBottom: rb, radiusTop: rt, height: height, segments: segs, capEnds: capEnds)
        case "torus":
            let major = args["majorRadius"]?.doubleValue ?? args["radius"]?.doubleValue ?? 1.0
            let minor = args["minorRadius"]?.doubleValue ?? 0.25
            let majorSeg = UInt32(max(3, args["segments"]?.intValue ?? 32))
            let minorSeg = UInt32(max(3, args["minorSegments"]?.intValue ?? 16))
            return .torus(majorRadius: major, minorRadius: minor, majorSegments: majorSeg, minorSegments: minorSeg)
        default:
            throw MCPToolError(
                code: "INVALID_PRIMITIVE",
                message: "Unknown primitive kind '\(rawKind)'.",
                suggestedAction: "Use cube, plane, uvSphere, cylinder, cone, or torus."
            )
        }
    }

    private func parseTransform(from args: [String: JSONValue]) throws -> Transform {
        let translation = args["translation"]?.vec3Value ?? .zero
        let rotation = args["rotationDegrees"]?.vec3Value.map { Quatd.fromEulerXYZDegrees($0) } ?? .identity
        let scale: SIMD3<Double>
        if let sVal = args["scale"] {
            scale = try parseScaleVec3(sVal)
        } else {
            scale = SIMD3<Double>(1, 1, 1)
        }
        return Transform(translation: translation, rotation: rotation, scale: scale)
    }

    private func parseScaleVec3(_ value: JSONValue) throws -> SIMD3<Double> {
        if let v = value.vec3Value { return v }
        if let s = value.doubleValue { return SIMD3<Double>(s, s, s) }
        throw MCPToolError(code: "INVALID_SCALE", message: "Scale must be [sx,sy,sz] or a single positive/non-zero number.")
    }

    private func parseAxis(_ raw: String) -> Axis3D {
        switch raw.lowercased() {
        case "x": return .x
        case "y": return .y
        case "z": return .z
        default: return .y
        }
    }

    private func parseShadingMode(_ raw: String?) throws -> ShadingMode {
        guard let raw else { return .sceneLit }
        guard let mode = ShadingMode(rawValue: raw) else {
            throw MCPToolError(
                code: "INVALID_SHADING_MODE",
                message: "Unknown shadingMode '\(raw)'.",
                suggestedAction: "Use wireframe, solid, materialPreview, sceneLit, or pathTraced."
            )
        }
        return mode
    }

    private func parseLossCodes(_ value: JSONValue?) -> Set<ExchangeLossCode> {
        guard let arr = value?.arrayValue else { return [] }
        var result = Set<ExchangeLossCode>()
        for item in arr {
            guard let s = item.stringValue?.lowercased() else { continue }
            if s == "all" {
                return Set(ExchangeLossCode.allCases)
            }
            if let code = ExchangeLossCode(rawValue: s) {
                result.insert(code)
            }
        }
        return result
    }

    private func resolveTargetFaces(
        args: [String: JSONValue],
        objectID: ObjectID,
        mesh: MeshHandle,
        selection: SelectionState
    ) throws -> [UInt64] {
        if let explicit = args["faceIDs"]?.arrayValue {
            let ids = explicit.compactMap(\.uint64Value)
            guard !ids.isEmpty else {
                throw MCPToolError(code: "EMPTY_FACE_IDS", message: "faceIDs array is empty.")
            }
            return ids
        }
        if let dir = args["faceDirection"]?.stringValue {
            let tol = args["angleToleranceDegrees"]?.doubleValue ?? 35.0
            let matched = try selectFacesByDirection(mesh: mesh, direction: dir, angleToleranceDegrees: tol)
            guard !matched.isEmpty else {
                throw MCPToolError(code: "NO_MATCHING_FACES", message: "No faces matched direction '\(dir)' within \(tol)°.")
            }
            return matched
        }
        if selection.activeObjectID == objectID && !selection.selectedFaceIDs.isEmpty {
            return Array(selection.selectedFaceIDs).sorted()
        }
        throw MCPToolError(
            code: "NO_FACES_SPECIFIED",
            message: "No faces specified and no active face selection on this object.",
            suggestedAction: "Pass faceDirection (e.g. '+Y') or explicit faceIDs, or call mesh_select_faces first."
        )
    }

    private func selectFacesByDirection(
        mesh: MeshHandle,
        direction: String,
        angleToleranceDegrees: Double
    ) throws -> [UInt64] {
        let normalized = direction.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalized == "ALL" {
            return mesh.faces.map(\.id)
        }
        let targetDir: SIMD3<Double>
        switch normalized {
        case "+X", "X", "RIGHT": targetDir = SIMD3<Double>(1, 0, 0)
        case "-X", "LEFT": targetDir = SIMD3<Double>(-1, 0, 0)
        case "+Y", "Y", "UP", "TOP": targetDir = SIMD3<Double>(0, 1, 0)
        case "-Y", "DOWN", "BOTTOM": targetDir = SIMD3<Double>(0, -1, 0)
        case "+Z", "Z", "FRONT": targetDir = SIMD3<Double>(0, 0, 1)
        case "-Z", "BACK": targetDir = SIMD3<Double>(0, 0, -1)
        default:
            throw MCPToolError(
                code: "INVALID_DIRECTION",
                message: "Unknown face direction '\(direction)'.",
                suggestedAction: "Use +X, -X, +Y, -Y, +Z, -Z, or all."
            )
        }
        let clampedTol = max(0.0, min(180.0, angleToleranceDegrees))
        let cosThreshold = cos(clampedTol * .pi / 180.0)
        var result: [UInt64] = []
        for face in mesh.faces {
            let n = mesh.faceNormal(faceID: face.id)
            if simd_dot(n, targetDir) >= cosThreshold {
                result.append(face.id)
            }
        }
        return result
    }

    private func computeAutoSeamEdgeIDs(for mesh: MeshHandle) -> [UInt64] {
        // Group incident faces per edge using mesh corners
        let corners = mesh.corners
        let faces = mesh.faces
        var edgeFaces: [UInt64: [UInt64]] = [:]
        for face in faces {
            let start = Int(face.cornerStart)
            let count = Int(face.cornerCount)
            guard start >= 0 && start + count <= corners.count else { continue }
            for i in start..<(start + count) {
                edgeFaces[corners[i].edgeID, default: []].append(face.id)
            }
        }

        // 1. Mark dihedral angle edges > 45° (cleanly cuts cubes, boxes, extruded props)
        let cosSharp = cos(45.0 * .pi / 180.0)
        var sharpEdges: [UInt64] = []
        for (edgeID, fIDs) in edgeFaces where fIDs.count == 2 {
            let n0 = mesh.faceNormal(faceID: fIDs[0])
            let n1 = mesh.faceNormal(faceID: fIDs[1])
            if simd_dot(n0, n1) < cosSharp {
                sharpEdges.append(edgeID)
            }
        }
        if !sharpEdges.isEmpty {
            return sharpEdges.sorted()
        }

        // 2. Smooth closed mesh fallback: mark meridian edges along -Z where x crosses 0
        let center = mesh.bounds.center
        var meridianEdges: [UInt64] = []
        for edge in mesh.edges {
            guard let v0 = mesh.findVertex(id: edge.v0), let v1 = mesh.findVertex(id: edge.v1) else { continue }
            let midX = ((v0.position.x + v1.position.x) * 0.5) - center.x
            let midZ = ((v0.position.z + v1.position.z) * 0.5) - center.z
            if midZ <= 0.0 && abs(midX) <= max(0.05, mesh.bounds.extents.x * 0.15) {
                meridianEdges.append(edge.id)
            }
        }
        return meridianEdges.sorted()
    }

    private func makeMaterialPreset(_ rawPreset: String) throws -> MaterialResource {
        switch rawPreset {
        case "brushedAluminum":
            return MaterialResource(
                name: "Brushed Aluminum",
                baseColorFactor: SIMD4<Double>(0.85, 0.87, 0.89, 1.0),
                metallicFactor: 0.95,
                roughnessFactor: 0.28
            )
        case "clearcoatRed":
            return MaterialResource(
                name: "Clearcoat Red",
                baseColorFactor: SIMD4<Double>(0.72, 0.04, 0.04, 1.0),
                metallicFactor: 0.15,
                roughnessFactor: 0.22,
                clearcoatFactor: 1.0,
                clearcoatRoughness: 0.06
            )
        case "frostedGlass":
            return MaterialResource(
                name: "Frosted Glass",
                baseColorFactor: SIMD4<Double>(0.92, 0.96, 0.99, 1.0),
                metallicFactor: 0.0,
                roughnessFactor: 0.18,
                transmissionFactor: 0.88,
                ior: 1.52
            )
        case "matteCeramic":
            return MaterialResource(
                name: "Matte Ceramic",
                baseColorFactor: SIMD4<Double>(0.88, 0.86, 0.82, 1.0),
                metallicFactor: 0.0,
                roughnessFactor: 0.62,
                clearcoatFactor: 0.15,
                clearcoatRoughness: 0.25
            )
        case "warmOak":
            return MaterialResource(
                name: "Warm Oak",
                baseColorFactor: SIMD4<Double>(0.42, 0.24, 0.11, 1.0),
                metallicFactor: 0.0,
                roughnessFactor: 0.58
            )
        case "darkStone":
            return MaterialResource(
                name: "Dark Stone",
                baseColorFactor: SIMD4<Double>(0.16, 0.17, 0.18, 1.0),
                metallicFactor: 0.0,
                roughnessFactor: 0.78
            )
        case "gold":
            return MaterialResource(
                name: "Gold",
                baseColorFactor: SIMD4<Double>(0.95, 0.76, 0.28, 1.0),
                metallicFactor: 1.0,
                roughnessFactor: 0.18
            )
        case "chrome":
            return MaterialResource(
                name: "Chrome",
                baseColorFactor: SIMD4<Double>(0.95, 0.96, 0.98, 1.0),
                metallicFactor: 1.0,
                roughnessFactor: 0.05
            )
        default:
            throw MCPToolError(
                code: "INVALID_MATERIAL_PRESET",
                message: "Unknown material preset '\(rawPreset)'.",
                suggestedAction: "Use brushedAluminum, clearcoatRed, frostedGlass, matteCeramic, warmOak, darkStone, gold, or chrome."
            )
        }
    }

    // MARK: - V1.8 Cinema Area Lights & Post-Processing Handlers

    private func handleAddAreaLight(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let position = args["position"]?.vec3Value ?? SIMD3<Double>(3.0, 3.8, 3.0)
        let target = args["target"]?.vec3Value ?? .zero
        let width = max(0.05, args["width"]?.doubleValue ?? 2.0)
        let height = max(0.05, args["height"]?.doubleValue ?? 1.5)
        let color = args["color"]?.vec3Value ?? SIMD3<Double>(1.0, 0.98, 0.95)
        let intensity = max(0.0, args["intensity"]?.doubleValue ?? 18.0)
        let range = args["range"]?.doubleValue
        let castsShadows = args["castsShadows"]?.boolValue ?? true

        let lightTransform = CameraMath.cameraWorldTransform(eye: position, target: target)
        let lightID = ObjectID()
        let lightName = args["name"]?.stringValue ?? makeUniqueName(base: "Area Softbox", in: snapshot)
        let lightObj = SceneObject(
            id: lightID,
            name: lightName,
            collectionID: snapshot.rootCollectionID,
            parentID: nil,
            childOrder: snapshot.objectOrder.count,
            transform: lightTransform,
            viewportVisible: true,
            renderVisible: true,
            locked: false,
            kind: .light(LightData(
                kind: .area(width: width, height: height),
                color: color,
                intensity: intensity,
                range: range,
                castsShadows: castsShadows
            ))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(.addObject(object: lightObj), label: "Add Area Light")
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(lightID.uuidString),
            "name": .string(lightName),
            "lightKind": .string("area"),
            "width": .double(width),
            "height": .double(height),
            "intensity": .double(intensity),
            "position": .from(position),
            "target": .from(target),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleConfigurePostProcess(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var env = snapshot.environment
        if let preset = args["preset"]?.stringValue?.lowercased() {
            switch preset {
            case "cinema", "studio", "on":
                env.postProcess = .studioCinema
            case "off", "none", "reset":
                env.postProcess = PostProcessSettings()
            default:
                throw MCPToolError(code: "INVALID_PRESET", message: "Unknown post-process preset '\(preset)'.", suggestedAction: "Use 'cinema' or 'off'.")
            }
        }
        if let v = args["ssaoEnabled"]?.boolValue { env.postProcess.ssaoEnabled = v }
        if let v = args["ssaoIntensity"]?.doubleValue { env.postProcess.ssaoIntensity = max(0.0, min(2.0, v)) }
        if let v = args["ssaoRadius"]?.doubleValue { env.postProcess.ssaoRadius = max(0.05, min(4.0, v)) }
        if let v = args["bloomEnabled"]?.boolValue { env.postProcess.bloomEnabled = v }
        if let v = args["bloomThreshold"]?.doubleValue { env.postProcess.bloomThreshold = max(0.1, min(10.0, v)) }
        if let v = args["bloomIntensity"]?.doubleValue { env.postProcess.bloomIntensity = max(0.0, min(2.0, v)) }
        if let v = args["fxaaEnabled"]?.boolValue { env.postProcess.fxaaEnabled = v }
        if let v = args["vignetteIntensity"]?.doubleValue { env.postProcess.vignetteIntensity = max(0.0, min(1.0, v)) }
        if let tmStr = args["toneMapper"]?.stringValue?.lowercased() {
            guard let parsedTM = ToneMapperMode(rawValue: tmStr) else {
                throw MCPToolError(code: "INVALID_TONE_MAPPER", message: "Unknown toneMapper '\(tmStr)'.", suggestedAction: "Use 'aces', 'agx', or 'neutral'.")
            }
            env.postProcess.toneMapper = parsedTM
        }
        if let v = args["anamorphicGlare"]?.doubleValue { env.postProcess.anamorphicGlare = max(0.0, min(1.0, v)) }
        if let v = args["chromaticAberration"]?.doubleValue { env.postProcess.chromaticAberration = max(0.0, min(1.0, v)) }
        if let lookStr = args["colorLook"]?.stringValue {
            guard let parsedLook = ColorGradeLook(rawValue: lookStr) else {
                throw MCPToolError(code: "INVALID_COLOR_LOOK", message: "Unknown colorLook '\(lookStr)'.", suggestedAction: "Use 'neutral', 'kodak2383', 'bleachBypass', 'cyberNoir', 'vintageSepia', 'fujiVelvia', 'moonlightTeal', or 'goldenHour'.")
            }
            env.postProcess.colorLook = parsedLook
        }
        if let v = args["filmGrain"]?.doubleValue { env.postProcess.filmGrain = max(0.0, min(1.0, v)) }
        if let ev = args["exposureStops"]?.doubleValue { env.exposureStops = max(-6.0, min(6.0, ev)) }

        let (updatedSnap, _, _) = try await host.applyCommand(.updateEnvironment(env), label: "Configure Post-Process")
        let hist = await host.readHistorySummary()
        let pp = env.postProcess
        return .json(.object([
            "isActive": .bool(pp.isActive),
            "ssaoEnabled": .bool(pp.ssaoEnabled),
            "ssaoIntensity": .double(pp.ssaoIntensity),
            "ssaoRadius": .double(pp.ssaoRadius),
            "bloomEnabled": .bool(pp.bloomEnabled),
            "bloomThreshold": .double(pp.bloomThreshold),
            "bloomIntensity": .double(pp.bloomIntensity),
            "fxaaEnabled": .bool(pp.fxaaEnabled),
            "vignetteIntensity": .double(pp.vignetteIntensity),
            "toneMapper": .string(pp.toneMapper.rawValue),
            "anamorphicGlare": .double(pp.anamorphicGlare),
            "chromaticAberration": .double(pp.chromaticAberration),
            "colorLook": .string(pp.colorLook.rawValue),
            "filmGrain": .double(pp.filmGrain),
            "exposureStops": .double(env.exposureStops),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V1.9 One-Click Mesh Auto-Repair & 3D Weight Painting Handlers

    private func handleMeshAutoRepair(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let weldTol = args["weldTolerance"]?.doubleValue ?? 1e-5
        let fillHoles = args["fillHoles"]?.boolValue ?? true
        let maxHoleEdges = UInt32(max(3, min(256, args["maxHoleEdges"]?.intValue ?? 32)))
        let recalcNormals = args["recalculateNormals"]?.boolValue ?? true

        let (repaired, report): (MeshHandle, MeshHandle.MeshRepairReport)
        switch baseMesh.autoRepair(
            weldTolerance: weldTol,
            fillHoles: fillHoles,
            maxHoleEdges: maxHoleEdges,
            recalculateNormals: recalcNormals
        ) {
        case .success(let pair):
            repaired = pair.mesh
            report = pair.report
        case .failure(let err):
            throw MCPToolError(code: "AUTO_REPAIR_FAILED", message: err.localizedDescription)
        }

        let (updatedSnap, _, _) = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: repaired, label: "Auto-Repair Mesh"),
            label: "Auto-Repair Mesh"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "weldedVertices": .int(Int64(report.weldedVertices)),
            "removedDegenerateFaces": .int(Int64(report.removedDegenerateFaces)),
            "removedDuplicateFaces": .int(Int64(report.removedDuplicateFaces)),
            "filledHoles": .int(Int64(report.filledHoles)),
            "flippedFaces": .int(Int64(report.flippedFaces)),
            "openBoundaryEdgesAfter": .int(Int64(report.openBoundaryEdgesAfter)),
            "isManifoldAfter": .bool(report.isManifoldAfter),
            "isWatertightAfter": .bool(report.isWatertightAfter),
            "vertexCountAfter": .int(Int64(repaired.vertexCount)),
            "faceCountAfter": .int(Int64(repaired.faceCount)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleRigPaintWeights(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, _, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        guard case .mesh(let mData) = obj.kind,
              let binding = mData.skinBinding,
              let skel = snapshot.skeletons[binding.skeletonID] else {
            throw MCPToolError(
                code: "MESH_NOT_SKINNED",
                message: "Object '\(obj.name)' is not bound to a skeleton.",
                suggestedAction: "Call rig_bind_automatic_weights first."
            )
        }
        let jointArg = try requireString("joint", in: args)
        let jointIndex: Int
        if let idx = Int(jointArg), idx >= 0 && idx < skel.joints.count {
            jointIndex = idx
        } else if let idx = skel.joints.firstIndex(where: { $0.name.caseInsensitiveCompare(jointArg) == .orderedSame }) {
            jointIndex = idx
        } else {
            throw MCPToolError(code: "JOINT_NOT_FOUND", message: "Joint '\(jointArg)' not found on skeleton '\(skel.name)'.")
        }
        guard let center = args["center"]?.vec3Value else {
            throw MCPToolError(code: "INVALID_CENTER", message: "rig_paint_weights requires 'center' as [x, y, z].")
        }
        let radius = max(1e-3, args["radius"]?.doubleValue ?? 0.5)
        let strength = max(0.0, min(1.0, args["strength"]?.doubleValue ?? 0.8))
        let modeStr = (args["mode"]?.stringValue ?? "add").lowercased()
        guard let mode = WeightPaintBrushMode(rawValue: modeStr) else {
            throw MCPToolError(code: "INVALID_MODE", message: "Unsupported weight paint mode '\(modeStr)'.", suggestedAction: "Use add, subtract, smooth, or set.")
        }

        let worldMat = snapshot.worldMatrix(objectID: obj.id)
        let (newBinding, result) = binding.paintingWeights(
            mesh: baseMesh,
            worldMatrix: worldMat,
            jointIndex: jointIndex,
            jointCount: skel.joints.count,
            centerWorld: center,
            radiusMeters: radius,
            strength: strength,
            mode: mode
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .bindMeshToSkeleton(objectID: obj.id, binding: newBinding),
            label: "Paint Skin Weights"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "jointIndex": .int(Int64(jointIndex)),
            "jointName": .string(skel.joints[jointIndex].name),
            "mode": .string(mode.rawValue),
            "affectedVertexCount": .int(Int64(result.affectedVertexCount)),
            "averageWeight": .double(result.averageWeight),
            "maxWeight": .double(result.maxWeight),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.0 Physics Simulation, USDZ Import & Deliver Asset Package Handlers

    private func handlePhysicsSimulateRigidBodies(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let staticSet: Set<ObjectID> = try {
            guard let raw = args["staticObjects"]?.arrayValue else { return [] }
            var ids = Set<ObjectID>()
            for v in raw {
                if let s = v.stringValue {
                    ids.insert(try resolveObject(s, in: snapshot).id)
                }
            }
            return ids
        }()

        let targetIDs: [ObjectID]
        if let raw = args["objects"]?.arrayValue, !raw.isEmpty {
            targetIDs = try raw.compactMap { v in
                guard let s = v.stringValue else { return nil }
                return try resolveObject(s, in: snapshot).id
            }
        } else {
            targetIDs = snapshot.objectOrder.filter { oid in
                guard let obj = snapshot.objects[oid], obj.viewportVisible else { return false }
                return obj.kind.meshData != nil
            }
        }
        guard !targetIDs.isEmpty else {
            throw MCPToolError(code: "NO_RIGID_BODIES", message: "No mesh objects found for rigid-body simulation.")
        }

        let restitution = args["restitution"]?.doubleValue ?? 0.35
        let friction = args["friction"]?.doubleValue ?? 0.55
        let bodies = targetIDs.map { oid in
            RigidBodyConfig(
                objectID: oid,
                mass: 1.0,
                restitution: restitution,
                friction: friction,
                isStatic: staticSet.contains(oid)
            )
        }
        let opts = RigidBodySimulationOptions(
            gravity: args["gravity"]?.vec3Value ?? SIMD3<Double>(0, -9.81, 0),
            groundY: args["groundY"]?.doubleValue ?? 0.0,
            frameCount: args["frameCount"]?.intValue ?? 60,
            fps: args["fps"]?.intValue ?? 24,
            clipName: args["clipName"]?.stringValue ?? "PhysicsSim"
        )

        let baked = PhysicsSimulator.simulateRigidBodies(snapshot: snapshot, bodies: bodies, options: opts)
        let (updatedSnap, _, _) = try await host.applyCommand(.createClip(clip: baked.clip), label: "Bake Rigid-Body Physics")
        let hist = await host.readHistorySummary()
        return .json(.object([
            "clipID": .string(baked.clip.id.uuidString),
            "clipName": .string(baked.clip.name),
            "fps": .int(Int64(baked.clip.fps)),
            "frameCount": .int(Int64(opts.frameCount)),
            "dynamicObjectCount": .int(Int64(baked.dynamicObjectCount)),
            "trackCount": .int(Int64(baked.clip.tracks.count)),
            "totalCollisionContacts": .int(Int64(baked.totalCollisionContacts)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handlePhysicsSimulateCloth(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let worldMat = snapshot.worldMatrix(objectID: obj.id)

        // Collect other scene meshes as approximate spherical collision obstacles
        var obstacles: [(centerWorld: SIMD3<Double>, radius: Double)] = []
        for oid in snapshot.objectOrder where oid != obj.id {
            guard let other = snapshot.objects[oid],
                  other.viewportVisible,
                  case .mesh(let om) = other.kind,
                  let otherMesh = snapshot.meshes[om.meshID],
                  otherMesh.bounds.isValid else { continue }
            let wm = snapshot.worldMatrix(objectID: oid)
            let localCenter = (otherMesh.bounds.min + otherMesh.bounds.max) * 0.5
            let wc4 = wm * SIMD4<Double>(localCenter.x, localCenter.y, localCenter.z, 1.0)
            let rad = simd_length((otherMesh.bounds.max - otherMesh.bounds.min) * other.transform.scale) * 0.42
            if rad > 0.02 {
                obstacles.append((SIMD3<Double>(wc4.x, wc4.y, wc4.z), rad))
            }
        }

        let opts = ClothSimulationOptions(
            gravity: args["gravity"]?.vec3Value ?? SIMD3<Double>(0, -9.81, 0),
            wind: args["wind"]?.vec3Value ?? .zero,
            steps: args["steps"]?.intValue ?? 90,
            stiffness: args["stiffness"]?.doubleValue ?? 0.92,
            groundY: args["groundY"]?.doubleValue ?? 0.0,
            pinTopFraction: args["pinTopFraction"]?.doubleValue ?? 0.05
        )
        let simResult = try PhysicsSimulator.simulateClothDrape(
            mesh: baseMesh,
            worldMatrix: worldMat,
            obstacleSpheres: obstacles,
            options: opts
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: simResult.drapedMesh, label: "Simulate Cloth Drape"),
            label: "Simulate Cloth Drape"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "pinnedVertexCount": .int(Int64(simResult.pinnedVertexCount)),
            "maxDisplacementMeters": .double(simResult.maxDisplacementMeters),
            "meanDisplacementMeters": .double(simResult.meanDisplacementMeters),
            "obstacleCount": .int(Int64(obstacles.count)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleImportUSDZ(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let pathStr = try requireString("path", in: args)
        let url = URL(fileURLWithPath: pathStr)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MCPToolError(code: "FILE_NOT_FOUND", message: "USD/USDZ file not found at '\(pathStr)'.")
        }
        let data = try Data(contentsOf: url)
        let stem = url.deletingPathExtension().lastPathComponent
        let imported = try USDImporter.importUSD(data: data, name: stem.isEmpty ? "Imported USD" : stem)
        let replaceScene = args["replaceScene"]?.boolValue ?? true
        if replaceScene {
            await host.replaceDocument(snapshot: imported.snapshot, selection: imported.snapshot.defaultInitialSelection, fileURL: nil)
        }
        return .json(.object([
            "path": .string(url.path),
            "importedObjectCount": .int(Int64(imported.importedObjectCount)),
            "importedMeshCount": .int(Int64(imported.importedMeshCount)),
            "importedMaterialCount": .int(Int64(imported.importedMaterialCount)),
            "importedImageCount": .int(Int64(imported.importedImageCount)),
            "warnings": .array(imported.warnings.map { .string($0) })
        ]))
    }

    private func handleDeliverAssetPackage(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outDirStr = try requireString("outputDirectory", in: args)
        let outDirURL = URL(fileURLWithPath: outDirStr, isDirectory: true)
        try FileManager.default.createDirectory(at: outDirURL, withIntermediateDirectories: true)

        let rawStem = args["assetName"]?.stringValue ?? snapshot.name
        let stem = rawStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MacPolyAsset" : rawStem
        let previewSize = max(256, min(2048, args["previewSize"]?.intValue ?? 512))
        let includeBase64 = args["includeBase64Preview"]?.boolValue ?? true

        func sha256Hex(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        let evaluator = SceneEvaluator()
        let allLosses = Set(ExchangeLossCode.allCases)

        // 1. Export GLB (auto-approving standard format losses)
        let glbURL = outDirURL.appendingPathComponent("\(stem).glb")
        _ = try GLBExporter.exportGLB(
            snapshot: snapshot,
            to: glbURL,
            options: GLBExportOptions(approvedLosses: allLosses, evaluator: evaluator)
        )
        let glbData = try Data(contentsOf: glbURL)

        // 2. Export 64-byte-aligned Apple Quick Look / RealityKit USDZ
        let (usdzData, _) = try USDExporter.exportUSDZ(
            snapshot: snapshot,
            options: USDExportOptions(includeAnimation: true, approvedLosses: allLosses, evaluator: evaluator)
        )
        let usdzURL = outDirURL.appendingPathComponent("\(stem).usdz")
        try usdzData.write(to: usdzURL, options: .atomic)

        // 3. Export Meter-Scale Wavefront OBJ
        let objURL = outDirURL.appendingPathComponent("\(stem).obj")
        _ = try OBJExchange.exportOBJ(
            snapshot: snapshot,
            to: objURL,
            options: OBJExportOptions(approvedLosses: allLosses, evaluator: evaluator)
        )
        let objData = try Data(contentsOf: objURL)

        // 4. Render 2x2 Multiview Contact Sheet Preview PNG
        let sheet = try renderEngine.renderMultiviewContactSheet(
            snapshot: snapshot,
            clipID: snapshot.renderSettings.activeClipID,
            frame: 0,
            width: previewSize,
            height: previewSize,
            samples: 1,
            shadingMode: .sceneLit
        )
        let previewURL = outDirURL.appendingPathComponent("\(stem)-preview.png")
        try sheet.pngData.write(to: previewURL, options: .atomic)

        // 5. Write SHA-256 Checksummed Delivery Manifest JSON
        let glbInfo: JSONValue = .object(["path": .string(glbURL.path), "bytes": .int(Int64(glbData.count)), "sha256": .string(sha256Hex(glbData))])
        let usdzInfo: JSONValue = .object(["path": .string(usdzURL.path), "bytes": .int(Int64(usdzData.count)), "sha256": .string(sha256Hex(usdzData))])
        let objInfo: JSONValue = .object(["path": .string(objURL.path), "bytes": .int(Int64(objData.count)), "sha256": .string(sha256Hex(objData))])
        let pngInfo: JSONValue = .object(["path": .string(previewURL.path), "bytes": .int(Int64(sheet.pngData.count)), "sha256": .string(sha256Hex(sheet.pngData))])
        let artifactsObj: JSONValue = .object(["glb": glbInfo, "usdz": usdzInfo, "obj": objInfo, "previewPNG": pngInfo])
        let manifestObj: JSONValue = .object([
            "schema": .string("com.macpoly.delivery-manifest/1.0"),
            "assetName": .string(stem),
            "objectCount": .int(Int64(snapshot.objects.count)),
            "meshCount": .int(Int64(snapshot.meshes.count)),
            "materialCount": .int(Int64(snapshot.materials.count)),
            "artifacts": artifactsObj
        ])
        let manifestURL = outDirURL.appendingPathComponent("\(stem)-delivery.json")
        let manifestData = Data((manifestObj.toPrettyJSONString() + "\n").utf8)
        try manifestData.write(to: manifestURL, options: .atomic)

        var extra: [MCPContent] = []
        if includeBase64 {
            extra.append(.image(base64Data: sheet.pngData.base64EncodedString(), mimeType: "image/png"))
        }
        return .json(manifestObj, extraContent: extra)
    }

    // MARK: - V2.2 Parametric Hard-Surface Generators & Auto Studio Stage

    private func handleObjectAddRoundedBox(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 2.0
        let height = args["height"]?.doubleValue ?? 1.2
        let depth = args["depth"]?.doubleValue ?? 1.6
        let bevelRadius = args["bevelRadius"]?.doubleValue ?? 0.22
        let segments = args["segments"]?.intValue ?? 3
        let materialID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ParametricMeshGenerators.roundedBox(
            id: meshID,
            width: width,
            height: height,
            depth: depth,
            bevelRadius: bevelRadius,
            segments: segments
        )
        let objID = ObjectID()
        let baseName = args["name"]?.stringValue ?? "RoundedBox"
        let uniqueName = makeUniqueName(base: baseName, in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Rounded Box"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "edgeCount": .int(Int64(mesh.edgeCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleObjectAddGear(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let teeth = args["teeth"]?.intValue ?? 16
        let outerRadius = args["outerRadius"]?.doubleValue ?? 1.0
        let innerRadius = args["innerRadius"]?.doubleValue ?? 0.78
        let thickness = args["thickness"]?.doubleValue ?? 0.28
        let boreRadius = args["boreRadius"]?.doubleValue ?? 0.25
        let materialID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ParametricMeshGenerators.mechanicalGear(
            id: meshID,
            teeth: teeth,
            outerRadius: outerRadius,
            innerRadius: innerRadius,
            thickness: thickness,
            boreRadius: boreRadius
        )
        let objID = ObjectID()
        let baseName = args["name"]?.stringValue ?? "Gear"
        let uniqueName = makeUniqueName(base: baseName, in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Mechanical Gear"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "teeth": .int(Int64(max(6, min(64, teeth)))),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "edgeCount": .int(Int64(mesh.edgeCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleObjectAddHelix(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 0.65
        let pitch = args["pitch"]?.doubleValue ?? 0.45
        let turns = args["turns"]?.doubleValue ?? 4.0
        let wireRadius = args["wireRadius"]?.doubleValue ?? 0.08
        let stepsPerTurn = args["stepsPerTurn"]?.intValue ?? 24
        let profileSegments = args["profileSegments"]?.intValue ?? 12
        let materialID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ParametricMeshGenerators.helixSpring(
            id: meshID,
            radius: radius,
            pitch: pitch,
            turns: turns,
            wireRadius: wireRadius,
            stepsPerTurn: stepsPerTurn,
            profileSegments: profileSegments
        )
        let objID = ObjectID()
        let baseName = args["name"]?.stringValue ?? "HelixSpring"
        let uniqueName = makeUniqueName(base: baseName, in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add 3D Helix Spring"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "edgeCount": .int(Int64(mesh.edgeCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleStudioStageScene(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let styleStr = args["style"]?.stringValue ?? "brightProduct"
        guard let style = StudioStageStyle(rawValue: styleStr) else {
            throw MCPToolError(
                code: "INVALID_STUDIO_STYLE",
                message: "Unknown studio stage style '\(styleStr)'.",
                suggestedAction: "Use one of: brightProduct, darkDramatic, warmGallery."
            )
        }
        let includeCyclorama = args["includeCyclorama"]?.boolValue ?? true
        let (cmd, plan) = try StudioStageBuilder.makeAtomicCommand(
            for: snapshot,
            style: style,
            includeCyclorama: includeCyclorama
        )
        let (updatedSnap, _, _) = try await host.applyCommand(cmd, label: cmd.undoLabel)
        let hist = await host.readHistorySummary()
        return .json(.object([
            "style": .string(style.rawValue),
            "includeCyclorama": .bool(includeCyclorama),
            "subjectCenter": .from(plan.subjectCenter),
            "subjectRadius": .double(plan.subjectRadius),
            "focusDistance": .double(plan.focusDistance),
            "heroCameraID": .string(plan.heroCamera.id.uuidString),
            "heroCameraName": .string(plan.heroCamera.name),
            "cycloramaObjectID": .string(plan.cycloramaObject.id.uuidString),
            "lightIDs": .array(plan.lights.map { .string($0.id.uuidString) }),
            "replacedStageObjectCount": .int(Int64(plan.replacedObjectIDs.count)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.3 One-Click 360° Turntable Animation Generator

    private func handleAnimationCreateTurntable(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let modeStr = args["mode"]?.stringValue ?? "orbitCamera"
        guard let mode = TurntableMode(rawValue: modeStr) else {
            throw MCPToolError(
                code: "INVALID_TURNTABLE_MODE",
                message: "Unknown turntable mode '\(modeStr)'.",
                suggestedAction: "Use 'orbitCamera' or 'spinObject'."
            )
        }
        let targetObjID: ObjectID? = try args["object"]?.stringValue.map { try resolveObject($0, in: snapshot).id }
        let frameCount = args["frameCount"]?.intValue ?? 72
        let fps = args["fps"]?.intValue ?? 24
        let elevation = args["elevationDegrees"]?.doubleValue ?? 18.0
        let focalLength = args["focalLengthMM"]?.doubleValue ?? 50.0
        let clipName = args["clipName"]?.stringValue ?? "Turntable360"

        let (cmd, plan) = try TurntableGenerator.makeAtomicCommand(
            for: snapshot,
            mode: mode,
            targetObjectID: targetObjID,
            frameCount: frameCount,
            fps: fps,
            elevationDegrees: elevation,
            focalLengthMM: focalLength,
            clipName: clipName
        )
        let (updatedSnap, _, _) = try await host.applyCommand(cmd, label: cmd.undoLabel)
        let hist = await host.readHistorySummary()
        return .json(.object([
            "mode": .string(mode.rawValue),
            "clipID": .string(plan.clip.id.uuidString),
            "clipName": .string(plan.clip.name),
            "frameCount": .int(Int64(plan.frameCount)),
            "fps": .int(Int64(plan.fps)),
            "trackCount": .int(Int64(plan.clip.tracks.count)),
            "cameraObjectID": plan.cameraObject.map { .string($0.id.uuidString) } ?? .null,
            "subjectCenter": .from(plan.subjectCenter),
            "orbitRadius": .double(plan.orbitRadius),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.4 Smart UV Auto-Seam & Texel Density Equalizer

    private func handleUVSmartUnwrap(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, baseMesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let angleDeg = args["angleThresholdDegrees"]?.doubleValue ?? 45.0
        let texSize = UInt32(max(64, min(8192, args["textureSize"]?.intValue ?? 2048)))
        let padPx = UInt32(max(0, min(64, args["paddingPixels"]?.intValue ?? 4)))
        let equalize = args["equalizeTexelDensity"]?.boolValue ?? true
        let texelsPerM = args["targetTexelsPerMeter"]?.doubleValue ?? 512.0
        let clearSeams = args["clearExistingSeams"]?.boolValue ?? true

        let result = try baseMesh.uvSmartUnwrap(
            angleThresholdDegrees: angleDeg,
            textureSize: texSize,
            paddingPixels: padPx,
            equalizeTexelDensity: equalize,
            targetTexelsPerMeter: texelsPerM,
            clearExistingSeams: clearSeams
        ).get()
        let (updatedSnap, _, _) = try await host.applyCommand(
            .replaceMesh(meshID: meshID, newMesh: result.mesh, label: "Smart UV Unwrap & Equalize"),
            label: "Smart UV Unwrap & Equalize"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "autoSeamEdgeCount": .int(Int64(result.report.autoSeamEdgeCount)),
            "islandCount": .int(Int64(result.report.islandCount)),
            "uvCoverageFraction": .double(result.report.uvCoverageFraction),
            "overlappingFaceCount": .int(Int64(result.report.overlappingFaceCount)),
            "flippedFaceCount": .int(Int64(result.report.flippedFaceCount)),
            "targetTexelsPerMeter": .double(result.report.targetTexelsPerMeter),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.5 Architectural & Organic Procedural Generators

    private func handleObjectAddFlutedColumn(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 3.2
        let radius = args["radius"]?.doubleValue ?? 0.28
        let fluteCount = args["fluteCount"]?.intValue ?? 20
        let fluteDepth = args["fluteDepth"]?.doubleValue ?? 0.022
        let materialID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ArchitecturalGenerators.flutedColumn(
            id: meshID,
            height: height,
            radius: radius,
            fluteCount: fluteCount,
            fluteDepth: fluteDepth
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "FlutedColumn", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Fluted Column"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleObjectAddSpiralStaircase(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let stepCount = args["stepCount"]?.intValue ?? 16
        let totalHeight = args["totalHeight"]?.doubleValue ?? 3.2
        let outerRadius = args["outerRadius"]?.doubleValue ?? 1.35
        let innerRadius = args["innerRadius"]?.doubleValue ?? 0.24
        let totalTurns = args["totalTurns"]?.doubleValue ?? 1.0
        let includeHandrail = args["includeHandrail"]?.boolValue ?? true
        let materialID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ArchitecturalGenerators.spiralStaircase(
            id: meshID,
            stepCount: stepCount,
            totalHeight: totalHeight,
            outerRadius: outerRadius,
            innerRadius: innerRadius,
            totalTurns: totalTurns,
            includeHandrail: includeHandrail
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SpiralStaircase", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [materialID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Spiral Staircase"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleObjectAddProceduralTree(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 3.6
        let trunkRadius = args["trunkRadius"]?.doubleValue ?? 0.16
        let branchDepth = args["branchDepth"]?.intValue ?? 2
        let seed = UInt32(max(0, args["seed"]?.intValue ?? 421))
        let barkMatID: MaterialID? = try args["barkMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let foliageMatID: MaterialID? = try args["foliageMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try ArchitecturalGenerators.proceduralTree(
            id: meshID,
            height: height,
            trunkRadius: trunkRadius,
            branchDepth: branchDepth,
            seed: seed
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ProceduralTree", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [barkMatID, foliageMatID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Procedural Tree"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    // MARK: - V2.6 Procedural Multi-Biome Terrain & Articulated IK Character Rig

    private func handleObjectAddTerrain(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let styleStr = args["style"]?.stringValue ?? "alpinePeaks"
        guard let style = TerrainStyle(rawValue: styleStr) else {
            throw MCPToolError(code: "INVALID_TERRAIN_STYLE", message: "Unknown terrain style '\(styleStr)'.", suggestedAction: "Use alpinePeaks, canyonMesa, rollingHills, or volcanicCrater.")
        }
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 14.0
        let depth = args["depth"]?.doubleValue ?? 14.0
        let maxHeight = args["maxHeight"]?.doubleValue ?? 3.2
        let resolution = args["resolution"]?.intValue ?? 64
        let seed = UInt32(max(0, args["seed"]?.intValue ?? 421))
        let skirtBase = args["skirtBase"]?.boolValue ?? true
        let valleyMatID: MaterialID? = try args["valleyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let rockMatID: MaterialID? = try args["rockMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let snowMatID: MaterialID? = try args["snowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let meshID = MeshID()
        let mesh = try TerrainGenerator.generate(
            id: meshID,
            style: style,
            width: width,
            depth: depth,
            maxHeight: maxHeight,
            resolution: resolution,
            seed: seed,
            skirtBase: skirtBase
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "Terrain", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [valleyMatID, rockMatID, snowMatID]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Procedural Terrain (\(style.rawValue))"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(meshID.uuidString),
            "name": .string(uniqueName),
            "style": .string(style.rawValue),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision))
        ]))
    }

    private func handleRigAddArticulatedCharacter(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let poseStr = args["pose"]?.stringValue ?? "heroWave"
        guard let pose = CharacterPosePreset(rawValue: poseStr) else {
            throw MCPToolError(code: "INVALID_POSE_PRESET", message: "Unknown pose preset '\(poseStr)'.", suggestedAction: "Use neutral, heroWave, or stride.")
        }
        let name = makeUniqueName(base: args["name"]?.stringValue ?? "StudioRobot", in: snapshot)
        let height = args["height"]?.doubleValue ?? 1.85
        let translation = args["translation"]?.vec3Value ?? .zero
        let bodyMatID: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accentMatID: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let visorMatID: MaterialID? = try args["visorMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let (cmd, plan) = try CharacterRigBuilder.makeAtomicCommand(
            for: snapshot,
            name: name,
            height: height,
            pose: pose,
            bodyMaterialID: bodyMatID,
            accentMaterialID: accentMatID,
            visorMaterialID: visorMatID,
            translation: translation
        )
        let (updatedSnap, _, _) = try await host.applyCommand(cmd, label: cmd.undoLabel)
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(plan.meshObject.id.uuidString),
            "objectName": .string(plan.meshObject.name),
            "skeletonID": .string(plan.skeleton.id.uuidString),
            "jointCount": .int(Int64(plan.skeleton.joints.count)),
            "ikConstraintCount": .int(Int64(plan.skeleton.ikConstraints.count)),
            "pose": .string(pose.rawValue),
            "clipID": plan.clip.map { .string($0.id.uuidString) } ?? .null,
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.7 Precision Layout & Cinema Camera Framing

    private func computeWorldBounds(of oid: ObjectID, in snapshot: DocumentSnapshot) -> BoundingBox3d {
        guard let obj = snapshot.objects[oid] else { return .empty }
        let wm = snapshot.worldMatrix(objectID: oid)
        if case .mesh(let mData) = obj.kind, let mesh = snapshot.meshes[mData.meshID], mesh.bounds.isValid {
            var lo = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
            var hi = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
            let bLo = mesh.bounds.min, bHi = mesh.bounds.max
            for cx in [bLo.x, bHi.x] {
                for cy in [bLo.y, bHi.y] {
                    for cz in [bLo.z, bHi.z] {
                        let wp4 = wm * SIMD4<Double>(cx, cy, cz, 1.0)
                        let wp = SIMD3<Double>(wp4.x, wp4.y, wp4.z)
                        lo = simd_min(lo, wp)
                        hi = simd_max(hi, wp)
                    }
                }
            }
            return BoundingBox3d(min: lo, max: hi)
        }
        let p = SIMD3<Double>(wm.columns.3.x, wm.columns.3.y, wm.columns.3.z)
        return BoundingBox3d(min: p, max: p)
    }

    private func handleSceneAlignAndDistribute(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let rawObjs = args["objects"]?.arrayValue, !rawObjs.isEmpty else {
            throw MCPToolError(code: "MISSING_OBJECTS", message: "'objects' array must contain at least one object.")
        }
        let op = try requireString("operation", in: args)
        let spacing = args["spacing"]?.doubleValue ?? 0.25

        var resolved: [(obj: SceneObject, bounds: BoundingBox3d)] = []
        for item in rawObjs {
            guard let idStr = item.stringValue else { continue }
            let obj = try resolveObject(idStr, in: snapshot)
            resolved.append((obj, computeWorldBounds(of: obj.id, in: snapshot)))
        }
        guard !resolved.isEmpty else {
            throw MCPToolError(code: "NO_VALID_OBJECTS", message: "No valid objects resolved for alignment.")
        }

        var updatedTransforms: [ObjectID: Transform] = [:]
        switch op {
        case "groundOnY0":
            for entry in resolved where entry.bounds.isValid {
                var xf = entry.obj.transform
                xf.translation.y -= entry.bounds.min.y
                updatedTransforms[entry.obj.id] = xf
            }
        case "alignCenterX":
            let avgX = resolved.map { ($0.bounds.min.x + $0.bounds.max.x) * 0.5 }.reduce(0.0, +) / Double(resolved.count)
            for entry in resolved where entry.bounds.isValid {
                let cx = (entry.bounds.min.x + entry.bounds.max.x) * 0.5
                var xf = entry.obj.transform
                xf.translation.x += (avgX - cx)
                updatedTransforms[entry.obj.id] = xf
            }
        case "alignCenterZ":
            let avgZ = resolved.map { ($0.bounds.min.z + $0.bounds.max.z) * 0.5 }.reduce(0.0, +) / Double(resolved.count)
            for entry in resolved where entry.bounds.isValid {
                let cz = (entry.bounds.min.z + entry.bounds.max.z) * 0.5
                var xf = entry.obj.transform
                xf.translation.z += (avgZ - cz)
                updatedTransforms[entry.obj.id] = xf
            }
        case "distributeX":
            let widths = resolved.map { max(0.01, $0.bounds.max.x - $0.bounds.min.x) }
            let totalW = widths.reduce(0.0, +) + spacing * Double(max(0, resolved.count - 1))
            var cursor = -totalW * 0.5
            for (i, entry) in resolved.enumerated() {
                let targetMinX = cursor
                var xf = entry.obj.transform
                xf.translation.x += (targetMinX - entry.bounds.min.x)
                updatedTransforms[entry.obj.id] = xf
                cursor += widths[i] + spacing
            }
        case "distributeZ":
            let depths = resolved.map { max(0.01, $0.bounds.max.z - $0.bounds.min.z) }
            let totalD = depths.reduce(0.0, +) + spacing * Double(max(0, resolved.count - 1))
            var cursor = -totalD * 0.5
            for (i, entry) in resolved.enumerated() {
                let targetMinZ = cursor
                var xf = entry.obj.transform
                xf.translation.z += (targetMinZ - entry.bounds.min.z)
                updatedTransforms[entry.obj.id] = xf
                cursor += depths[i] + spacing
            }
        case "stackY":
            var cursorY = resolved.first?.bounds.min.y ?? 0.0
            for entry in resolved {
                let h = max(0.001, entry.bounds.max.y - entry.bounds.min.y)
                var xf = entry.obj.transform
                xf.translation.y += (cursorY - entry.bounds.min.y)
                updatedTransforms[entry.obj.id] = xf
                cursorY += h + spacing
            }
        default:
            throw MCPToolError(code: "INVALID_ALIGN_OP", message: "Unknown alignment operation '\(op)'.", suggestedAction: "Use groundOnY0, alignCenterX, alignCenterZ, distributeX, distributeZ, or stackY.")
        }

        let (updatedSnap, _, _) = try await host.applyCommand(
            .transformObjects(transforms: updatedTransforms, label: "Align/Distribute (\(op))"),
            label: "Align/Distribute (\(op))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "operation": .string(op),
            "affectedObjectCount": .int(Int64(updatedTransforms.count)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleCameraFrameSubject(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let azimuthDeg = args["azimuthDegrees"]?.doubleValue ?? 32.0
        let elevationDeg = max(-60.0, min(85.0, args["elevationDegrees"]?.doubleValue ?? 24.0))
        let focalMM = max(12.0, min(300.0, args["focalLengthMM"]?.doubleValue ?? 50.0))
        let distScale = max(0.8, min(15.0, args["distanceScale"]?.doubleValue ?? 3.1))
        let setActive = args["setActive"]?.boolValue ?? true

        let targetIDs: [ObjectID]
        if let raw = args["objects"]?.arrayValue, !raw.isEmpty {
            targetIDs = try raw.compactMap { v in
                guard let s = v.stringValue else { return nil }
                return try resolveObject(s, in: snapshot).id
            }
        } else {
            targetIDs = snapshot.objectOrder.filter { oid in
                guard let o = snapshot.objects[oid], o.viewportVisible,
                      !o.name.hasPrefix(StudioStageBuilder.objectNamePrefix) else { return false }
                return o.kind.meshData != nil
            }
        }

        var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var found = false
        for oid in targetIDs {
            let b = computeWorldBounds(of: oid, in: snapshot)
            if b.isValid {
                bMin = simd_min(bMin, b.min)
                bMax = simd_max(bMax, b.max)
                found = true
            }
        }
        if !found {
            bMin = SIMD3<Double>(-1, 0, -1)
            bMax = SIMD3<Double>(1, 2, 1)
        }

        let center = (bMin + bMax) * 0.5
        let radius = max(0.15, simd_length(bMax - bMin) * 0.5)
        let dist = radius * distScale * (focalMM / 50.0)
        let az = azimuthDeg * .pi / 180.0
        let el = elevationDeg * .pi / 180.0
        let eye = center + SIMD3<Double>(sin(az) * cos(el) * dist, sin(el) * dist, cos(az) * cos(el) * dist)
        let focusDist = simd_length(center - eye)
        let camXf = CameraMath.cameraWorldTransform(eye: eye, target: center)
        let camData = CameraData(
            projection: .perspective(focalLengthMM: focalMM),
            nearClip: max(0.01, radius * 0.01),
            farClip: max(200.0, dist * 40.0)
        )

        var cmds: [DocumentCommand] = []
        let camID: ObjectID
        let camName: String
        if let camStr = args["camera"]?.stringValue {
            let existing = try resolveObject(camStr, in: snapshot)
            guard case .camera = existing.kind else {
                throw MCPToolError(code: "NOT_A_CAMERA", message: "Object '\(existing.name)' is not a camera.")
            }
            camID = existing.id
            camName = existing.name
            cmds.append(.setTransform(objectID: camID, transform: camXf))
            cmds.append(.updateCamera(objectID: camID, camera: camData))
        } else {
            camID = ObjectID()
            camName = makeUniqueName(base: args["name"]?.stringValue ?? "HeroCamera", in: snapshot)
            let newCam = SceneObject(id: camID, name: camName, collectionID: snapshot.rootCollectionID, transform: camXf, kind: .camera(camData))
            cmds.append(.addObject(object: newCam, mesh: nil, meshName: nil))
        }
        if setActive {
            cmds.append(.setActiveCamera(camID))
        }

        let (updatedSnap, _, _) = try await host.applyCommand(
            .batch(commands: cmds, label: "Frame Subject Camera"),
            label: "Frame Subject Camera"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "cameraID": .string(camID.uuidString),
            "cameraName": .string(camName),
            "eye": .from(eye),
            "target": .from(center),
            "focusDistance": .double(focusDist),
            "focalLengthMM": .double(focalMM),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V2.8 Native STL 3D-Printing Exchange & Print-Prep Validator

    private func handleExportSTL(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        let unitScale = args["unitScale"]?.doubleValue ?? 1000.0
        let ascii = args["ascii"]?.boolValue ?? false
        let result = try STLExchange.exportSTL(
            snapshot: snapshot,
            to: outURL,
            options: STLExportOptions(unitScale: unitScale, ascii: ascii, evaluator: renderEngine.evaluator)
        )
        return .json(.object([
            "outputPath": .string(result.url.path),
            "triangleCount": .int(Int64(result.triangleCount)),
            "byteCount": .int(Int64(result.byteCount)),
            "isASCII": .bool(result.isASCII),
            "unitScale": .double(result.unitScale)
        ]))
    }

    private func handleImportSTL(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let pathStr = try requireString("path", in: args)
        let url = resolvePathURL(pathStr)
        let unitScale = args["unitScale"]?.doubleValue ?? 0.001
        let imported = try STLExchange.importSTL(from: url, unitScale: unitScale)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? imported.objectName, in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: imported.mesh.meshID, materialSlots: [nil]))
        )
        let (updatedSnap, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: imported.mesh, meshName: "\(uniqueName)Mesh"),
            label: "Import STL (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(imported.mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "triangleCount": .int(Int64(imported.triangleCount)),
            "weldedVertexCount": .int(Int64(imported.weldedVertexCount)),
            "isWatertight": .bool(imported.isWatertight),
            "bounds": .from(imported.mesh.bounds),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleScenePrintPrepCheck(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let buildVol = args["buildVolumeMM"]?.vec3Value ?? SIMD3<Double>(256, 256, 256)
        let infill = args["infillFraction"]?.doubleValue ?? 0.20
        let report = STLExchange.analyze3DPrintReadiness(
            snapshot: snapshot,
            buildVolumeMM: buildVol,
            infillFraction: infill
        )
        return .json(.object([
            "isPrintReady": .bool(report.isPrintReady),
            "fitsBuildVolume": .bool(report.fitsBuildVolume),
            "buildVolumeMM": .from(report.buildVolumeMM),
            "combinedDimensionsMM": .from(report.combinedDimensionsMM),
            "totalTriangles": .int(Int64(report.totalTriangles)),
            "totalVolumeCubicCM": .double(report.totalVolumeCubicCM),
            "estimatedPLAMassGrams": .double(report.estimatedPLAMassGrams),
            "warnings": .array(report.warnings.map { .string($0) }),
            "objects": .array(report.objects.map { o in
                .object([
                    "objectID": .string(o.objectID.uuidString),
                    "name": .string(o.objectName),
                    "triangleCount": .int(Int64(o.triangleCount)),
                    "isWatertight": .bool(o.isWatertight),
                    "nonManifoldEdgeCount": .int(Int64(o.nonManifoldEdgeCount)),
                    "openBoundaryEdgeCount": .int(Int64(o.openBoundaryEdgeCount)),
                    "dimensionsMM": .from(o.dimensionsMM),
                    "volumeCubicCM": .double(o.volumeCubicCM),
                    "fitsBuildVolume": .bool(o.fitsBuildVolume)
                ])
            })
        ]))
    }

    // MARK: - V2.9 Physically-Based Atmosphere & Exponential Height Fog

    private func handleConfigureAtmosphere(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var env = snapshot.environment
        var atmo = env.atmosphere

        if let preset = args["preset"]?.stringValue {
            switch preset {
            case "clear": atmo = .clear
            case "goldenMist": atmo = .goldenMist
            case "blueHourHaze": atmo = .blueHourHaze
            case "alpineFog": atmo = .alpineFog
            default:
                throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown atmosphere preset '\(preset)'. Use clear, goldenMist, blueHourHaze, or alpineFog.")
            }
        }
        if let v = args["fogDensity"]?.doubleValue { atmo.fogDensity = max(0.0, v) }
        if let c = args["fogColor"]?.vec3Value { atmo.fogColor = c }
        if let v = args["fogHeightFalloff"]?.doubleValue { atmo.fogHeightFalloff = max(0.0, v) }
        if let v = args["fogBaseHeight"]?.doubleValue { atmo.fogBaseHeight = v }
        if let v = args["fogStartDistance"]?.doubleValue { atmo.fogStartDistance = max(0.0, v) }
        if let v = args["fogMaxOpacity"]?.doubleValue { atmo.fogMaxOpacity = min(max(v, 0.0), 1.0) }

        env.atmosphere = atmo
        let (updated, _, _) = try await host.applyCommand(.updateEnvironment(env), label: "Configure Atmosphere")
        let hist = await host.readHistorySummary()
        return .json(.object([
            "isActive": .bool(atmo.isActive),
            "fogDensity": .double(atmo.fogDensity),
            "fogColor": .from(atmo.fogColor),
            "fogHeightFalloff": .double(atmo.fogHeightFalloff),
            "fogBaseHeight": .double(atmo.fogBaseHeight),
            "fogStartDistance": .double(atmo.fogStartDistance),
            "fogMaxOpacity": .double(atmo.fogMaxOpacity),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V3.0 Precision Gemstone, Archway & Geodesic Dome Generators

    private func handleObjectAddGemstone(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let cutStr = args["cut"]?.stringValue ?? "brilliant"
        guard let cut = GemstoneCutStyle(rawValue: cutStr) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown gemstone cut '\(cutStr)'. Use brilliant or emerald.")
        }
        let radius = args["radius"]?.doubleValue ?? 0.4
        let crownHeight = args["crownHeight"]?.doubleValue ?? (radius * 0.40)
        let pavilionDepth = args["pavilionDepth"]?.doubleValue ?? (radius * 0.90)
        let facets = Int(args["facets"]?.intValue ?? 16)
        let restOnY0 = args["restOnY0"]?.boolValue ?? false
        let mesh = try PrecisionStructuralGenerators.facetedGemstone(
            cut: cut,
            radius: radius,
            crownHeight: crownHeight,
            pavilionDepth: pavilionDepth,
            facets: facets,
            restOnY0: restOnY0
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: cut == .brilliant ? "DiamondGem" : "EmeraldGem",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Gemstone"
        )
    }

    private func handleObjectAddArchway(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let styleStr = args["style"]?.stringValue ?? "semicircular"
        guard let style = ArchwayStyle(rawValue: styleStr) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown archway style '\(styleStr)'. Use semicircular or gothic.")
        }
        let span = args["span"]?.doubleValue ?? 2.4
        let height = args["height"]?.doubleValue ?? 3.2
        let depth = args["depth"]?.doubleValue ?? 0.65
        let archThickness = args["archThickness"]?.doubleValue ?? 0.42
        let segments = Int(args["segments"]?.intValue ?? 20)
        let mesh = try PrecisionStructuralGenerators.archway(
            style: style,
            span: span,
            height: height,
            depth: depth,
            archThickness: archThickness,
            segments: segments
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: style == .gothic ? "GothicArch" : "ClassicalArch",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Archway"
        )
    }

    private func handleObjectAddGeodesicDome(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let radius = args["radius"]?.doubleValue ?? 1.2
        let subdivisions = Int(args["subdivisions"]?.intValue ?? 2)
        let hemisphere = args["hemisphere"]?.boolValue ?? true
        let wallThickness = args["wallThickness"]?.doubleValue ?? 0.035
        let mesh = try PrecisionStructuralGenerators.geodesicDome(
            radius: radius,
            subdivisions: subdivisions,
            hemisphere: hemisphere,
            wallThickness: wallThickness
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: hemisphere ? "GeodesicDome" : "GeodesicSphere",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Geodesic Dome"
        )
    }

    // MARK: - V3.2 Venetian Arched Bridge, Gondola Hull & Canal Lantern Post

    private func handleObjectAddArchedBridge(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ArchitecturalBridgeGenerator.archedBridge(
            span: args["span"]?.doubleValue ?? 6.2,
            width: args["width"]?.doubleValue ?? 2.2,
            archRise: args["archRise"]?.doubleValue ?? 1.45,
            deckThickness: args["deckThickness"]?.doubleValue ?? 0.34,
            parapetHeight: args["parapetHeight"]?.doubleValue ?? 0.68,
            segments: Int(args["segments"]?.intValue ?? 24)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "ArchedBridge",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Arched Bridge"
        )
    }

    private func handleObjectAddBoatHull(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ArchitecturalBridgeGenerator.gondolaBoat(
            length: args["length"]?.doubleValue ?? 3.8,
            beam: args["beam"]?.doubleValue ?? 0.88,
            height: args["height"]?.doubleValue ?? 0.44,
            prowCurve: args["prowCurve"]?.doubleValue ?? 0.52,
            segments: Int(args["segments"]?.intValue ?? 20)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "GondolaHull",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Boat Hull"
        )
    }

    private func handleObjectAddLanternPost(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ArchitecturalBridgeGenerator.lanternPost(
            height: args["height"]?.doubleValue ?? 3.2,
            baseRadius: args["baseRadius"]?.doubleValue ?? 0.18,
            armReach: args["armReach"]?.doubleValue ?? 0.42
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CanalLanternPost", in: snapshot)
        let ironSlot: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassSlot: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [ironSlot, glassSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Lantern Post (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func commitGeneratedMesh(
        mesh: MeshHandle,
        defaultName: String,
        args: [String: JSONValue],
        snapshot: DocumentSnapshot,
        actionPrefix: String
    ) async throws -> MCPToolCallResult {
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? defaultName, in: snapshot)
        let materialSlot: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [materialSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "\(actionPrefix) (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V3.3 Product & Interior Design Generators + Scene Automation (100 Tools Milestone)

    private func handleObjectAddWineGlass(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ProductDesignGenerators.wineGlass(
            height: args["height"]?.doubleValue ?? 0.24,
            bowlRadius: args["bowlRadius"]?.doubleValue ?? 0.048,
            stemHeight: args["stemHeight"]?.doubleValue ?? 0.105,
            footRadius: args["footRadius"]?.doubleValue ?? 0.042,
            wallThickness: args["wallThickness"]?.doubleValue ?? 0.0028,
            segments: Int(args["segments"]?.intValue ?? 32)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "WineGlass",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Wine Glass"
        )
    }

    private func handleObjectAddMidCenturyChair(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ProductDesignGenerators.midCenturyChair(
            seatWidth: args["seatWidth"]?.doubleValue ?? 0.72,
            seatDepth: args["seatDepth"]?.doubleValue ?? 0.68,
            seatHeight: args["seatHeight"]?.doubleValue ?? 0.42,
            backHeight: args["backHeight"]?.doubleValue ?? 0.84
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "MidCenturyChair", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let fabricSlot: MaterialID? = try args["upholsteryMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, fabricSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Mid-Century Chair (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPendantLamp(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ProductDesignGenerators.pendantLamp(
            shadeRadius: args["shadeRadius"]?.doubleValue ?? 0.28,
            shadeHeight: args["shadeHeight"]?.doubleValue ?? 0.22,
            cordLength: args["cordLength"]?.doubleValue ?? 0.95,
            segments: Int(args["segments"]?.intValue ?? 32)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PendantLamp", in: snapshot)
        let shadeSlot: MaterialID? = try args["shadeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bulbSlot: MaterialID? = try args["bulbMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [shadeSlot, bulbSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Pendant Lamp (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneScatterObjects(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let srcRef = try requireString("sourceObject", in: args)
        let (srcObj, _, srcMesh) = try resolveMeshObject(srcRef, in: snapshot)
        guard case .mesh(let srcMeshData) = srcObj.kind else {
            throw MCPToolError(code: "INVALID_OBJECT", message: "Source object '\(srcObj.name)' is not a mesh.")
        }
        let count = max(1, min(128, Int(args["count"]?.intValue ?? 12)))
        var rngState: UInt64 = UInt64(bitPattern: Int64(args["seed"]?.intValue ?? 421)) &+ 0x9E3779B97F4A7C15
        func nextUnit() -> Double {
            rngState &+= 0x9E3779B97F4A7C15
            var z = rngState
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / Double(1 << 53)
        }

        let minScale = max(0.05, args["minScale"]?.doubleValue ?? 0.75)
        let maxScale = max(minScale, args["maxScale"]?.doubleValue ?? 1.25)
        let randomYaw = args["randomYaw"]?.boolValue ?? true

        var center = args["center"]?.vec3Value ?? .zero
        var radius = max(0.05, args["radius"]?.doubleValue ?? 2.0)
        var baseY = center.y

        if let surfRef = args["surfaceObject"]?.stringValue {
            let (surfObj, _, surfMesh) = try resolveMeshObject(surfRef, in: snapshot)
            let b = surfMesh.bounds
            let wm = snapshot.worldMatrix(objectID: surfObj.id)
            let minW = wm * SIMD4<Double>(b.min.x, b.min.y, b.min.z, 1.0)
            let maxW = wm * SIMD4<Double>(b.max.x, b.max.y, b.max.z, 1.0)
            let cx = (minW.x + maxW.x) * 0.5
            let cy = max(minW.y, maxW.y)
            let cz = (minW.z + maxW.z) * 0.5
            center = SIMD3<Double>(cx, cy, cz)
            let spanX = abs(maxW.x - minW.x)
            let spanZ = abs(maxW.z - minW.z)
            radius = max(0.1, min(spanX, spanZ) * 0.42)
            baseY = cy
        }

        let srcMinY = srcMesh.bounds.isValid ? srcMesh.bounds.min.y : 0.0
        var cmds: [DocumentCommand] = []
        var createdIDs: [String] = []
        var usedNames = Set(snapshot.objects.values.map(\.name))

        for i in 0..<count {
            let angle = nextUnit() * 2.0 * .pi
            let r = sqrt(nextUnit()) * radius
            let s = minScale + nextUnit() * (maxScale - minScale)
            let yawDeg = randomYaw ? (nextUnit() * 360.0) : 0.0
            let pos = SIMD3<Double>(
                center.x + cos(angle) * r,
                baseY - srcMinY * s,
                center.z + sin(angle) * r
            )
            let newID = ObjectID()
            var candidate = "\(srcObj.name)_Scatter_\(i + 1)"
            var suffix = 1
            while usedNames.contains(candidate) {
                candidate = "\(srcObj.name)_Scatter_\(i + 1)_\(suffix)"
                suffix += 1
            }
            usedNames.insert(candidate)
            let obj = SceneObject(
                id: newID,
                name: candidate,
                collectionID: srcObj.collectionID,
                transform: Transform(
                    translation: pos,
                    rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(0, yawDeg, 0)),
                    scale: SIMD3<Double>(s, s, s)
                ),
                kind: .mesh(srcMeshData)
            )
            cmds.append(.addObject(object: obj, mesh: nil, meshName: nil))
            createdIDs.append(newID.uuidString)
        }

        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: cmds, label: "Scatter \(count) × \(srcObj.name)"),
            label: "Scatter \(count) × \(srcObj.name)"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "sourceObject": .string(srcObj.name),
            "scatteredCount": .int(Int64(createdIDs.count)),
            "objectIDs": .array(createdIDs.map { .string($0) }),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneBatchMaterialReplace(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let fromMat = try resolveMaterial(try requireString("fromMaterial", in: args), in: snapshot)
        let toMat = try resolveMaterial(try requireString("toMaterial", in: args), in: snapshot)

        var cmds: [DocumentCommand] = []
        var affectedObjects: [String] = []
        for obj in snapshot.objects.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard case .mesh(let mData) = obj.kind else { continue }
            var replaced = false
            for (slotIdx, slotMat) in mData.materialSlots.enumerated() where slotMat == fromMat.id {
                cmds.append(.assignMaterial(objectID: obj.id, slotIndex: slotIdx, materialID: toMat.id))
                replaced = true
            }
            if replaced {
                affectedObjects.append(obj.name)
            }
        }

        let updated: DocumentSnapshot
        if cmds.isEmpty {
            updated = snapshot
        } else {
            let (u, _, _) = try await host.applyCommand(
                .batch(commands: cmds, label: "Replace Material \(fromMat.name) → \(toMat.name)"),
                label: "Replace Material \(fromMat.name) → \(toMat.name)"
            )
            updated = u
        }
        let hist = await host.readHistorySummary()
        return .json(.object([
            "fromMaterial": .string(fromMat.name),
            "toMaterial": .string(toMat.name),
            "replacedSlotCount": .int(Int64(cmds.count)),
            "affectedObjects": .array(affectedObjects.map { .string($0) }),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V3.5 Watertight Staunton Chess Piece & Luxury Chess Set Generators

    private func handleObjectAddChessPiece(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let pieceStr = try requireString("piece", in: args)
        guard let piece = ChessPieceKind(rawValue: pieceStr) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown chess piece '\(pieceStr)'. Use king, queen, rook, bishop, knight, or pawn.")
        }
        let mesh = try ChessAndPrecisionGenerators.chessPiece(
            piece: piece,
            height: args["height"]?.doubleValue,
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "Staunton\(piece.rawValue.capitalized)",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Chess Piece"
        )
    }

    private func handleSceneAddChessSet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let styleStr = args["style"]?.stringValue ?? "luxuryGoldObsidian"
        guard let style = ChessSetStyle(rawValue: styleStr) else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unknown chess set style '\(styleStr)'.")
        }
        let boardSize = args["boardSize"]?.doubleValue ?? 0.56
        let midGamePose = args["midGamePose"]?.boolValue ?? true
        let (cmd, plan) = try ChessSetBuilder.makeAtomicCommand(
            for: snapshot,
            style: style,
            boardSize: boardSize,
            midGamePose: midGamePose
        )
        let (updated, _, _) = try await host.applyCommand(cmd, label: "Add Luxury Chess Set")
        let hist = await host.readHistorySummary()
        return .json(.object([
            "boardObjectID": .string(plan.boardObjectID.uuidString),
            "pieceCount": .int(Int64(plan.pieceCount)),
            "style": .string(style.rawValue),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V3.6 Watertight Concert Grand Piano & Concert Bench Generators

    private func handleObjectAddGrandPiano(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AcousticInstrumentGenerators.concertGrandPiano(
            length: args["length"]?.doubleValue ?? 2.25,
            width: args["width"]?.doubleValue ?? 1.52,
            lidAngleDegrees: args["lidAngleDegrees"]?.doubleValue ?? 36.0
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ConcertGrandPiano", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let keysSlot: MaterialID? = try args["keysMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, brassSlot, keysSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Concert Grand Piano (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPianoBench(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AcousticInstrumentGenerators.pianoBench(
            width: args["width"]?.doubleValue ?? 0.86,
            depth: args["depth"]?.doubleValue ?? 0.38,
            height: args["height"]?.doubleValue ?? 0.49
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PianoBench", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let leatherSlot: MaterialID? = try args["leatherMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, leatherSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Piano Bench (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V3.7 Watertight Striped Coastal Lighthouse & Sea-Cliff Island

    private func handleObjectAddLighthouse(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CoastalLighthouseGenerator.lighthouseTower(
            height: args["height"]?.doubleValue ?? 9.5,
            baseRadius: args["baseRadius"]?.doubleValue ?? 1.45,
            topRadius: args["topRadius"]?.doubleValue ?? 0.88,
            stripes: Int(args["stripes"]?.intValue ?? 5),
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CoastalLighthouse", in: snapshot)
        let whiteSlot: MaterialID? = try args["whiteMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let redSlot: MaterialID? = try args["redMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let beaconSlot: MaterialID? = try args["beaconMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [whiteSlot, redSlot, beaconSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Lighthouse (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCliffIsland(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CoastalLighthouseGenerator.cliffIsland(
            radius: args["radius"]?.doubleValue ?? 6.5,
            height: args["height"]?.doubleValue ?? 3.2,
            plateauRadius: args["plateauRadius"]?.doubleValue ?? 2.6,
            seed: Int(args["seed"]?.intValue ?? 421),
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "CliffIsland",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Cliff Island"
        )
    }

    private func handleObjectAddFountain(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try BotanicalConservatoryGenerators.tieredFountain(
            basinRadius: args["basinRadius"]?.doubleValue ?? 1.65,
            height: args["height"]?.doubleValue ?? 2.35,
            tiers: Int(args["tiers"]?.intValue ?? 2),
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TieredFountain", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let waterSlot: MaterialID? = try args["waterMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, waterSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Fountain (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPlanter(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try BotanicalConservatoryGenerators.ornatePlanter(
            radius: args["radius"]?.doubleValue ?? 0.52,
            height: args["height"]?.doubleValue ?? 0.78,
            segments: Int(args["segments"]?.intValue ?? 32)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "OrnatePlanter", in: snapshot)
        let potSlot: MaterialID? = try args["potMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let soilSlot: MaterialID? = try args["soilMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [potSlot, soilSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Planter (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPagodaRoof(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try JapaneseArchitectureGenerators.pagodaRoof(
            width: args["width"]?.doubleValue ?? 4.6,
            depth: args["depth"]?.doubleValue ?? 4.6,
            height: args["height"]?.doubleValue ?? 1.45,
            eaveFlare: args["eaveFlare"]?.doubleValue ?? 0.34,
            segments: Int(args["segments"]?.intValue ?? 12)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PagodaRoof", in: snapshot)
        let tileSlot: MaterialID? = try args["tileMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let soffitSlot: MaterialID? = try args["soffitMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [tileSlot, soffitSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Pagoda Roof (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddToriiGate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try JapaneseArchitectureGenerators.toriiGate(
            span: args["span"]?.doubleValue ?? 3.2,
            height: args["height"]?.doubleValue ?? 4.2,
            pillarRadius: args["pillarRadius"]?.doubleValue ?? 0.18,
            segments: Int(args["segments"]?.intValue ?? 20)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ToriiGate", in: snapshot)
        let vermilionSlot: MaterialID? = try args["vermilionMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let capSlot: MaterialID? = try args["capMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [vermilionSlot, capSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Torii Gate (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCeramicTeapot(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SculpturalAtelierGenerators.ceramicTeapot(
            bodyRadius: args["bodyRadius"]?.doubleValue ?? 0.52,
            height: args["height"]?.doubleValue ?? 0.72,
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CeramicTeapot", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lidSlot: MaterialID? = try (args["lidMaterial"]?.stringValue ?? args["bodyMaterial"]?.stringValue).map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, lidSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Ceramic Teapot (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPillarCandle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SculpturalAtelierGenerators.pillarCandle(
            radius: args["radius"]?.doubleValue ?? 0.16,
            height: args["height"]?.doubleValue ?? 0.52,
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PillarCandle", in: snapshot)
        let waxSlot: MaterialID? = try args["waxMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let wickSlot: MaterialID? = try args["wickMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let flameSlot: MaterialID? = try args["flameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [waxSlot, wickSlot, flameSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Pillar Candle (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddConceptSupercar(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AutomotiveDesignGenerators.conceptSupercar(
            length: args["length"]?.doubleValue ?? 4.65,
            width: args["width"]?.doubleValue ?? 2.04,
            height: args["height"]?.doubleValue ?? 1.16,
            segments: Int(args["segments"]?.intValue ?? 26)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ConceptSupercar", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassSlot: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ledSlot: MaterialID? = try args["ledMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let carbonSlot: MaterialID? = try args["carbonMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, glassSlot, ledSlot, carbonSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Concept Supercar (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddAlloyWheel(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AutomotiveDesignGenerators.alloyWheel(
            radius: args["radius"]?.doubleValue ?? 0.36,
            width: args["width"]?.doubleValue ?? 0.28,
            spokes: Int(args["spokes"]?.intValue ?? 5),
            segments: Int(args["segments"]?.intValue ?? 32)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AlloyWheel", in: snapshot)
        let tireSlot: MaterialID? = try args["tireMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let rimSlot: MaterialID? = try args["rimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brakeSlot: MaterialID? = try args["brakeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [tireSlot, rimSlot, brakeSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Alloy Wheel (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCastleTower(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MedievalArchitectureGenerators.castleTower(
            radius: args["radius"]?.doubleValue ?? 2.1,
            height: args["height"]?.doubleValue ?? 8.4,
            merlons: Int(args["merlons"]?.intValue ?? 10),
            hasSpireRoof: args["hasSpireRoof"]?.boolValue ?? true,
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CastleTower", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofSlot: MaterialID? = try args["roofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, roofSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Castle Tower (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddBattlementWall(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MedievalArchitectureGenerators.battlementWall(
            length: args["length"]?.doubleValue ?? 7.5,
            height: args["height"]?.doubleValue ?? 4.6,
            thickness: args["thickness"]?.doubleValue ?? 1.15,
            merlons: Int(args["merlons"]?.intValue ?? 6)
        )
        return try await commitGeneratedMesh(
            mesh: mesh,
            defaultName: "BattlementWall",
            args: args,
            snapshot: snapshot,
            actionPrefix: "Add Battlement Wall"
        )
    }

    private func handleObjectAddVintageCamera(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try OpticalEquipmentGenerators.vintageCamera(
            width: args["width"]?.doubleValue ?? 1.42,
            height: args["height"]?.doubleValue ?? 0.80,
            depth: args["depth"]?.doubleValue ?? 0.36,
            segments: Int(args["segments"]?.intValue ?? 24)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "RangefinderCamera", in: snapshot)
        let metalSlot: MaterialID? = try args["metalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let gripSlot: MaterialID? = try args["gripMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassSlot: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [metalSlot, gripSlot, glassSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Rangefinder Camera (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCameraLens(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try OpticalEquipmentGenerators.cameraLens(
            radius: args["radius"]?.doubleValue ?? 0.28,
            length: args["length"]?.doubleValue ?? 0.64,
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PrimeCinemaLens", in: snapshot)
        let barrelSlot: MaterialID? = try args["barrelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ringSlot: MaterialID? = try args["ringMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassSlot: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [barrelSlot, ringSlot, glassSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Camera Lens (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddViolin(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try StringInstrumentGenerators.classicalViolin(
            length: args["length"]?.doubleValue ?? 1.24,
            width: args["width"]?.doubleValue ?? 0.44,
            bodyDepth: args["bodyDepth"]?.doubleValue ?? 0.095,
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "StradivariusViolin", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ebonySlot: MaterialID? = try args["ebonyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accentSlot: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, ebonySlot, accentSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Classical Violin (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddViolinBow(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try StringInstrumentGenerators.violinBow(
            length: args["length"]?.doubleValue ?? 1.48,
            segments: Int(args["segments"]?.intValue ?? 18)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ViolinBow", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let hairSlot: MaterialID? = try args["hairMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, hairSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Violin Bow (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddSailingYacht(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MaritimeVesselGenerators.sailingYacht(
            length: args["length"]?.doubleValue ?? 7.4,
            beam: args["beam"]?.doubleValue ?? 2.05,
            mastHeight: args["mastHeight"]?.doubleValue ?? 8.2,
            segments: Int(args["segments"]?.intValue ?? 24)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SailingYacht", in: snapshot)
        let hullSlot: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mastSlot: MaterialID? = try args["mastMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let sailSlot: MaterialID? = try args["sailMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullSlot, mastSlot, sailSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Sailing Yacht (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddHarborPier(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MaritimeVesselGenerators.harborPier(
            length: args["length"]?.doubleValue ?? 8.0,
            width: args["width"]?.doubleValue ?? 2.6,
            deckHeight: args["deckHeight"]?.doubleValue ?? 0.72,
            pilings: Int(args["pilings"]?.intValue ?? 5)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "HarborPier", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ironSlot: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, ironSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Harbor Pier (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneHealthAudit(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var meshCount = 0
        var lightCount = 0
        var cameraCount = 0
        var totalTriangles = 0
        var unassignedSlotObjects: [String] = []
        var referencedMaterials = Set<MaterialID>()
        var warnings: [String] = []
        var recommendations: [String] = []

        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        var hasBounds = false

        for id in snapshot.objectOrder {
            guard let obj = snapshot.objects[id] else { continue }
            switch obj.kind {
            case .mesh(let mData):
                meshCount += 1
                if let mesh = snapshot.meshes[mData.meshID] {
                    totalTriangles += Int(ModifierStackEvaluator.derivedTriangleCount(of: mesh))
                    let b = mesh.bounds
                    let mat = snapshot.worldMatrix(objectID: id)
                    for c in [
                        SIMD3(b.min.x, b.min.y, b.min.z), SIMD3(b.max.x, b.max.y, b.max.z)
                    ] {
                        let w4 = mat * SIMD4<Double>(c.x, c.y, c.z, 1.0)
                        minP = simd_min(minP, SIMD3(w4.x, w4.y, w4.z))
                        maxP = simd_max(maxP, SIMD3(w4.x, w4.y, w4.z))
                        hasBounds = true
                    }
                }
                if mData.materialSlots.isEmpty || mData.materialSlots.allSatisfy({ $0 == nil }) {
                    unassignedSlotObjects.append(obj.name)
                }
                for mID in mData.materialSlots.compactMap({ $0 }) {
                    referencedMaterials.insert(mID)
                }
            case .light:
                lightCount += 1
            case .camera:
                cameraCount += 1
            case .empty:
                break
            }
        }

        let unusedMaterialCount = snapshot.materials.keys.filter { !referencedMaterials.contains($0) }.count
        let extent = hasBounds ? simd_length(maxP - minP) : 0.0
        let scaleCategory: String = !hasBounds ? "empty" : (extent < 0.15 ? "micro" : (extent > 200.0 ? "macro" : "standard"))

        if cameraCount == 0 {
            warnings.append("No scene camera exists.")
            recommendations.append("Call camera_frame_subject or object_add_camera to add a framing camera.")
        }
        if lightCount == 0 && snapshot.environment.ambientIntensity < 0.25 {
            warnings.append("Scene has 0 lights and low ambient intensity (\(snapshot.environment.ambientIntensity)).")
            recommendations.append("Call scene_auto_light to install a bounds-calibrated 3-point cinema lighting rig.")
        }
        if !unassignedSlotObjects.isEmpty {
            warnings.append("\(unassignedSlotObjects.count) mesh object(s) have no assigned material.")
            recommendations.append("Assign PBR materials with material_assign or material_create.")
        }
        for mat in snapshot.materials.values where mat.transmissionFactor > 0.5 && mat.roughnessFactor > 0.35 {
            warnings.append("Transmissive material '\(mat.name)' has high roughness (\(mat.roughnessFactor)); glass may appear overly frosted.")
        }

        let healthScore = max(0, 100 - warnings.count * 15)
        return .json(.object([
            "healthScore": .int(Int64(healthScore)),
            "meshObjectCount": .int(Int64(meshCount)),
            "lightCount": .int(Int64(lightCount)),
            "cameraCount": .int(Int64(cameraCount)),
            "totalTriangles": .int(Int64(totalTriangles)),
            "materialCount": .int(Int64(snapshot.materials.count)),
            "unusedMaterialCount": .int(Int64(unusedMaterialCount)),
            "scaleCategory": .string(scaleCategory),
            "sceneDiagonalMeters": .double(extent),
            "toneMapper": .string(snapshot.environment.postProcess.toneMapper.rawValue),
            "warnings": .array(warnings.map { .string($0) }),
            "recommendations": .array(recommendations.map { .string($0) })
        ]))
    }

    private func handleSceneAutoLight(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let moodStr = args["mood"]?.stringValue ?? "dramaticNoir"
        guard let mood = CinemaLightingMood(rawValue: moodStr) else {
            throw MCPToolError(
                code: "INVALID_MOOD",
                message: "Unknown cinema lighting mood '\(moodStr)'.",
                suggestedAction: "Use dramaticNoir, goldenCinema, arcticAurora, productStudio, or neonCyberpunk."
            )
        }
        let replaceExisting = args["replaceExistingLights"]?.boolValue ?? false
        let rig = CinemaAutoLightRig.buildRigCommands(for: snapshot, mood: mood, replaceExistingLights: replaceExisting)
        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: rig.commands, label: "Auto-Light (\(mood.displayName))"),
            label: "Auto-Light (\(mood.displayName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "mood": .string(mood.rawValue),
            "addedLights": .array(rig.lightNames.map { .string($0) }),
            "subjectCenter": .array([.double(rig.subjectCenter.x), .double(rig.subjectCenter.y), .double(rig.subjectCenter.z)]),
            "subjectRadius": .double(rig.subjectRadius),
            "environmentPreset": .string(updated.environment.preset.rawValue),
            "toneMapper": .string(updated.environment.postProcess.toneMapper.rawValue),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddArtDecoSkyscraper(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ArtDecoMetropolisGenerators.artDecoSkyscraper(
            width: args["width"]?.doubleValue ?? 4.6,
            depth: args["depth"]?.doubleValue ?? 4.6,
            height: args["height"]?.doubleValue ?? 18.0,
            tiers: Int(args["tiers"]?.intValue ?? 4)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ArtDecoTower", in: snapshot)
        let masonrySlot: MaterialID? = try args["masonryMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let windowSlot: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let spireSlot: MaterialID? = try args["spireMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [masonrySlot, windowSlot, spireSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Art-Deco Skyscraper (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddRetroRocket(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try ArtDecoMetropolisGenerators.retroRocketShip(
            height: args["height"]?.doubleValue ?? 6.2,
            radius: args["radius"]?.doubleValue ?? 0.92,
            segments: Int(args["segments"]?.intValue ?? 36)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "RetroRocket", in: snapshot)
        let hullSlot: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let trimSlot: MaterialID? = try args["trimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowSlot: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullSlot, trimSlot, glowSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Retro Rocket (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddSteamLocomotive(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try RailwayHeritageGenerators.steamLocomotive(
            length: args["length"]?.doubleValue ?? 9.2,
            width: args["width"]?.doubleValue ?? 2.45,
            height: args["height"]?.doubleValue ?? 3.75,
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SteamLocomotive", in: snapshot)
        let ironSlot: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lampSlot: MaterialID? = try args["lampMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [ironSlot, brassSlot, lampSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Steam Locomotive (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddStoneViaduct(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try RailwayHeritageGenerators.stoneViaduct(
            span: args["span"]?.doubleValue ?? 30.0,
            width: args["width"]?.doubleValue ?? 3.8,
            height: args["height"]?.doubleValue ?? 9.5,
            arches: Int(args["arches"]?.intValue ?? 5),
            segments: Int(args["segments"]?.intValue ?? 18)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "StoneViaduct", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let railSlot: MaterialID? = try args["railMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, railSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Stone Viaduct (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPyramid(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AncientMonumentGenerators.steppedPyramid(
            baseWidth: args["baseWidth"]?.doubleValue ?? 14.0,
            height: args["height"]?.doubleValue ?? 10.5,
            steps: Int(args["steps"]?.intValue ?? 7)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GreatPyramid", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldSlot: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, goldSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Monumental Pyramid (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddObelisk(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AncientMonumentGenerators.ancientObelisk(
            baseWidth: args["baseWidth"]?.doubleValue ?? 1.15,
            height: args["height"]?.doubleValue ?? 7.8
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AncientObelisk", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldSlot: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, goldSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Granite Obelisk (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddHotAirBalloon(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SteampunkAviationGenerators.hotAirBalloon(
            envelopeRadius: args["envelopeRadius"]?.doubleValue ?? 2.4,
            height: args["height"]?.doubleValue ?? 7.4,
            segments: Int(args["segments"]?.intValue ?? 48)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "HotAirBalloon", in: snapshot)
        let silkSlot: MaterialID? = try args["silkMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let basketSlot: MaterialID? = try args["basketMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let flameSlot: MaterialID? = try args["flameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [silkSlot, basketSlot, flameSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Hot-Air Balloon (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddChandelier(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SteampunkAviationGenerators.ornateChandelier(
            radius: args["radius"]?.doubleValue ?? 1.15,
            height: args["height"]?.doubleValue ?? 1.65,
            arms: Int(args["arms"]?.intValue ?? 8),
            segments: Int(args["segments"]?.intValue ?? 20)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CrystalChandelier", in: snapshot)
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let crystalSlot: MaterialID? = try args["crystalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let flameSlot: MaterialID? = try args["flameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [brassSlot, crystalSlot, flameSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Crystal Chandelier (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddBookshelf(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try PalaceAtelierGenerators.grandBookshelf(
            width: args["width"]?.doubleValue ?? 2.6,
            height: args["height"]?.doubleValue ?? 3.2,
            depth: args["depth"]?.doubleValue ?? 0.54,
            tiers: Int(args["tiers"]?.intValue ?? 5)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GrandBookshelf", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bookSlot: MaterialID? = try args["bookMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, bookSlot, brassSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Grand Bookshelf (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddFireplace(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try PalaceAtelierGenerators.ornateFireplace(
            width: args["width"]?.doubleValue ?? 2.4,
            height: args["height"]?.doubleValue ?? 2.6,
            depth: args["depth"]?.doubleValue ?? 0.72
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "OrnateFireplace", in: snapshot)
        let marbleSlot: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ironSlot: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let fireSlot: MaterialID? = try args["fireMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [marbleSlot, ironSlot, fireSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Ornate Fireplace (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddSubmersible(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try DeepSeaExplorationGenerators.bathysphereSubmersible(
            radius: args["radius"]?.doubleValue ?? 1.15,
            length: args["length"]?.doubleValue ?? 4.2,
            segments: Int(args["segments"]?.intValue ?? 28)
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "DeepSeaSubmersible", in: snapshot)
        let hullSlot: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let viewSlot: MaterialID? = try args["viewportMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lightSlot: MaterialID? = try args["lightMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullSlot, viewSlot, lightSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Deep-Sea Submersible (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCoralReef(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try DeepSeaExplorationGenerators.coralReefCluster(
            radius: args["radius"]?.doubleValue ?? 1.6,
            height: args["height"]?.doubleValue ?? 1.8,
            seed: UInt32(max(1, args["seed"]?.intValue ?? 421))
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CoralReefCluster", in: snapshot)
        let coralSlot: MaterialID? = try args["coralMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let polypSlot: MaterialID? = try args["polypMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [coralSlot, polypSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Coral Reef Cluster (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddKatana(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MasterCraftGenerators.katanaSword(
            bladeLength: args["bladeLength"]?.doubleValue ?? 0.78,
            standIncluded: args["standIncluded"]?.boolValue ?? true
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "DamascusKatana", in: snapshot)
        let bladeSlot: MaterialID? = try args["bladeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let fitSlot: MaterialID? = try args["fittingsMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lacqSlot: MaterialID? = try args["lacquerMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bladeSlot, fitSlot, lacqSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Forged Katana (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddAntiqueGlobe(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MasterCraftGenerators.antiqueGlobe(
            radius: args["radius"]?.doubleValue ?? 0.34,
            height: args["height"]?.doubleValue ?? 1.15
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AntiqueGlobe", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let globeSlot: MaterialID? = try args["globeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, brassSlot, globeSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Antique Globe (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleRenderTurntableMP4(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outPath = try requireString("outputPath", in: args)
        let outURL = resolvePathURL(outPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let frameCount = max(8, min(120, args["frames"]?.intValue ?? 24))
        let width = max(160, min(1920, (args["width"]?.intValue ?? 640) & ~1))
        let height = max(120, min(1080, (args["height"]?.intValue ?? 360) & ~1))
        let fps = max(12, min(60, args["fps"]?.intValue ?? 24))
        let spp = max(2, min(64, args["spp"]?.intValue ?? 12))
        let elevDeg = max(-10.0, min(70.0, args["elevationDegrees"]?.doubleValue ?? 18.0))

        let startTime = CFAbsoluteTimeGetCurrent()
        let evaluator = SceneEvaluator()
        let initialPacket = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        let bounds = initialPacket.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.2, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45
        let elevRad = elevDeg * (.pi / 180.0)
        let horizR = dist * cos(elevRad)
        let elevY = dist * sin(elevRad)

        let tracer = try MetalPathTracer()
        let ptSettings = PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
        var framePNGs: [Data] = []
        framePNGs.reserveCapacity(frameCount)
        for i in 0..<frameCount {
            let angle = (Double(i) / Double(frameCount)) * 2.0 * .pi
            let eye = center + SIMD3<Double>(sin(angle) * horizR, elevY, cos(angle) * horizR)
            let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(width) / Double(height))
            let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(width) / Double(height))
            let out = try tracer.renderFrame(packet: pkt, width: width, height: height, settings: ptSettings)
            framePNGs.append(out.pngData)
        }

        let req = MovieExportRequest(outputURL: outURL, format: .mp4H264, width: width, height: height, fps: fps, overwrite: true)
        let movie = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: req)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return .json(.object([
            "outputPath": .string(movie.outputURL.path),
            "frames": .int(Int64(movie.frameCount)),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "fps": .int(Int64(fps)),
            "spp": .int(Int64(spp)),
            "durationSeconds": .double(movie.durationSeconds),
            "bytes": .int(movie.bytes),
            "sha256": .string(movie.sha256),
            "renderTimeMs": .double(elapsedMs)
        ]))
    }

    private func handleScenePaletteHarmonize(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let palette = args["palette"]?.stringValue ?? "warmMuseum"
        let strength = max(0.0, min(1.0, args["strength"]?.doubleValue ?? 0.45))

        let tint: SIMD3<Double>
        let desat: Double
        let targetLook: ColorGradeLook
        switch palette {
        case "warmMuseum":
            tint = SIMD3(1.10, 0.98, 0.84); desat = 0.12; targetLook = .kodak2383
        case "cyberpunkNeon":
            tint = SIMD3(0.84, 1.04, 1.22); desat = 0.0; targetLook = .cyberNoir
        case "nordicMinimal":
            tint = SIMD3(0.95, 0.99, 1.04); desat = 0.35; targetLook = .neutral
        case "royalBaroque":
            tint = SIMD3(1.12, 0.94, 0.78); desat = 0.08; targetLook = .kodak2383
        case "noirMonochrome":
            tint = SIMD3(0.96, 0.98, 1.02); desat = 0.88; targetLook = .bleachBypass
        default:
            throw MCPToolError(code: "INVALID_PALETTE", message: "Unknown palette '\(palette)'.", suggestedAction: "Use warmMuseum, cyberpunkNeon, nordicMinimal, royalBaroque, or noirMonochrome.")
        }

        var commands: [DocumentCommand] = []
        var updatedMaterials = 0
        for mat in snapshot.materials.values.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            // Preserve pure emissive lights untouched
            let emMax = max(mat.emissiveFactor.x, max(mat.emissiveFactor.y, mat.emissiveFactor.z))
            if emMax > 0.5 { continue }
            var copy = mat
            let rgb = SIMD3<Double>(mat.baseColorFactor.x, mat.baseColorFactor.y, mat.baseColorFactor.z)
            let lum = rgb.x * 0.2126 + rgb.y * 0.7152 + rgb.z * 0.0722
            let desaturated = rgb + (SIMD3<Double>(repeating: lum) - rgb) * (desat * strength)
            let graded = SIMD3<Double>(
                max(0.0, min(1.0, desaturated.x * (1.0 + (tint.x - 1.0) * strength))),
                max(0.0, min(1.0, desaturated.y * (1.0 + (tint.y - 1.0) * strength))),
                max(0.0, min(1.0, desaturated.z * (1.0 + (tint.z - 1.0) * strength)))
            )
            copy.baseColorFactor = SIMD4<Double>(graded.x, graded.y, graded.z, mat.baseColorFactor.w)
            commands.append(.updateMaterial(material: copy))
            updatedMaterials += 1
        }
        var env = snapshot.environment
        env.postProcess.colorLook = targetLook
        commands.append(.updateEnvironment(env))

        let (updatedSnap, _, _) = try await host.applyCommand(
            .batch(commands: commands, label: "Harmonize Palette (\(palette))"),
            label: "Harmonize Palette (\(palette))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "palette": .string(palette),
            "strength": .double(strength),
            "colorLook": .string(targetLook.rawValue),
            "materialsHarmonized": .int(Int64(updatedMaterials)),
            "revision": .int(Int64(updatedSnap.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddSatellite(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try OrbitalAerospaceGenerators.orbitalSatellite(
            wingSpan: args["wingSpan"]?.doubleValue ?? 7.4,
            bodyLength: args["bodyLength"]?.doubleValue ?? 1.9
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "OrbitalSatellite", in: snapshot)
        let foilSlot: MaterialID? = try args["foilMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let solarSlot: MaterialID? = try args["solarMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let sensorSlot: MaterialID? = try args["sensorMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [foilSlot, solarSlot, sensorSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Orbital Satellite (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddLunarRover(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try OrbitalAerospaceGenerators.lunarRover(
            length: args["length"]?.doubleValue ?? 3.1,
            width: args["width"]?.doubleValue ?? 2.05
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "LunarRover", in: snapshot)
        let chassisSlot: MaterialID? = try args["chassisMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let wheelSlot: MaterialID? = try args["wheelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lightSlot: MaterialID? = try args["lightMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [chassisSlot, wheelSlot, lightSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Lunar Rover (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddClockTower(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try VictorianHeritageGenerators.clockTower(
            width: args["width"]?.doubleValue ?? 4.2,
            height: args["height"]?.doubleValue ?? 22.0
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GrandClockTower", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bronzeSlot: MaterialID? = try args["bronzeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let dialSlot: MaterialID? = try args["dialMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, bronzeSlot, dialSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Grand Clock Tower (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddStreetcar(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try VictorianHeritageGenerators.vintageStreetcar(
            length: args["length"]?.doubleValue ?? 7.6,
            width: args["width"]?.doubleValue ?? 2.25,
            height: args["height"]?.doubleValue ?? 3.25
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VintageStreetcar", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let trimSlot: MaterialID? = try args["trimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowSlot: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, trimSlot, glowSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Vintage Streetcar (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddBiplane(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try GoldenAgeAtelierGenerators.vintageBiplane(
            wingSpan: args["wingSpan"]?.doubleValue ?? 7.8,
            length: args["length"]?.doubleValue ?? 6.2
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VintageBiplane", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let metalSlot: MaterialID? = try args["metalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lightSlot: MaterialID? = try args["lightMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, metalSlot, lightSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Vintage Biplane (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddTiffanyLamp(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try GoldenAgeAtelierGenerators.tiffanyLamp(
            height: args["height"]?.doubleValue ?? 0.68,
            shadeRadius: args["shadeRadius"]?.doubleValue ?? 0.26
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TiffanyLamp", in: snapshot)
        let bronzeSlot: MaterialID? = try args["bronzeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let shadeSlot: MaterialID? = try args["shadeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bulbSlot: MaterialID? = try args["bulbMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bronzeSlot, shadeSlot, bulbSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Tiffany Lamp (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddConcertHarp(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SymphonyAtelierGenerators.concertHarp(
            height: args["height"]?.doubleValue ?? 1.88,
            width: args["width"]?.doubleValue ?? 0.98
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ConcertGrandHarp", in: snapshot)
        let frameSlot: MaterialID? = try args["frameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let sbSlot: MaterialID? = try args["soundboardMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let strSlot: MaterialID? = try args["stringMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [frameSlot, sbSlot, strSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Concert Grand Harp (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddObservatoryDome(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try SymphonyAtelierGenerators.observatoryDome(
            radius: args["radius"]?.doubleValue ?? 3.2,
            height: args["height"]?.doubleValue ?? 6.4
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ObservatoryDome", in: snapshot)
        let masonrySlot: MaterialID? = try args["masonryMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let domeSlot: MaterialID? = try args["domeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let scopeSlot: MaterialID? = try args["telescopeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [masonrySlot, domeSlot, scopeSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Observatory Dome (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleCameraCreateOrbitRing(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let prefix = args["prefix"]?.stringValue ?? "Orbit"
        let distScale = max(0.6, min(4.0, args["distanceScale"]?.doubleValue ?? 1.45))
        let focalMM = max(18.0, min(135.0, args["focalLengthMM"]?.doubleValue ?? 35.0))

        let evaluator = SceneEvaluator()
        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
        let bounds = pkt.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.2, simd_length(bounds.extents)) : 4.0
        let d = diag * distScale

        let specs: [(String, SIMD3<Double>)] = [
            ("\(prefix)Front",        center + SIMD3(0.0, d * 0.24,  d)),
            ("\(prefix)ThreeQuarter", center + SIMD3(d * 0.72, d * 0.34, d * 0.72)),
            ("\(prefix)Profile",      center + SIMD3(d, d * 0.22, 0.0)),
            ("\(prefix)Rear",         center + SIMD3(-d * 0.55, d * 0.30, -d * 0.85)),
            ("\(prefix)Top",          center + SIMD3(0.0, d * 1.15, d * 0.18))
        ]

        var cmds: [DocumentCommand] = []
        var createdNames: [String] = []
        var heroCamID: ObjectID? = nil
        for (rawName, eye) in specs {
            let camID = ObjectID()
            let uniqueName = makeUniqueName(base: rawName, in: snapshot)
            let lookTransform = CameraMath.cameraWorldTransform(eye: eye, target: center)
            let camData = CameraData(
                projection: .perspective(focalLengthMM: focalMM),
                nearClip: 0.05,
                farClip: max(500.0, d * 25.0),
                showSafeFrame: true,
                lockedToView: false
            )
            let obj = SceneObject(
                id: camID,
                name: uniqueName,
                collectionID: snapshot.rootCollectionID,
                transform: lookTransform,
                kind: .camera(camData)
            )
            cmds.append(.addObject(object: obj, mesh: nil, meshName: nil))
            createdNames.append(uniqueName)
            if rawName.hasSuffix("ThreeQuarter") {
                heroCamID = camID
            }
        }
        if let heroCamID {
            cmds.append(.setActiveCamera(heroCamID))
        }

        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: cmds, label: "Create 5-Angle Orbit Camera Rig"),
            label: "Create 5-Angle Orbit Camera Rig"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "cameras": .array(createdNames.map { .string($0) }),
            "activeCamera": .string(createdNames.first(where: { $0.contains("ThreeQuarter") }) ?? createdNames[0]),
            "targetCenter": .array([.double(center.x), .double(center.y), .double(center.z)]),
            "orbitDistance": .double(d),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneExportShowcaseBundle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outDirStr = try requireString("outputDirectory", in: args)
        let outDir = resolvePathURL(outDirStr)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let rawStem = args["bundleName"]?.stringValue ?? snapshot.name
        let stem = rawStem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MacPolyShowcase" : rawStem
        let width = max(160, min(2048, args["width"]?.intValue ?? 960))
        let height = max(120, min(2048, args["height"]?.intValue ?? 600))
        let spp = max(4, min(128, args["spp"]?.intValue ?? 32))
        let bounces = max(2, min(12, args["bounces"]?.intValue ?? 6))

        func sha256Hex(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        let startTime = CFAbsoluteTimeGetCurrent()
        let evaluator = SceneEvaluator()
        let allLosses = Set(ExchangeLossCode.allCases)

        // 1. Native .macpoly package
        let macpolyURL = outDir.appendingPathComponent("\(stem).macpoly")
        _ = try PackageWriter().write(snapshot: snapshot, to: macpolyURL)

        // 2. Apple Quick Look / RealityKit .usdz
        let (usdzData, _) = try USDExporter.exportUSDZ(
            snapshot: snapshot,
            options: USDExportOptions(includeAnimation: true, approvedLosses: allLosses, evaluator: evaluator)
        )
        let usdzURL = outDir.appendingPathComponent("\(stem).usdz")
        try usdzData.write(to: usdzURL, options: .atomic)

        // 3. Khronos glTF 2.0 .glb
        let glbURL = outDir.appendingPathComponent("\(stem).glb")
        _ = try GLBExporter.exportGLB(
            snapshot: snapshot,
            to: glbURL,
            options: GLBExportOptions(approvedLosses: allLosses, evaluator: evaluator)
        )
        let glbData = try Data(contentsOf: glbURL)

        // 4. Hardware Metal Path-Traced Beauty PNG
        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, aspectRatio: Double(width) / Double(height))
        let tracer = try MetalPathTracer()
        let ptOut = try tracer.renderFrame(
            packet: pkt,
            width: width,
            height: height,
            settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: bounces, enableDenoiser: true)
        )
        let pngURL = outDir.appendingPathComponent("\(stem)_Beauty.png")
        try ptOut.pngData.write(to: pngURL, options: .atomic)

        let totalMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        let manifest: JSONValue = .object([
            "bundleName": .string(stem),
            "macpolyPath": .string(macpolyURL.path),
            "usdzPath": .string(usdzURL.path),
            "usdzSHA256": .string(sha256Hex(usdzData)),
            "glbPath": .string(glbURL.path),
            "glbSHA256": .string(sha256Hex(glbData)),
            "beautyPNGPath": .string(pngURL.path),
            "beautyPNGSHA256": .string(sha256Hex(ptOut.pngData)),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "spp": .int(Int64(spp)),
            "visibleTriangles": .int(Int64(pkt.stats.visibleTriangleCount)),
            "renderTimeMs": .double(ptOut.renderTimeMilliseconds),
            "totalBundleTimeMs": .double(totalMs)
        ])
        let manifestURL = outDir.appendingPathComponent("bundle-manifest.json")
        let manifestData = try JSONEncoder().encode(manifest)
        try manifestData.write(to: manifestURL, options: .atomic)

        return .json(manifest)
    }

    private func handleObjectAddAirship(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MaritimeFantasyGenerators.steampunkAirship(
            length: args["length"]?.doubleValue ?? 10.5,
            radius: args["radius"]?.doubleValue ?? 2.05
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SteampunkAirship", in: snapshot)
        let envSlot: MaterialID? = try args["envelopeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowSlot: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [envSlot, brassSlot, glowSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Steampunk Airship (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddGalleon(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try MaritimeFantasyGenerators.medievalGalleon(
            length: args["length"]?.doubleValue ?? 11.0,
            width: args["width"]?.doubleValue ?? 3.2,
            height: args["height"]?.doubleValue ?? 9.5
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TreasureGalleon", in: snapshot)
        let hullSlot: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let sailSlot: MaterialID? = try args["sailMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldSlot: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullSlot, sailSlot, goldSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Treasure Galleon (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPipeOrgan(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CathedralHeritageGenerators.grandPipeOrgan(
            width: args["width"]?.doubleValue ?? 5.4,
            height: args["height"]?.doubleValue ?? 7.2,
            depth: args["depth"]?.doubleValue ?? 2.0
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GrandPipeOrgan", in: snapshot)
        let caseSlot: MaterialID? = try args["caseMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let pipeSlot: MaterialID? = try args["pipeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let keysSlot: MaterialID? = try args["keysMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [caseSlot, pipeSlot, keysSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Grand Pipe Organ (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddRoseWindow(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CathedralHeritageGenerators.gothicRoseWindow(
            radius: args["radius"]?.doubleValue ?? 2.6,
            depth: args["depth"]?.doubleValue ?? 0.42
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GothicRoseWindow", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldSlot: MaterialID? = try args["goldTrimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassSlot: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, goldSlot, glassSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Gothic Rose Window (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneAutoPlaceOnGround(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let groundY = args["groundY"]?.doubleValue ?? 0.0
        var targetIDs: Set<ObjectID> = []
        if let list = args["objects"]?.arrayValue, !list.isEmpty {
            for item in list {
                if let ref = item.stringValue {
                    targetIDs.insert(try resolveObject(ref, in: snapshot).id)
                }
            }
        }
        let evaluator = SceneEvaluator()
        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)

        var cmds: [DocumentCommand] = []
        var adjustedNames: [String] = []
        for inst in pkt.instances {
            guard let obj = snapshot.objects[inst.objectID] else { continue }
            if !targetIDs.isEmpty && !targetIDs.contains(inst.objectID) { continue }
            if targetIDs.isEmpty && inst.worldBounds.extents.y < 1e-3 { continue }
            guard inst.worldBounds.isValid else { continue }
            let deltaY = groundY - inst.worldBounds.min.y
            if abs(deltaY) < 1e-6 { continue }
            var t = obj.transform
            t.translation.y += deltaY
            cmds.append(.setTransform(objectID: obj.id, transform: t))
            adjustedNames.append(obj.name)
        }
        var rev = snapshot.revision
        if !cmds.isEmpty {
            let (updated, _, _) = try await host.applyCommand(
                .batch(commands: cmds, label: "Auto-Place on Ground (Y=\(groundY))"),
                label: "Auto-Place on Ground"
            )
            rev = updated.revision
        }
        let hist = await host.readHistorySummary()
        return .json(.object([
            "groundY": .double(groundY),
            "adjustedCount": .int(Int64(adjustedNames.count)),
            "adjustedObjects": .array(adjustedNames.map { .string($0) }),
            "revision": .int(Int64(rev)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleRenderPathTracedContactSheet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let totalW = max(320, min(2048, args["width"]?.intValue ?? 800))
        let totalH = max(240, min(2048, args["height"]?.intValue ?? 600))
        let qW = max(160, totalW / 2)
        let qH = max(120, totalH / 2)
        let outW = qW * 2
        let outH = qH * 2
        let spp = max(4, min(64, args["spp"]?.intValue ?? 16))
        let bounces = max(2, min(10, args["bounces"]?.intValue ?? 6))
        let includeBase64 = args["includeBase64Image"]?.boolValue ?? true

        let start = CFAbsoluteTimeGetCurrent()
        let evaluator = SceneEvaluator()
        let basePkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
        let bounds = basePkt.sceneBounds
        let center = bounds.isValid ? bounds.center : SIMD3<Double>(0, 0.8, 0)
        let diag = bounds.isValid ? max(1.2, simd_length(bounds.extents)) : 4.0
        let dist = diag * 1.45

        let views: [(String, SIMD3<Double>, Int, Int)] = [
            ("Front",        center + SIMD3(0.0,        dist * 0.25, dist),        0,  qH),
            ("ThreeQuarter", center + SIMD3(dist * 0.72, dist * 0.34, dist * 0.72), qW, qH),
            ("Profile",      center + SIMD3(dist,       dist * 0.25, 0.0),         0,  0),
            ("Elevated",     center + SIMD3(-dist * 0.5, dist * 0.95, dist * 0.6), qW, 0)
        ]

        let tracer = try MetalPathTracer()
        let settings = PathTracerSettings(samplesPerPixel: spp, maxBounces: bounces, enableDenoiser: true)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bytesPerRow: outW * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MCPToolError(code: "RENDER_FAILED", message: "Failed to create contact sheet CGContext.", suggestedAction: "Try smaller dimensions.")
        }

        for (_, eye, ox, oy) in views {
            let cam = CameraOverride.lookAt(eye: eye, target: center, aspectRatio: Double(qW) / Double(qH))
            let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .full, cameraOverride: cam, aspectRatio: Double(qW) / Double(qH))
            let out = try tracer.renderFrame(packet: pkt, width: qW, height: qH, settings: settings)
            if let src = CGImageSourceCreateWithData(out.pngData as CFData, nil),
               let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                ctx.draw(cgImg, in: CGRect(x: ox, y: oy, width: qW, height: qH))
            }
        }
        guard let composed = ctx.makeImage() else {
            throw MCPToolError(code: "RENDER_FAILED", message: "Failed to compose contact sheet image.", suggestedAction: "Retry.")
        }
        let pngMutable = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(pngMutable, UTType.png.identifier as CFString, 1, nil) else {
            throw MCPToolError(code: "RENDER_FAILED", message: "Failed to encode contact sheet PNG.", suggestedAction: "Retry.")
        }
        CGImageDestinationAddImage(dest, composed, nil)
        CGImageDestinationFinalize(dest)
        let pngData = pngMutable as Data

        var savedPath: String? = nil
        if let outPath = args["outputPath"]?.stringValue, !outPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let url = resolvePathURL(outPath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try pngData.write(to: url, options: .atomic)
            savedPath = url.path
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        var meta: [String: JSONValue] = [
            "width": .int(Int64(outW)),
            "height": .int(Int64(outH)),
            "quadrantWidth": .int(Int64(qW)),
            "quadrantHeight": .int(Int64(qH)),
            "spp": .int(Int64(spp)),
            "views": .array(views.map { .string($0.0) }),
            "renderTimeMs": .double(elapsedMs),
            "byteCount": .int(Int64(pngData.count))
        ]
        if let savedPath {
            meta["outputPath"] = .string(savedPath)
        }
        var extra: [MCPContent] = []
        if includeBase64 {
            extra.append(.image(base64Data: pngData.base64EncodedString(), mimeType: "image/png"))
        }
        return .json(.object(meta), extraContent: extra)
    }

    private func handleObjectAddGazebo(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try RoyalPavilionGenerators.artNouveauGazebo(
            radius: args["radius"]?.doubleValue ?? 2.6,
            height: args["height"]?.doubleValue ?? 4.8
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ArtNouveauGazebo", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ironSlot: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofSlot: MaterialID? = try args["roofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, ironSlot, roofSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Art-Nouveau Gazebo (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddPagodaBridge(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try RoyalPavilionGenerators.japanesePagodaBridge(
            span: args["span"]?.doubleValue ?? 6.8,
            width: args["width"]?.doubleValue ?? 2.0,
            archHeight: args["archHeight"]?.doubleValue ?? 1.45
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ImperialMoonBridge", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lacquerSlot: MaterialID? = try args["lacquerMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldSlot: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, lacquerSlot, goldSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Imperial Moon Bridge (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneCreateStudioBackdrop(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let evaluator = SceneEvaluator()
        let pkt = evaluator.evaluate(snapshot: snapshot, frame: 0, quality: .viewport)
        let bounds = pkt.sceneBounds
        let diag = bounds.isValid ? max(2.5, simd_length(bounds.extents)) : 4.0
        let cx = bounds.isValid ? bounds.center.x : 0.0
        let cz = bounds.isValid ? bounds.center.z : 0.0

        let w = args["width"]?.doubleValue ?? max(10.0, diag * 3.2)
        let d = args["depth"]?.doubleValue ?? max(10.0, diag * 2.8)
        let h = args["height"]?.doubleValue ?? max(6.0, diag * 2.2)
        let coveR = min(w, min(d, h)) * 0.28

        let mesh = try RoyalPavilionGenerators.studioCycloramaBackdrop(width: w, depth: d, height: h, coveRadius: coveR)
        var color = SIMD3<Double>(0.10, 0.11, 0.13)
        if let arr = args["color"]?.arrayValue, arr.count >= 3,
           let r = arr[0].doubleValue, let g = arr[1].doubleValue, let b = arr[2].doubleValue {
            color = SIMD3<Double>(max(0.0, r), max(0.0, g), max(0.0, b))
        }
        let rough = max(0.05, min(0.98, args["roughness"]?.doubleValue ?? 0.72))

        let matID = MaterialID()
        let mat = MaterialResource(
            id: matID,
            name: "StudioCycloramaMat",
            baseColorFactor: SIMD4<Double>(color.x, color.y, color.z, 1.0),
            metallicFactor: 0.0,
            roughnessFactor: rough
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "StudioCyclorama", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(cx, 0.0, cz)),
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [matID]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .batch(
                commands: [
                    .createMaterial(material: mat),
                    .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh")
                ],
                label: "Create Studio Cyclorama Backdrop"
            ),
            label: "Create Studio Cyclorama Backdrop"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "materialID": .string(matID.uuidString),
            "name": .string(uniqueName),
            "width": .double(w),
            "depth": .double(d),
            "height": .double(h),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneAuditMaterials() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var usedIDs: Set<MaterialID> = []
        for obj in snapshot.objects.values {
            if case .mesh(let md) = obj.kind {
                for slot in md.materialSlots {
                    if let id = slot { usedIDs.insert(id) }
                }
            }
        }
        var unusedNames: [String] = []
        var warnings: [String] = []
        var proceduralCount = 0
        var transmissiveCount = 0
        var sssCount = 0
        var emissiveCount = 0
        var summaries: [JSONValue] = []

        for mat in snapshot.materials.values.sorted(by: { $0.name < $1.name }) {
            let isUsed = usedIDs.contains(mat.id)
            if !isUsed { unusedNames.append(mat.name) }
            if mat.surfacePattern != .none { proceduralCount += 1 }
            if mat.transmissionFactor > 0.05 { transmissiveCount += 1 }
            if mat.subsurfaceFactor > 0.05 { sssCount += 1 }
            let emMax = max(mat.emissiveFactor.x, max(mat.emissiveFactor.y, mat.emissiveFactor.z))
            if emMax > 0.01 { emissiveCount += 1 }
            let albedoMax = max(mat.baseColorFactor.x, max(mat.baseColorFactor.y, mat.baseColorFactor.z))
            if albedoMax < 0.005 && emMax < 0.01 && mat.transmissionFactor < 0.05 {
                warnings.append("Material '\(mat.name)' has near-zero albedo (<0.005) which absorbs all diffuse light.")
            }
            if mat.metallicFactor > 0.8 && mat.roughnessFactor > 0.75 {
                warnings.append("Material '\(mat.name)' is highly metallic (\(mat.metallicFactor)) with high roughness (\(mat.roughnessFactor)); consider lowering roughness for cleaner metallic reflections.")
            }
            summaries.append(.object([
                "name": .string(mat.name),
                "inUse": .bool(isUsed),
                "metallic": .double(mat.metallicFactor),
                "roughness": .double(mat.roughnessFactor),
                "transmission": .double(mat.transmissionFactor),
                "subsurface": .double(mat.subsurfaceFactor),
                "surfacePattern": .string(mat.surfacePattern.rawValue)
            ]))
        }

        return .json(.object([
            "totalMaterials": .int(Int64(snapshot.materials.count)),
            "usedMaterials": .int(Int64(usedIDs.count)),
            "unusedMaterials": .array(unusedNames.map { .string($0) }),
            "proceduralShaderCount": .int(Int64(proceduralCount)),
            "transmissiveCount": .int(Int64(transmissiveCount)),
            "subsurfaceCount": .int(Int64(sssCount)),
            "emissiveCount": .int(Int64(emissiveCount)),
            "warnings": .array(warnings.map { .string($0) }),
            "materials": .array(summaries)
        ]))
    }

    private func handleObjectAddMayanPyramid(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AncientCivilizationsGenerators.mayanTemplePyramid(
            baseWidth: args["baseWidth"]?.doubleValue ?? 11.0,
            height: args["height"]?.doubleValue ?? 7.4,
            tiers: args["tiers"]?.intValue ?? 7
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "MayanTemplePyramid", in: snapshot)
        let stoneSlot: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let carvingSlot: MaterialID? = try args["carvingMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let fireSlot: MaterialID? = try args["fireMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneSlot, carvingSlot, fireSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Mayan Temple Pyramid (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddGramophone(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try AncientCivilizationsGenerators.vintageGramophone(
            scale: args["scale"]?.doubleValue ?? 1.0
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VintageGramophone", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let vinylSlot: MaterialID? = try args["vinylMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, brassSlot, vinylSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Vintage Gramophone (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddJukebox(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try JazzAgeAtelierGenerators.vintageJukebox(
            height: args["height"]?.doubleValue ?? 1.56,
            width: args["width"]?.doubleValue ?? 0.84
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "WurlitzerJukebox", in: snapshot)
        let woodSlot: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let chromeSlot: MaterialID? = try args["chromeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let neonSlot: MaterialID? = try args["neonMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodSlot, chromeSlot, neonSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Vintage Jukebox (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddEspressoMachine(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try JazzAgeAtelierGenerators.classicEspressoMachine(
            width: args["width"]?.doubleValue ?? 0.64,
            height: args["height"]?.doubleValue ?? 0.56
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ItalianEspressoMachine", in: snapshot)
        let chromeSlot: MaterialID? = try args["chromeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassSlot: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accentSlot: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [chromeSlot, brassSlot, accentSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Classic Espresso Machine (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddHoverBike(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CyberpunkMetropolisGenerators.hoverBike(
            length: args["length"]?.doubleValue ?? 2.65,
            width: args["width"]?.doubleValue ?? 0.86
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CyberHoverBike", in: snapshot)
        let bodySlot: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let frameSlot: MaterialID? = try args["frameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowSlot: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodySlot, frameSlot, glowSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Cyber Hover-Bike (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleObjectAddCyberKiosk(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let mesh = try CyberpunkMetropolisGenerators.cyberKiosk(
            width: args["width"]?.doubleValue ?? 3.8,
            height: args["height"]?.doubleValue ?? 3.2,
            depth: args["depth"]?.doubleValue ?? 2.0
        )
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "NeoTokyoKiosk", in: snapshot)
        let structSlot: MaterialID? = try args["structureMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let metalSlot: MaterialID? = try args["metalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let neonSlot: MaterialID? = try args["neonMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let transform = try parseTransform(from: args)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [structSlot, metalSlot, neonSlot]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Cyber Kiosk (\(uniqueName))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneDuplicateRadial(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let srcRef = try requireString("object", in: args)
        let srcObj = try resolveObject(srcRef, in: snapshot)
        let count = max(2, min(64, args["count"]?.intValue ?? 8))
        let radius = max(0.1, min(100.0, args["radius"]?.doubleValue ?? 4.0))
        var center = SIMD3<Double>(0, srcObj.transform.translation.y, 0)
        if let arr = args["center"]?.arrayValue, arr.count >= 3,
           let cx = arr[0].doubleValue, let cy = arr[1].doubleValue, let cz = arr[2].doubleValue {
            center = SIMD3<Double>(cx, cy, cz)
        }
        let faceCenter = args["faceCenter"]?.boolValue ?? true
        let prefix = args["namePrefix"]?.stringValue ?? "\(srcObj.name)_Radial"

        var cmds: [DocumentCommand] = []
        var createdNames: [String] = []
        for i in 0..<count {
            let angle = (Double(i) / Double(count)) * 2.0 * .pi
            let pos = center + SIMD3<Double>(sin(angle) * radius, 0.0, cos(angle) * radius)
            let yaw = faceCenter ? (angle + .pi) : angle
            let rotQ = Quatd(xyzw: SIMD4<Double>(0.0, sin(yaw * 0.5), 0.0, cos(yaw * 0.5))) * srcObj.transform.rotation
            let copyName = makeUniqueName(base: "\(prefix)_\(i + 1)", in: snapshot)
            let copyObj = SceneObject(
                id: ObjectID(),
                name: copyName,
                collectionID: srcObj.collectionID,
                parentID: srcObj.parentID,
                transform: Transform(translation: pos, rotation: rotQ, scale: srcObj.transform.scale),
                kind: srcObj.kind
            )
            cmds.append(.addObject(object: copyObj, mesh: nil, meshName: nil))
            createdNames.append(copyName)
        }
        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: cmds, label: "Radial Duplicate (\(srcObj.name) ×\(count))"),
            label: "Radial Duplicate"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "sourceObject": .string(srcObj.name),
            "count": .int(Int64(createdNames.count)),
            "createdObjects": .array(createdNames.map { .string($0) }),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    private func handleSceneMirrorObject(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let srcRef = try requireString("object", in: args)
        let srcObj = try resolveObject(srcRef, in: snapshot)
        let axis = (args["axis"]?.stringValue ?? "x").lowercased()
        guard axis == "x" || axis == "y" || axis == "z" else {
            throw MCPToolError(code: "INVALID_ARGUMENT", message: "Unsupported mirror axis '\(axis)'.", suggestedAction: "Use 'x', 'y', or 'z'.")
        }
        let pivot = args["pivot"]?.doubleValue ?? 0.0
        var t = srcObj.transform
        switch axis {
        case "x":
            t.translation.x = 2.0 * pivot - t.translation.x
            t.scale.x = -t.scale.x
        case "y":
            t.translation.y = 2.0 * pivot - t.translation.y
            t.scale.y = -t.scale.y
        default:
            t.translation.z = 2.0 * pivot - t.translation.z
            t.scale.z = -t.scale.z
        }
        let copyName = makeUniqueName(base: args["name"]?.stringValue ?? "\(srcObj.name)_Mirror\(axis.uppercased())", in: snapshot)
        let copyID = ObjectID()
        let copyObj = SceneObject(
            id: copyID,
            name: copyName,
            collectionID: srcObj.collectionID,
            parentID: srcObj.parentID,
            transform: t,
            kind: srcObj.kind
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: copyObj, mesh: nil, meshName: nil),
            label: "Mirror Object (\(srcObj.name) across \(axis.uppercased()))"
        )
        let hist = await host.readHistorySummary()
        return .json(.object([
            "objectID": .string(copyID.uuidString),
            "name": .string(copyName),
            "axis": .string(axis),
            "pivot": .double(pivot),
            "revision": .int(Int64(updated.revision)),
            "history": historySummaryJSON(hist)
        ]))
    }

    // MARK: - V6.4 Planetary Frontier Generators, Grid Snap & Hero 3-Point Rig (172 Native MCP Tools!)

    private func handleObjectAddMarsHabitat(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 3.2
        let height = args["height"]?.doubleValue ?? 3.6
        let hullMat: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let frameMat: MaterialID? = try args["frameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassMat: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MarsFrontierGenerators.marsHabitatDome(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "MarsHabitatDome", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullMat, frameMat, glassMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Mars Habitat Dome"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddMechWalker(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 3.8
        let width = args["width"]?.doubleValue ?? 2.4
        let armorMat: MaterialID? = try args["armorMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let frameMat: MaterialID? = try args["frameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let visorMat: MaterialID? = try args["visorMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MarsFrontierGenerators.mechWalker(height: height, width: width)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ExoMechWalker", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [armorMat, frameMat, visorMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Exo-Mech Walker"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneAlignToGrid(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let gridSize = max(0.05, min(50.0, args["gridSize"]?.doubleValue ?? 1.0))
        let snapY = args["snapY"]?.boolValue ?? false
        let targetIDs: [ObjectID]
        if let raw = args["objects"]?.arrayValue, !raw.isEmpty {
            targetIDs = try raw.compactMap { v in
                guard let s = v.stringValue else { return nil }
                return try resolveObject(s, in: snapshot).id
            }
        } else {
            targetIDs = snapshot.objectOrder.filter { oid in
                guard let o = snapshot.objects[oid], o.viewportVisible else { return false }
                return o.kind.meshData != nil
            }
        }
        var updatedTransforms: [ObjectID: Transform] = [:]
        for oid in targetIDs {
            guard let obj = snapshot.objects[oid] else { continue }
            var xf = obj.transform
            xf.translation.x = (xf.translation.x / gridSize).rounded() * gridSize
            xf.translation.z = (xf.translation.z / gridSize).rounded() * gridSize
            if snapY {
                xf.translation.y = (xf.translation.y / gridSize).rounded() * gridSize
            }
            updatedTransforms[oid] = xf
        }
        let (updated, _, _) = try await host.applyCommand(
            .transformObjects(transforms: updatedTransforms, label: "Snap to \(gridSize)m Grid"),
            label: "Snap to Grid"
        )
        return .json(.object([
            "gridSize": .double(gridSize),
            "snapY": .bool(snapY),
            "snappedCount": .int(Int64(updatedTransforms.count)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateRimBackdropLights(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let style = (args["style"]?.stringValue ?? "warmHero")
        let scale = max(0.1, min(10.0, args["intensityScale"]?.doubleValue ?? 1.0))
        var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var found = false
        if let targetRef = args["targetObject"]?.stringValue {
            let obj = try resolveObject(targetRef, in: snapshot)
            let b = computeWorldBounds(of: obj.id, in: snapshot)
            if b.isValid { bMin = b.min; bMax = b.max; found = true }
        } else {
            for oid in snapshot.objectOrder {
                guard let o = snapshot.objects[oid], o.viewportVisible, o.kind.meshData != nil else { continue }
                let b = computeWorldBounds(of: oid, in: snapshot)
                if b.isValid { bMin = simd_min(bMin, b.min); bMax = simd_max(bMax, b.max); found = true }
            }
        }
        if !found { bMin = SIMD3(-1, 0, -1); bMax = SIMD3(1, 2, 1) }
        let center = (bMin + bMax) * 0.5
        let radius = max(1.0, simd_length(bMax - bMin) * 0.5)
        let palette: (key: SIMD3<Double>, rim: SIMD3<Double>, fill: SIMD3<Double>) = {
            switch style {
            case "sciFi":    return (SIMD3(0.75, 0.92, 1.0), SIMD3(1.0, 0.25, 0.68), SIMD3(0.20, 0.72, 1.0))
            case "noir":     return (SIMD3(1.0, 0.92, 0.78), SIMD3(0.32, 0.54, 0.96), SIMD3(0.45, 0.48, 0.58))
            case "martian":  return (SIMD3(1.0, 0.76, 0.54), SIMD3(0.55, 0.78, 1.0), SIMD3(0.95, 0.44, 0.22))
            default:         return (SIMD3(1.0, 0.90, 0.76), SIMD3(0.52, 0.76, 1.0), SIMD3(0.95, 0.78, 0.56))
            }
        }()
        let specs: [(String, SIMD3<Double>, SIMD3<Double>, Double, Bool)] = [
            ("HeroRig_Key",  center + SIMD3( radius * 2.2, radius * 2.0,  radius * 2.0), palette.key,  26.0 * scale * (radius * 0.45), true),
            ("HeroRig_Rim",  center + SIMD3(-radius * 1.9, radius * 1.7, -radius * 2.1), palette.rim,  32.0 * scale * (radius * 0.45), false),
            ("HeroRig_Fill", center + SIMD3(-radius * 2.4, radius * 1.1,  radius * 1.6), palette.fill, 12.0 * scale * (radius * 0.45), false)
        ]
        var cmds: [DocumentCommand] = []
        var names: [String] = []
        for (base, pos, color, intensity, shadows) in specs {
            let lName = makeUniqueName(base: base, in: snapshot)
            let xf = CameraMath.cameraWorldTransform(eye: pos, target: center)
            let light = LightData(kind: .area(width: radius * 1.2, height: radius * 0.9), color: color, intensity: intensity, range: nil, castsShadows: shadows)
            let obj = SceneObject(id: ObjectID(), name: lName, collectionID: snapshot.rootCollectionID, transform: xf, kind: .light(light))
            cmds.append(.addObject(object: obj, mesh: nil, meshName: nil))
            names.append(lName)
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Hero 3-Point Rig (\(style))"), label: "Create Hero 3-Point Rig")
        return .json(.object([
            "style": .string(style),
            "targetCenter": .from(center),
            "targetRadius": .double(radius),
            "createdLights": .array(names.map { .string($0) }),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V6.5 Nordic Maritime, Forest Fantasy & 30-Shader Milestone (176 Native MCP Tools!)

    private func handleObjectAddVikingLongship(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 7.8
        let beam = args["beam"]?.doubleValue ?? 1.85
        let timberMat: MaterialID? = try args["timberMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bronzeMat: MaterialID? = try args["bronzeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let sailMat: MaterialID? = try args["sailMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try NordicFantasyGenerators.vikingLongship(length: length, beam: beam)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VikingLongship", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [timberMat, bronzeMat, sailMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Viking Longship"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddNordicHall(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 6.2
        let depth = args["depth"]?.doubleValue ?? 9.2
        let height = args["height"]?.doubleValue ?? 7.4
        let woodMat: MaterialID? = try args["woodMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofMat: MaterialID? = try args["roofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try NordicFantasyGenerators.nordicMeadHall(width: width, depth: depth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "NordicMeadHall", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [woodMat, roofMat, winMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Nordic Mead Hall"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneScatterCircle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let srcRef = try requireString("object", in: args)
        let srcObj = try resolveObject(srcRef, in: snapshot)
        let count = max(1, min(128, args["count"]?.intValue ?? 12))
        let center = args["center"]?.vec3Value ?? .zero
        let rIn = max(0.0, args["innerRadius"]?.doubleValue ?? 3.0)
        let rOut = max(rIn + 0.1, args["outerRadius"]?.doubleValue ?? 10.0)
        let minS = max(0.1, args["minScale"]?.doubleValue ?? 0.75)
        let maxS = max(minS, args["maxScale"]?.doubleValue ?? 1.35)
        var state: UInt64 = UInt64(max(1, args["seed"]?.intValue ?? 650)) &* 6364136223846793005 &+ 1442695040888963407
        func nextRand() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0x7FFF_FFFF) / Double(0x7FFF_FFFF)
        }
        var cmds: [DocumentCommand] = []
        var names: [String] = []
        for i in 0..<count {
            let ang = nextRand() * 2.0 * .pi
            let rr = sqrt(rIn * rIn + nextRand() * (rOut * rOut - rIn * rIn))
            let pos = center + SIMD3(cos(ang) * rr, 0.0, sin(ang) * rr)
            let yaw = nextRand() * 2.0 * .pi
            let s = minS + nextRand() * (maxS - minS)
            let rotQ = Quatd(xyzw: SIMD4<Double>(0.0, sin(yaw * 0.5), 0.0, cos(yaw * 0.5))) * srcObj.transform.rotation
            let cname = makeUniqueName(base: "\(srcObj.name)_Grove_\(i + 1)", in: snapshot)
            let copy = SceneObject(
                id: ObjectID(),
                name: cname,
                collectionID: srcObj.collectionID,
                parentID: srcObj.parentID,
                transform: Transform(translation: pos, rotation: rotQ, scale: srcObj.transform.scale * s),
                kind: srcObj.kind
            )
            cmds.append(.addObject(object: copy, mesh: nil, meshName: nil))
            names.append(cname)
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Scatter Circle (\(count)× \(srcObj.name))"), label: "Scatter Circle")
        return .json(.object([
            "sourceObject": .string(srcObj.name),
            "count": .int(Int64(names.count)),
            "createdObjects": .array(names.map { .string($0) }),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleCameraCreateDollyZoomClip(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let clipName = args["clipName"]?.stringValue ?? "CinemaPushIn"
        let frameCount = max(12, min(480, args["frameCount"]?.intValue ?? 72))
        let fps = max(12, min(60, args["fps"]?.intValue ?? 24))
        let startScale = max(1.2, min(12.0, args["startDistanceScale"]?.doubleValue ?? 3.6))
        let endScale = max(0.8, min(10.0, args["endDistanceScale"]?.doubleValue ?? 1.9))

        var bMin = SIMD3<Double>(repeating: Double.greatestFiniteMagnitude)
        var bMax = SIMD3<Double>(repeating: -Double.greatestFiniteMagnitude)
        var found = false
        if let targetRef = args["targetObject"]?.stringValue {
            let obj = try resolveObject(targetRef, in: snapshot)
            let b = computeWorldBounds(of: obj.id, in: snapshot)
            if b.isValid { bMin = b.min; bMax = b.max; found = true }
        } else {
            for oid in snapshot.objectOrder {
                guard let o = snapshot.objects[oid], o.viewportVisible, o.kind.meshData != nil else { continue }
                let b = computeWorldBounds(of: oid, in: snapshot)
                if b.isValid { bMin = simd_min(bMin, b.min); bMax = simd_max(bMax, b.max); found = true }
            }
        }
        if !found { bMin = SIMD3(-1, 0, -1); bMax = SIMD3(1, 2, 1) }
        let center = (bMin + bMax) * 0.5
        let radius = max(0.8, simd_length(bMax - bMin) * 0.5)
        let startEye = center + SIMD3(radius * startScale * 0.35, radius * startScale * 0.42, radius * startScale)
        let endEye   = center + SIMD3(radius * endScale * 0.25, radius * endScale * 0.28, radius * endScale)
        let startXf = CameraMath.cameraWorldTransform(eye: startEye, target: center)
        let endXf   = CameraMath.cameraWorldTransform(eye: endEye, target: center)
        let camID = ObjectID()
        let camName = makeUniqueName(base: "\(clipName)Camera", in: snapshot)
        let camObj = SceneObject(
            id: camID,
            name: camName,
            collectionID: snapshot.rootCollectionID,
            transform: startXf,
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 35.0), nearClip: 0.05, farClip: max(300.0, radius * 60.0)))
        )
        let clipID = ClipID()
        let endTicks = TimeClock.frameToTicks(frame: frameCount, fps: fps)
        let tracks: [AnimationTrack] = [
            AnimationTrack(target: .objectTranslation(camID), keyframes: [
                Keyframe(tick: 0, value: .vec3(startXf.translation), interpolation: .cubicHermite),
                Keyframe(tick: endTicks, value: .vec3(endXf.translation), interpolation: .cubicHermite)
            ]),
            AnimationTrack(target: .objectRotation(camID), keyframes: [
                Keyframe(tick: 0, value: .quat(startXf.rotation), interpolation: .linear),
                Keyframe(tick: endTicks, value: .quat(endXf.rotation), interpolation: .linear)
            ])
        ]
        let clip = AnimationClip(id: clipID, name: clipName, fps: fps, startFrame: 0, endFrame: frameCount - 1, terminalKeyFrame: frameCount, tracks: tracks)
        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: [.addObject(object: camObj, mesh: nil, meshName: nil), .createClip(clip: clip), .setActiveCamera(camID)], label: "Create Cinema Push-In Clip"),
            label: "Create Cinema Push-In Clip"
        )
        return .json(.object([
            "cameraID": .string(camID.uuidString),
            "cameraName": .string(camName),
            "clipID": .string(clipID.uuidString),
            "clipName": .string(clipName),
            "frameCount": .int(Int64(frameCount)),
            "fps": .int(Int64(fps)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V6.6 180 Native MCP Tools Milestone: Mythic Relics, Carousel & Showcase Pedestal

    private func handleObjectAddCelestialAstrolabe(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 1.35
        let height = args["height"]?.doubleValue ?? 3.4
        let pedMat: MaterialID? = try args["pedestalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassMat: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let coreMat: MaterialID? = try args["coreMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MythicRelicGenerators.celestialAstrolabe(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CelestialAstrolabe", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [pedMat, brassMat, coreMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Celestial Astrolabe"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddVictorianCarousel(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 3.2
        let height = args["height"]?.doubleValue ?? 4.8
        let canopyMat: MaterialID? = try args["canopyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MythicRelicGenerators.victorianCarousel(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VictorianCarousel", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [canopyMat, goldMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Victorian Carousel"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneReplaceObjectMaterials(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let objRef = try requireString("object", in: args)
        let obj = try resolveObject(objRef, in: snapshot)
        guard case .mesh = obj.kind else {
            throw MCPToolError(code: "NOT_A_MESH", message: "Object '\(obj.name)' is not a mesh object.")
        }
        guard let rawSlots = args["slots"]?.arrayValue, !rawSlots.isEmpty else {
            throw MCPToolError(code: "MISSING_SLOTS", message: "'slots' must be a non-empty array of material names or UUIDs.")
        }
        var cmds: [DocumentCommand] = []
        for (idx, item) in rawSlots.enumerated() {
            guard let matRef = item.stringValue else { continue }
            let mat = try resolveMaterial(matRef, in: snapshot)
            cmds.append(.assignMaterial(objectID: obj.id, slotIndex: idx, materialID: mat.id))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Replace Materials (\(obj.name))"), label: "Replace Materials")
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "updatedSlotCount": .int(Int64(cmds.count)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateShowcasePedestal(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let targetRef = try requireString("targetObject", in: args)
        let hero = try resolveObject(targetRef, in: snapshot)
        let bounds = computeWorldBounds(of: hero.id, in: snapshot)
        let h = max(0.2, min(3.0, args["height"]?.doubleValue ?? 0.72))
        let margin = max(1.1, min(3.0, args["marginScale"]?.doubleValue ?? 1.35))
        let matID: MaterialID? = try args["material"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }

        let center = bounds.isValid ? bounds.center : hero.transform.translation
        let footR = bounds.isValid ? max(0.45, max(bounds.extents.x, bounds.extents.z) * 0.5 * margin) : 1.0
        let pedMesh = MeshHandle.cylinder(radius: footR, height: h, segments: 24)
        let pedID = ObjectID()
        let pedName = makeUniqueName(base: args["name"]?.stringValue ?? "\(hero.name)_Pedestal", in: snapshot)
        let pedObj = SceneObject(
            id: pedID,
            name: pedName,
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3(center.x, h * 0.5, center.z)),
            kind: .mesh(MeshObjectData(meshID: pedMesh.meshID, materialSlots: [matID]))
        )
        var liftedHero = hero.transform
        let currentMinY = bounds.isValid ? bounds.min.y : hero.transform.translation.y
        liftedHero.translation.y += (h - currentMinY)
        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: [
                .addObject(object: pedObj, mesh: pedMesh, meshName: "\(pedName)Mesh"),
                .setTransform(objectID: hero.id, transform: liftedHero)
            ], label: "Create Showcase Pedestal"),
            label: "Create Showcase Pedestal"
        )
        return .json(.object([
            "pedestalID": .string(pedID.uuidString),
            "pedestalName": .string(pedName),
            "pedestalRadius": .double(footR),
            "pedestalHeight": .double(h),
            "heroObject": .string(hero.name),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V6.7 Mediterranean Heritage, Baroque Coachwork & 1-Click Studio Look Director (184 Native MCP Tools!)

    private func handleObjectAddMediterraneanVilla(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 8.4
        let depth = args["depth"]?.doubleValue ?? 6.2
        let height = args["height"]?.doubleValue ?? 6.8
        let stuccoMat: MaterialID? = try args["stuccoMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let domeMat: MaterialID? = try args["domeRoofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MediterraneanHeritageGenerators.mediterraneanVilla(width: width, depth: depth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "MediterraneanVilla", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stuccoMat, domeMat, winMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Mediterranean Villa"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddBaroqueCarriage(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 4.4
        let height = args["height"]?.doubleValue ?? 2.65
        let cabMat: MaterialID? = try args["cabinMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lanMat: MaterialID? = try args["lanternMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MediterraneanHeritageGenerators.baroqueCarriage(length: length, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "BaroqueCarriage", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [cabMat, goldMat, lanMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Baroque State Carriage"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCloneObjectGrid(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let srcRef = try requireString("object", in: args)
        let srcObj = try resolveObject(srcRef, in: snapshot)
        let rows = max(1, min(16, args["rows"]?.intValue ?? 3))
        let cols = max(1, min(16, args["columns"]?.intValue ?? 3))
        let dx = args["spacingX"]?.doubleValue ?? 3.0
        let dz = args["spacingZ"]?.doubleValue ?? 3.0
        let centered = args["centered"]?.boolValue ?? true
        let offX = centered ? (Double(cols - 1) * dx * 0.5) : 0.0
        let offZ = centered ? (Double(rows - 1) * dz * 0.5) : 0.0

        var cmds: [DocumentCommand] = []
        var names: [String] = []
        for r in 0..<rows {
            for c in 0..<cols {
                if !centered && r == 0 && c == 0 { continue }
                let offset = SIMD3<Double>(Double(c) * dx - offX, 0.0, Double(r) * dz - offZ)
                if centered && simd_length(offset) < 1e-6 { continue }
                var t = srcObj.transform
                t.translation += offset
                let cname = makeUniqueName(base: "\(srcObj.name)_R\(r + 1)C\(c + 1)", in: snapshot)
                let copy = SceneObject(
                    id: ObjectID(),
                    name: cname,
                    collectionID: srcObj.collectionID,
                    parentID: srcObj.parentID,
                    transform: t,
                    kind: srcObj.kind
                )
                cmds.append(.addObject(object: copy, mesh: nil, meshName: nil))
                names.append(cname)
            }
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Clone Grid (\(rows)×\(cols) \(srcObj.name))"), label: "Clone Grid")
        return .json(.object([
            "sourceObject": .string(srcObj.name),
            "rows": .int(Int64(rows)),
            "columns": .int(Int64(cols)),
            "createdCount": .int(Int64(names.count)),
            "createdObjects": .array(names.map { .string($0) }),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneApplyStudioLook(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let look = try requireString("look", in: args)
        var env = snapshot.environment
        var pp = env.postProcess
        var atm = env.atmosphere
        pp.toneMapper = .agx
        pp.ssaoEnabled = true
        pp.bloomEnabled = true
        pp.fxaaEnabled = true

        switch look {
        case "mediterraneanSunset":
            env.preset = .sunset; env.exposureStops = -0.25; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .goldenHour; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.44; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.008, fogColor: SIMD3(0.86, 0.56, 0.34), fogHeightFalloff: 0.09, fogBaseHeight: 2.0, fogStartDistance: 12.0, fogMaxOpacity: 0.46)
        case "cyberNoir":
            env.preset = .cosmicNebula; env.exposureStops = -0.50; env.ambientIntensity = 0.08; env.hdriVisibleInBackground = true
            pp.colorLook = .cyberNoir; pp.filmGrain = 0.14; pp.anamorphicGlare = 0.52; pp.chromaticAberration = 0.14; pp.vignetteIntensity = 0.30
            atm = AtmosphereSettings(fogDensity: 0.014, fogColor: SIMD3(0.05, 0.09, 0.18), fogHeightFalloff: 0.10, fogBaseHeight: 1.8, fogStartDistance: 8.0, fogMaxOpacity: 0.58)
        case "nordicForest":
            env.preset = .emeraldForest; env.exposureStops = -0.28; env.ambientIntensity = 0.36; env.hdriVisibleInBackground = true
            pp.colorLook = .fujiVelvia; pp.filmGrain = 0.10; pp.anamorphicGlare = 0.34; pp.chromaticAberration = 0.08; pp.vignetteIntensity = 0.22
            atm = AtmosphereSettings(fogDensity: 0.010, fogColor: SIMD3(0.30, 0.42, 0.38), fogHeightFalloff: 0.09, fogBaseHeight: 2.2, fogStartDistance: 12.0, fogMaxOpacity: 0.48)
        case "marsFrontier":
            env.preset = .marsDustSky; env.exposureStops = -0.45; env.ambientIntensity = 0.30; env.hdriVisibleInBackground = true
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.38; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.26
            atm = AtmosphereSettings(fogDensity: 0.011, fogColor: SIMD3(0.58, 0.24, 0.11), fogHeightFalloff: 0.08, fogBaseHeight: 2.4, fogStartDistance: 9.5, fogMaxOpacity: 0.54)
        case "palaceCandlelight":
            env.preset = .studio; env.exposureStops = -0.22; env.ambientIntensity = 0.10; env.hdriVisibleInBackground = false
            pp.colorLook = .kodak2383; pp.filmGrain = 0.12; pp.anamorphicGlare = 0.48; pp.chromaticAberration = 0.10; pp.vignetteIntensity = 0.28
            atm = AtmosphereSettings()
        case "studioClean":
            env.preset = .studio; env.exposureStops = 0.0; env.ambientIntensity = 0.45; env.hdriVisibleInBackground = false
            pp.toneMapper = .neutral; pp.colorLook = .neutral; pp.filmGrain = 0.0; pp.anamorphicGlare = 0.0; pp.chromaticAberration = 0.0; pp.vignetteIntensity = 0.12
            atm = AtmosphereSettings()
        default:
            throw MCPToolError(code: "INVALID_STUDIO_LOOK", message: "Unknown studio look '\(look)'.", suggestedAction: "Use mediterraneanSunset, cyberNoir, nordicForest, marsFrontier, palaceCandlelight, or studioClean.")
        }
        env.postProcess = pp
        env.atmosphere = atm
        let (updated, _, _) = try await host.applyCommand(.updateEnvironment(env), label: "Apply Studio Look (\(look))")
        return .json(.object([
            "look": .string(look),
            "preset": .string(env.preset.rawValue),
            "toneMapper": .string(pp.toneMapper.rawValue),
            "colorLook": .string(pp.colorLook.rawValue),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V6.8 Mythic Atlantis, Guardian Dragon, Shader Catalog & Dual GLB+USDZ Export (188 Native MCP Tools!)

    private func handleObjectAddAtlantisTemple(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 4.2
        let height = args["height"]?.doubleValue ?? 7.2
        let marMat: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let crysMat: MaterialID? = try args["crystalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AtlantisSanctuaryGenerators.atlantisTridentTemple(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AtlantisTemple", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [marMat, goldMat, crysMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Atlantis Temple"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddGuardianDragon(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 3.8
        let wingspan = args["wingspan"]?.doubleValue ?? 4.6
        let bodyMat: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accMat: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let eyeMat: MaterialID? = try args["eyeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AtlantisSanctuaryGenerators.guardianDragonStatue(height: height, wingspan: wingspan)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "GuardianDragon", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodyMat, accMat, eyeMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Guardian Dragon Statue"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleMaterialListPatterns() -> MCPToolCallResult {
        let emissiveSet: Set<ProceduralSurfacePattern> = [.obsidianLava, .bioluminescentCircuit, .bioluminescentRunes, .bioluminescentCoral]
        let items: [JSONValue] = ProceduralSurfacePattern.allCases.filter { $0 != .none }.map { pat in
            .object([
                "code": .int(Int64(pat.shaderCode)),
                "name": .string(pat.rawValue),
                "displayName": .string(pat.displayName),
                "selfIlluminated": .bool(emissiveSet.contains(pat))
            ])
        }
        return .json(.object([
            "count": .int(Int64(items.count)),
            "patterns": .array(items)
        ]))
    }

    private func handleSceneExportGLBAndUSDZ(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let dirPath = try requireString("outputDirectory", in: args)
        let dirURL = resolvePathURL(dirPath)
        try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        let stem = args["baseName"]?.stringValue ?? (snapshot.name.isEmpty ? "Scene" : snapshot.name)
        let allLosses = Set(ExchangeLossCode.allCases)
        let glbURL = dirURL.appendingPathComponent("\(stem).glb")
        _ = try GLBExporter.exportGLB(
            snapshot: snapshot,
            to: glbURL,
            options: GLBExportOptions(approvedLosses: allLosses, evaluator: renderEngine.evaluator)
        )
        let (usdzData, _) = try USDExporter.exportUSDZ(
            snapshot: snapshot,
            options: USDExportOptions(includeAnimation: true, approvedLosses: allLosses, evaluator: renderEngine.evaluator)
        )
        let usdzURL = dirURL.appendingPathComponent("\(stem).usdz")
        try usdzData.write(to: usdzURL, options: .atomic)
        let glbData = try Data(contentsOf: glbURL)
        func hexDigest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }
        return .json(.object([
            "glbPath": .string(glbURL.path),
            "glbBytes": .int(Int64(glbData.count)),
            "glbSHA256": .string(hexDigest(glbData)),
            "usdzPath": .string(usdzURL.path),
            "usdzBytes": .int(Int64(usdzData.count)),
            "usdzSHA256": .string(hexDigest(usdzData))
        ]))
    }

    // MARK: - V6.9 Golden Age Transport, Swiss Alpine Chalet & Precision Layout Utilities (192 Native MCP Tools!)

    private func handleObjectAddVintageMotorcycle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 2.25
        let height = args["height"]?.doubleValue ?? 1.15
        let bodyMat: MaterialID? = try args["bodyMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let chromeMat: MaterialID? = try args["chromeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lampMat: MaterialID? = try args["lampMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GoldenAgeTransportGenerators.vintageMotorcycle(length: length, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VintageMotorcycle", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bodyMat, chromeMat, lampMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Vintage Motorcycle"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddSwissChalet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 8.4
        let depth = args["depth"]?.doubleValue ?? 7.4
        let height = args["height"]?.doubleValue ?? 6.8
        let timberMat: MaterialID? = try args["timberMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofMat: MaterialID? = try args["roofStoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GoldenAgeTransportGenerators.swissChalet(width: width, depth: depth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SwissChalet", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [timberMat, roofMat, winMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Swiss Alpine Chalet"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneNormalizeScale(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let ref = try requireString("object", in: args)
        let obj = try resolveObject(ref, in: snapshot)
        let targetH = max(0.01, min(500.0, args["targetHeightMeters"]?.doubleValue ?? 2.0))
        let keepGrounded = args["keepGrounded"]?.boolValue ?? true
        let bounds = computeWorldBounds(of: obj.id, in: snapshot)
        let curH = bounds.isValid ? max(1e-4, bounds.extents.y) : 1.0
        let factor = targetH / curH
        var xf = obj.transform
        xf.scale *= factor
        if keepGrounded && bounds.isValid {
            let newMinY = xf.translation.y + (bounds.min.y - obj.transform.translation.y) * factor
            xf.translation.y += (bounds.min.y - newMinY)
        }
        let (updated, _, _) = try await host.applyCommand(.setTransform(objectID: obj.id, transform: xf), label: "Normalize Scale (\(obj.name))")
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "scaleFactorApplied": .double(factor),
            "targetHeightMeters": .double(targetH),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneRenameObjectsBatch(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let list = args["renames"]?.arrayValue, !list.isEmpty else {
            throw MCPToolError(code: "MISSING_RENAMES", message: "'renames' must be a non-empty array of {object, newName}.")
        }
        var cmds: [DocumentCommand] = []
        for entry in list {
            guard let dict = entry.objectValue,
                  let ref = dict["object"]?.stringValue,
                  let newName = dict["newName"]?.stringValue, !newName.isEmpty else { continue }
            let obj = try resolveObject(ref, in: snapshot)
            cmds.append(.renameObject(objectID: obj.id, newName: newName))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Batch Rename Objects"), label: "Batch Rename Objects")
        return .json(.object([
            "renamedCount": .int(Int64(cmds.count)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.0 GRAND MILESTONE: 200 Native MCP Tools, 40 3D Shaders, 12 HDRI Domes & Grand Wonders!

    private func handleObjectAddTajMahal(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 14.0
        let height = args["height"]?.doubleValue ?? 11.5
        let marMat: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandWondersGenerators.tajMahalPavilion(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TajMahalPavilion", in: snapshot)
        let obj = SceneObject(id: objID, name: uniqueName, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [marMat, goldMat, winMat])))
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Taj Mahal Pavilion")
        return .json(.object([
            "objectID": .string(objID.uuidString), "meshID": .string(mesh.meshID.uuidString), "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)), "faceCount": .int(Int64(mesh.faceCount)), "bounds": .from(mesh.bounds), "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddSuspensionBridge(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let span = args["span"]?.doubleValue ?? 24.0
        let towerHeight = args["towerHeight"]?.doubleValue ?? 9.5
        let steelMat: MaterialID? = try args["steelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let deckMat: MaterialID? = try args["deckMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lampMat: MaterialID? = try args["lampMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandWondersGenerators.suspensionBridge(span: span, towerHeight: towerHeight)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SuspensionBridge", in: snapshot)
        let obj = SceneObject(id: objID, name: uniqueName, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [steelMat, deckMat, lampMat])))
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Suspension Bridge")
        return .json(.object([
            "objectID": .string(objID.uuidString), "meshID": .string(mesh.meshID.uuidString), "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)), "faceCount": .int(Int64(mesh.faceCount)), "bounds": .from(mesh.bounds), "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddImperialGate(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 7.4
        let height = args["height"]?.doubleValue ?? 5.6
        let pilMat: MaterialID? = try args["pillarMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofMat: MaterialID? = try args["roofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lanMat: MaterialID? = try args["lanternMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandWondersGenerators.imperialLanternGate(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ImperialLanternGate", in: snapshot)
        let obj = SceneObject(id: objID, name: uniqueName, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [pilMat, roofMat, lanMat])))
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Imperial Gate")
        return .json(.object([
            "objectID": .string(objID.uuidString), "meshID": .string(mesh.meshID.uuidString), "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)), "faceCount": .int(Int64(mesh.faceCount)), "bounds": .from(mesh.bounds), "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddRoyalCrown(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 0.55
        let height = args["height"]?.doubleValue ?? 0.78
        let velMat: MaterialID? = try args["velvetMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let jewMat: MaterialID? = try args["jewelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandWondersGenerators.royalCrownJewel(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "RoyalCrownJewel", in: snapshot)
        let obj = SceneObject(id: objID, name: uniqueName, collectionID: snapshot.rootCollectionID, transform: transform, kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [velMat, goldMat, jewMat])))
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Royal Crown")
        return .json(.object([
            "objectID": .string(objID.uuidString), "meshID": .string(mesh.meshID.uuidString), "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)), "faceCount": .int(Int64(mesh.faceCount)), "bounds": .from(mesh.bounds), "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneSummaryStats() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var totalVerts = 0, totalFaces = 0, meshObjs = 0, lights = 0, cameras = 0
        var patternsUsed: Set<String> = []
        for obj in snapshot.objects.values {
            switch obj.kind {
            case .mesh(let m):
                meshObjs += 1
                if let mh = snapshot.meshes[m.meshID] {
                    totalVerts += mh.vertexCount
                    totalFaces += mh.faceCount
                }
            case .light: lights += 1
            case .camera: cameras += 1
            case .empty: break
            }
        }
        for mat in snapshot.materials.values where mat.surfacePattern != .none {
            patternsUsed.insert(mat.surfacePattern.rawValue)
        }
        return .json(.object([
            "sceneName": .string(snapshot.name),
            "objectCount": .int(Int64(snapshot.objects.count)),
            "meshObjectCount": .int(Int64(meshObjs)),
            "uniqueMeshCount": .int(Int64(snapshot.meshes.count)),
            "materialCount": .int(Int64(snapshot.materials.count)),
            "lightCount": .int(Int64(lights)),
            "cameraCount": .int(Int64(cameras)),
            "clipCount": .int(Int64(snapshot.clips.count)),
            "totalVertices": .int(Int64(totalVerts)),
            "totalFaces": .int(Int64(totalFaces)),
            "proceduralShadersUsed": .array(patternsUsed.sorted().map { .string($0) }),
            "environmentPreset": .string(snapshot.environment.preset.rawValue),
            "toneMapper": .string(snapshot.environment.postProcess.toneMapper.rawValue),
            "colorLook": .string(snapshot.environment.postProcess.colorLook.rawValue)
        ]))
    }

    private func handleSceneFocusCameraOnObject(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let ref = try requireString("object", in: args)
        let hero = try resolveObject(ref, in: snapshot)
        let azDeg = args["azimuthDegrees"]?.doubleValue ?? 28.0
        let elDeg = max(-45.0, min(80.0, args["elevationDegrees"]?.doubleValue ?? 18.0))
        let focalMM = max(18.0, min(200.0, args["focalLengthMM"]?.doubleValue ?? 50.0))
        let distScale = max(1.2, min(12.0, args["distanceScale"]?.doubleValue ?? 3.0))
        let b = computeWorldBounds(of: hero.id, in: snapshot)
        let center = b.isValid ? b.center : hero.transform.translation
        let rad = b.isValid ? max(0.25, simd_length(b.extents) * 0.5) : 1.0
        let dist = rad * distScale * (focalMM / 50.0)
        let az = azDeg * .pi / 180.0, el = elDeg * .pi / 180.0
        let eye = center + SIMD3(sin(az) * cos(el) * dist, sin(el) * dist, cos(az) * cos(el) * dist)
        let xf = CameraMath.cameraWorldTransform(eye: eye, target: center)
        let camID = ObjectID()
        let camName = makeUniqueName(base: args["cameraName"]?.stringValue ?? "\(hero.name)_HeroCam", in: snapshot)
        let camObj = SceneObject(id: camID, name: camName, collectionID: snapshot.rootCollectionID, transform: xf, kind: .camera(CameraData(projection: .perspective(focalLengthMM: focalMM), nearClip: max(0.01, rad * 0.01), farClip: max(250.0, dist * 40.0))))
        let (updated, _, _) = try await host.applyCommand(.batch(commands: [.addObject(object: camObj, mesh: nil, meshName: nil), .setActiveCamera(camID)], label: "Focus Camera on \(hero.name)"), label: "Focus Camera")
        return .json(.object([
            "cameraID": .string(camID.uuidString),
            "cameraName": .string(camName),
            "targetObject": .string(hero.name),
            "focusDistance": .double(simd_length(center - eye)),
            "focalLengthMM": .double(focalMM),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateReflectionPool(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let poolW = max(1.0, min(40.0, args["width"]?.doubleValue ?? 5.5))
        let poolL = max(1.5, min(60.0, args["length"]?.doubleValue ?? 10.0))
        var center = SIMD3<Double>(0, 0, poolL * 0.5 + 1.0)
        if let targetRef = args["targetObject"]?.stringValue {
            let hero = try resolveObject(targetRef, in: snapshot)
            let b = computeWorldBounds(of: hero.id, in: snapshot)
            if b.isValid {
                center = SIMD3(b.center.x, 0.0, b.max.z + poolL * 0.5 + 0.8)
            }
        }
        var cmds: [DocumentCommand] = []
        let waterMatID: MaterialID
        if let wm = args["waterMaterial"]?.stringValue {
            waterMatID = try resolveMaterial(wm, in: snapshot).id
        } else {
            waterMatID = MaterialID()
            let wm = MaterialResource(id: waterMatID, name: "ReflectionPoolWater", baseColorFactor: SIMD4(0.03, 0.22, 0.34, 1.0), metallicFactor: 0.14, roughnessFactor: 0.03, clearcoatFactor: 1.0, clearcoatRoughness: 0.015, surfacePattern: .waterRipples, patternScale: 0.65)
            cmds.append(.createMaterial(material: wm))
        }
        let rimMatID: MaterialID
        if let rm = args["rimMaterial"]?.stringValue {
            rimMatID = try resolveMaterial(rm, in: snapshot).id
        } else {
            rimMatID = MaterialID()
            let rm = MaterialResource(id: rimMatID, name: "ReflectionPoolMarbleRim", baseColorFactor: SIMD4(0.92, 0.90, 0.86, 1.0), metallicFactor: 0.0, roughnessFactor: 0.22, clearcoatFactor: 0.65, surfacePattern: .marble, patternScale: 1.2)
            cmds.append(.createMaterial(material: rm))
        }
        let rimMesh = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))
        let rimObj = SceneObject(id: ObjectID(), name: makeUniqueName(base: "ReflectionPoolRim", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(center.x, 0.07, center.z), scale: SIMD3(poolW + 0.7, 0.14, poolL + 0.7)), kind: .mesh(MeshObjectData(meshID: rimMesh.meshID, materialSlots: [rimMatID])))
        let waterMesh = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))
        let waterObj = SceneObject(id: ObjectID(), name: makeUniqueName(base: "ReflectionPoolWater", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(center.x, 0.145, center.z), scale: SIMD3(poolW, 0.02, poolL)), kind: .mesh(MeshObjectData(meshID: waterMesh.meshID, materialSlots: [waterMatID])))
        cmds.append(.addObject(object: rimObj, mesh: rimMesh, meshName: "ReflectionPoolRimMesh"))
        cmds.append(.addObject(object: waterObj, mesh: waterMesh, meshName: "ReflectionPoolWaterMesh"))
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Reflecting Pool"), label: "Create Reflecting Pool")
        return .json(.object([
            "rimObject": .string(rimObj.name),
            "waterObject": .string(waterObj.name),
            "center": .from(center),
            "width": .double(poolW),
            "length": .double(poolL),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneV7GrandShowcaseAudit() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let shaderCount = ProceduralSurfacePattern.allCases.filter { $0 != .none }.count
        let hdriCount = EnvironmentPreset.allCases.count
        let lutCount = ColorGradeLook.allCases.count
        let toolCount = MCPToolRegistry.allSchemas.count
        let hasMeshes = snapshot.objects.values.contains { $0.kind.meshData != nil }
        let hasCamera = snapshot.objects.values.contains { if case .camera = $0.kind { return true } else { return false } }
        return .json(.object([
            "studioVersion": .string("MacPoly V7.8"),
            "nativeMCPToolCount": .int(Int64(toolCount)),
            "builtIn3DMetalShaderCount": .int(Int64(shaderCount)),
            "proceduralHDRIDomeCount": .int(Int64(hdriCount)),
            "cinemaFilmLookLUTCount": .int(Int64(lutCount)),
            "activeSceneReady": .bool(hasMeshes && hasCamera),
            "objectCount": .int(Int64(snapshot.objects.count)),
            "materialCount": .int(Int64(snapshot.materials.count))
        ]))
    }

    // MARK: - V7.1 Monumental Engineering, Linear Duplication & Batch Visibility (204 Native MCP Tools!)

    private func handleObjectAddDutchWindmill(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 6.4
        let sailSpan = args["sailSpan"]?.doubleValue ?? 4.6
        let towerMat: MaterialID? = try args["towerMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let timberMat: MaterialID? = try args["timberMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let canvasMat: MaterialID? = try args["canvasMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MonumentalEngineeringGenerators.dutchWindmill(height: height, sailSpan: sailSpan)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "DutchWindmill", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [towerMat, timberMat, canvasMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Dutch Windmill")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddCrystalFountain(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 2.6
        let height = args["height"]?.doubleValue ?? 3.6
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let brassMat: MaterialID? = try args["brassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let waterMat: MaterialID? = try args["waterMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MonumentalEngineeringGenerators.crystalFountain(radius: radius, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CrystalFountain", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, brassMat, waterMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Crystal Fountain")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneDuplicateAlongLine(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let src = try resolveObject(try requireString("object", in: args), in: snapshot)
        let count = max(1, min(64, Int(args["count"]?.intValue ?? 5)))
        func readVec3(_ key: String) -> SIMD3<Double>? {
            guard let arr = args[key]?.arrayValue, arr.count >= 3,
                  let x = arr[0].doubleValue, let y = arr[1].doubleValue, let z = arr[2].doubleValue else { return nil }
            return SIMD3<Double>(x, y, z)
        }
        let start = readVec3("start") ?? src.transform.translation
        let endOpt = readVec3("end")
        let stepVec = readVec3("step") ?? SIMD3<Double>(2.0, 0.0, 0.0)
        let yawStep = args["yawStepDegrees"]?.doubleValue ?? 0.0
        let prefix = args["namePrefix"]?.stringValue ?? "\(src.name)_Line"

        var cmds: [DocumentCommand] = []
        var createdNames: [JSONValue] = []
        var usedNames = Set(snapshot.objects.values.map(\.name))

        for i in 0..<count {
            let pos: SIMD3<Double>
            if let end = endOpt {
                let t = count == 1 ? 0.0 : Double(i) / Double(count - 1)
                pos = start + (end - start) * t
            } else {
                pos = start + stepVec * Double(i + 1)
            }
            var t = src.transform
            t.translation = pos
            if abs(yawStep) > 1e-6 {
                let rad = yawStep * Double(i) * .pi / 180.0
                t.rotation = Quatd(xyzw: SIMD4<Double>(0.0, sin(rad * 0.5), 0.0, cos(rad * 0.5))) * t.rotation
            }
            var name = String(format: "%@_%02d", prefix, i + 1)
            var suffix = 1
            while usedNames.contains(name) {
                name = String(format: "%@_%02d_%d", prefix, i + 1, suffix)
                suffix += 1
            }
            usedNames.insert(name)
            let dup = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: src.collectionID,
                parentID: src.parentID,
                transform: t,
                viewportVisible: src.viewportVisible,
                kind: src.kind
            )
            cmds.append(.addObject(object: dup, mesh: nil, meshName: nil))
            createdNames.append(.string(name))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Duplicate Along Line"), label: "Duplicate Along Line")
        return .json(.object([
            "sourceObject": .string(src.name),
            "createdCount": .int(Int64(count)),
            "createdObjects": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneBatchSetVisibility(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let visible = args["visible"]?.boolValue else {
            throw MCPToolError(code: "INVALID_ARGUMENTS", message: "Missing required boolean 'visible'.")
        }
        var targetIDs: [ObjectID] = []
        var targetNames: [JSONValue] = []
        if let arr = args["objects"]?.arrayValue {
            for item in arr {
                if let s = item.stringValue, let obj = try? resolveObject(s, in: snapshot) {
                    if !targetIDs.contains(obj.id) {
                        targetIDs.append(obj.id)
                        targetNames.append(.string(obj.name))
                    }
                }
            }
        }
        if let prefix = args["prefix"]?.stringValue, !prefix.isEmpty {
            let lower = prefix.lowercased()
            for obj in snapshot.objects.values.sorted(by: { $0.name < $1.name }) {
                if obj.name.lowercased().hasPrefix(lower), !targetIDs.contains(obj.id) {
                    targetIDs.append(obj.id)
                    targetNames.append(.string(obj.name))
                }
            }
        }
        guard !targetIDs.isEmpty else {
            throw MCPToolError(code: "NO_MATCHING_OBJECTS", message: "No scene objects matched the given objects list or prefix.")
        }
        let (updated, _, _) = try await host.applyCommand(
            .batch(commands: [
                .setVisibility(objectIDs: targetIDs, viewportVisible: visible),
                .setRenderIncluded(objectIDs: targetIDs, renderVisible: visible)
            ], label: visible ? "Batch Show Objects" : "Batch Hide Objects"),
            label: visible ? "Batch Show Objects" : "Batch Hide Objects"
        )
        return .json(.object([
            "visible": .bool(visible),
            "updatedCount": .int(Int64(targetIDs.count)),
            "updatedObjects": .array(targetNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.2 Pastoral & Roman Wonders, Symmetric Boulevard & Render Mode Comparator (208 Native MCP Tools!)

    private func handleObjectAddTulipBed(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 3.2
        let depth = args["depth"]?.doubleValue ?? 1.6
        let rows = Int(args["rows"]?.intValue ?? 3)
        let soilMat: MaterialID? = try args["soilMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let stemMat: MaterialID? = try args["stemMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let petalMat: MaterialID? = try args["petalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try PastoralWondersGenerators.tulipFlowerBed(width: width, depth: depth, rows: rows)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TulipFlowerBed", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [soilMat, stemMat, petalMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Tulip Flower Bed")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddRomanAqueduct(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 16.0
        let height = args["height"]?.doubleValue ?? 6.2
        let arches = Int(args["arches"]?.intValue ?? 4)
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let trimMat: MaterialID? = try args["trimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let waterMat: MaterialID? = try args["waterMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try PastoralWondersGenerators.romanAqueduct(length: length, height: height, arches: arches)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "RomanAqueduct", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, trimMat, waterMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Roman Aqueduct")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateBoulevard(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let src = try resolveObject(try requireString("object", in: args), in: snapshot)
        let pairs = max(1, min(24, Int(args["pairs"]?.intValue ?? 4)))
        let halfW = args["halfWidth"]?.doubleValue ?? 4.5
        let startZ = args["startZ"]?.doubleValue ?? 2.0
        let stepZ = args["stepZ"]?.doubleValue ?? -3.2
        let centerX = args["centerX"]?.doubleValue ?? 0.0
        let yPos = args["y"]?.doubleValue ?? src.transform.translation.y
        let faceInward = args["faceInward"]?.boolValue ?? false
        let prefix = args["namePrefix"]?.stringValue ?? "\(src.name)_Blvd"

        var cmds: [DocumentCommand] = []
        var createdNames: [JSONValue] = []
        var usedNames = Set(snapshot.objects.values.map(\.name))

        for i in 0..<pairs {
            let z = startZ + Double(i) * stepZ
            for side in [-1.0, 1.0] {
                var t = src.transform
                t.translation = SIMD3(centerX + side * halfW, yPos, z)
                if faceInward {
                    let yaw = (side < 0 ? Double.pi * 0.5 : -Double.pi * 0.5)
                    t.rotation = Quatd(xyzw: SIMD4<Double>(0.0, sin(yaw * 0.5), 0.0, cos(yaw * 0.5))) * t.rotation
                }
                let sideTag = side < 0 ? "L" : "R"
                var name = String(format: "%@_%@%02d", prefix, sideTag, i + 1)
                var suffix = 1
                while usedNames.contains(name) {
                    name = String(format: "%@_%@%02d_%d", prefix, sideTag, i + 1, suffix)
                    suffix += 1
                }
                usedNames.insert(name)
                let dup = SceneObject(
                    id: ObjectID(),
                    name: name,
                    collectionID: src.collectionID,
                    parentID: src.parentID,
                    transform: t,
                    viewportVisible: src.viewportVisible,
                    kind: src.kind
                )
                cmds.append(.addObject(object: dup, mesh: nil, meshName: nil))
                createdNames.append(.string(name))
            }
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Boulevard"), label: "Create Boulevard")
        return .json(.object([
            "sourceObject": .string(src.name),
            "pairCount": .int(Int64(pairs)),
            "createdCount": .int(Int64(createdNames.count)),
            "createdObjects": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCompareRenderModes(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let outDir = try requireString("outputDirectory", in: args)
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let width = Int(args["width"]?.intValue ?? 480)
        let height = Int(args["height"]?.intValue ?? 300)
        let spp = Int(args["spp"]?.intValue ?? 16)
        let rasterPath = (outDir as NSString).appendingPathComponent("compare_raster.png")
        let ptPath = (outDir as NSString).appendingPathComponent("compare_pathtracer.png")

        var baseArgs: [String: JSONValue] = [
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "includeBase64Image": .bool(false)
        ]
        if let cam = args["camera"] { baseArgs["camera"] = cam }

        var rArgs = baseArgs
        rArgs["engine"] = .string("raster")
        rArgs["outputPath"] = .string(rasterPath)
        let t0 = Date()
        let rRes = try await handleRenderFrame(rArgs)
        let rasterMs = Date().timeIntervalSince(t0) * 1000.0
        if rRes.isError { return rRes }

        var pArgs = baseArgs
        pArgs["engine"] = .string("pathtracer")
        pArgs["spp"] = .int(Int64(spp))
        pArgs["denoise"] = .bool(true)
        pArgs["outputPath"] = .string(ptPath)
        let t1 = Date()
        let pRes = try await handleRenderFrame(pArgs)
        let ptMs = Date().timeIntervalSince(t1) * 1000.0
        if pRes.isError { return pRes }

        return .json(.object([
            "rasterPath": .string(rasterPath),
            "pathtracerPath": .string(ptPath),
            "rasterTimeMs": .double(rasterMs),
            "pathtracerTimeMs": .double(ptMs),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "spp": .int(Int64(spp))
        ]))
    }

    // MARK: - V7.3 Cyber Metropolis Transit, Holo Billboard Tower, Randomizer & Neon Skyline (212 Native MCP Tools!)

    private func handleObjectAddCyberMonorail(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 16.0
        let hullMat: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassMat: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let neonMat: MaterialID? = try args["neonMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try CyberMetropolisGenerators.cyberMonorailTrain(length: length)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "CyberMonorail", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullMat, glassMat, neonMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Cyber Monorail")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddHoloBillboardTower(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 12.0
        let steelMat: MaterialID? = try args["steelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let screenMat: MaterialID? = try args["screenMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let neonMat: MaterialID? = try args["neonMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try CyberMetropolisGenerators.holoBillboardTower(height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "HoloBillboardTower", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [steelMat, screenMat, neonMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Holo Billboard Tower")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneRandomizeTransforms(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var targets: [SceneObject] = []
        var seen = Set<ObjectID>()
        if let arr = args["objects"]?.arrayValue {
            for item in arr {
                if let s = item.stringValue, let obj = try? resolveObject(s, in: snapshot), seen.insert(obj.id).inserted {
                    targets.append(obj)
                }
            }
        }
        if let prefix = args["prefix"]?.stringValue, !prefix.isEmpty {
            let lower = prefix.lowercased()
            for obj in snapshot.objects.values.sorted(by: { $0.name < $1.name }) {
                if obj.name.lowercased().hasPrefix(lower), seen.insert(obj.id).inserted {
                    targets.append(obj)
                }
            }
        }
        guard !targets.isEmpty else {
            throw MCPToolError(code: "NO_MATCHING_OBJECTS", message: "No scene objects matched the given objects list or prefix.")
        }
        let posJitter = args["positionJitter"]?.vec3Value ?? SIMD3<Double>(0.25, 0.0, 0.25)
        let yawJitter = args["yawJitterDegrees"]?.doubleValue ?? 15.0
        let scaleJitter = max(0.0, min(0.5, args["scaleJitter"]?.doubleValue ?? 0.12))
        var state = UInt64(bitPattern: Int64(args["seed"]?.intValue ?? 42)) ^ 0x9E3779B97F4A7C15
        func nextUnit() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let u = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
            return u * 2.0 - 1.0
        }

        var cmds: [DocumentCommand] = []
        var names: [JSONValue] = []
        for obj in targets {
            var t = obj.transform
            t.translation += SIMD3(nextUnit() * posJitter.x, nextUnit() * posJitter.y, nextUnit() * posJitter.z)
            let yawRad = (nextUnit() * yawJitter) * .pi / 180.0
            t.rotation = Quatd(xyzw: SIMD4<Double>(0.0, sin(yawRad * 0.5), 0.0, cos(yawRad * 0.5))) * t.rotation
            let sf = max(0.25, 1.0 + nextUnit() * scaleJitter)
            t.scale *= sf
            cmds.append(.setTransform(objectID: obj.id, transform: t))
            names.append(.string(obj.name))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Randomize Transforms"), label: "Randomize Transforms")
        return .json(.object([
            "updatedCount": .int(Int64(targets.count)),
            "updatedObjects": .array(names),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateNeonSkyline(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let count = max(3, min(24, Int(args["count"]?.intValue ?? 9)))
        let spanW = max(12.0, min(160.0, args["spanWidth"]?.doubleValue ?? 46.0))
        let zPos = args["zPosition"]?.doubleValue ?? -28.0
        let minH = max(4.0, args["minHeight"]?.doubleValue ?? 11.0)
        let maxH = max(minH + 2.0, args["maxHeight"]?.doubleValue ?? 24.0)
        let prefix = args["namePrefix"]?.stringValue ?? "SkylineTower"
        var state = UInt64(bitPattern: Int64(args["seed"]?.intValue ?? 73)) ^ 0xA0761D6478BD642F
        func next01() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }

        var cmds: [DocumentCommand] = []
        let facadeMatID: MaterialID
        if let mName = args["facadeMaterial"]?.stringValue {
            facadeMatID = try resolveMaterial(mName, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "NeonRainSkylineGlass")
            mat.baseColorFactor = SIMD4<Double>(0.04, 0.08, 0.16, 1.0)
            mat.metallicFactor = 0.30
            mat.roughnessFactor = 0.08
            mat.clearcoatFactor = 1.0
            mat.clearcoatRoughness = 0.02
            mat.surfacePattern = .neonRainStreaks
            mat.patternScale = 0.45
            cmds.append(.createMaterial(material: mat))
            facadeMatID = mat.id
        }
        let beaconMatID: MaterialID
        if let bName = args["beaconMaterial"]?.stringValue {
            beaconMatID = try resolveMaterial(bName, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "SkylineAviationBeacon")
            mat.baseColorFactor = SIMD4<Double>(1.0, 0.18, 0.48, 1.0)
            mat.emissiveFactor = SIMD3<Double>(1.0, 0.22, 0.56) * 8.0
            cmds.append(.createMaterial(material: mat))
            beaconMatID = mat.id
        }

        var usedNames = Set(snapshot.objects.values.map(\.name))
        var createdNames: [JSONValue] = []
        let unitCube = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))

        for i in 0..<count {
            let t = count == 1 ? 0.5 : Double(i) / Double(count - 1)
            let x = -spanW * 0.5 + t * spanW + (next01() - 0.5) * 1.6
            let z = zPos + (next01() - 0.5) * 9.0
            let h = minH + next01() * (maxH - minH)
            let w = 2.6 + next01() * 2.8
            let d = 2.6 + next01() * 2.8

            var tName = String(format: "%@_%02d", prefix, i + 1)
            var s = 1
            while usedNames.contains(tName) { tName = String(format: "%@_%02d_%d", prefix, i + 1, s); s += 1 }
            usedNames.insert(tName)

            let bodyObj = SceneObject(
                id: ObjectID(),
                name: tName,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(x, h * 0.5, z), scale: SIMD3(w, h, d)),
                kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [facadeMatID]))
            )
            cmds.append(.addObject(object: bodyObj, mesh: i == 0 ? unitCube : nil, meshName: i == 0 ? "SkylineUnitCube" : nil))
            createdNames.append(.string(tName))

            // Stepped upper crown + glowing rooftop neon strip!
            let crownH = h * (0.14 + next01() * 0.12)
            let crownName = "\(tName)_Crown"
            usedNames.insert(crownName)
            let crownObj = SceneObject(
                id: ObjectID(),
                name: crownName,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(x, h + crownH * 0.5, z), scale: SIMD3(w * 0.66, crownH, d * 0.66)),
                kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [facadeMatID]))
            )
            cmds.append(.addObject(object: crownObj, mesh: nil, meshName: nil))

            let trimName = "\(tName)_Beacon"
            usedNames.insert(trimName)
            let trimObj = SceneObject(
                id: ObjectID(),
                name: trimName,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(x, h + crownH + 0.16, z), scale: SIMD3(w * 0.70, 0.24, d * 0.70)),
                kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [beaconMatID]))
            )
            cmds.append(.addObject(object: trimObj, mesh: nil, meshName: nil))
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Neon Skyline"), label: "Create Neon Skyline")
        return .json(.object([
            "towerCount": .int(Int64(count)),
            "createdTowers": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.4 Venetian Gothic Heritage, Bounds-Exact Row Aligner & Canal Corridor Builder (216 Native MCP Tools!)

    private func handleObjectAddVenetianPalazzo(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 8.4
        let height = args["height"]?.doubleValue ?? 7.8
        let wallMat: MaterialID? = try args["wallMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let marbleMat: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try VenetianHeritageGenerators.venetianPalazzoFacade(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VenetianPalazzo", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [wallMat, marbleMat, winMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Venetian Palazzo")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddBellCampanile(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 14.8
        let brickMat: MaterialID? = try args["brickMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let marbleMat: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let spireMat: MaterialID? = try args["spireMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try VenetianHeritageGenerators.grandBellCampanile(height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "BellCampanile", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [brickMat, marbleMat, spireMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Bell Campanile")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneAlignObjectsRow(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var targets: [SceneObject] = []
        var seen = Set<ObjectID>()
        if let arr = args["objects"]?.arrayValue {
            for item in arr {
                if let s = item.stringValue, let obj = try? resolveObject(s, in: snapshot), seen.insert(obj.id).inserted {
                    targets.append(obj)
                }
            }
        }
        if let prefix = args["prefix"]?.stringValue, !prefix.isEmpty {
            let lower = prefix.lowercased()
            for obj in snapshot.objects.values.sorted(by: { $0.name < $1.name }) {
                if obj.name.lowercased().hasPrefix(lower), seen.insert(obj.id).inserted {
                    targets.append(obj)
                }
            }
        }
        guard !targets.isEmpty else {
            throw MCPToolError(code: "NO_MATCHING_OBJECTS", message: "No scene objects matched the given objects list or prefix.")
        }
        let axis = (args["axis"]?.stringValue ?? "x").lowercased()
        let useZ = (axis == "z")
        let gap = args["gap"]?.doubleValue ?? 0.5

        var extents: [Double] = []
        for obj in targets {
            let ext: Double
            if case .mesh(let m) = obj.kind, let mesh = snapshot.meshes[m.meshID] {
                let sz = (mesh.bounds.max - mesh.bounds.min) * SIMD3<Double>(abs(obj.transform.scale.x), abs(obj.transform.scale.y), abs(obj.transform.scale.z))
                ext = max(0.2, useZ ? sz.z : sz.x)
            } else {
                ext = 1.0
            }
            extents.append(ext)
        }
        let totalSpan = extents.reduce(0, +) + gap * Double(max(0, targets.count - 1))
        var cursor = args["startCoordinate"]?.doubleValue ?? (-totalSpan * 0.5)
        var cmds: [DocumentCommand] = []
        var names: [JSONValue] = []
        for (idx, obj) in targets.enumerated() {
            let half = extents[idx] * 0.5
            let centerCoord = cursor + half
            var t = obj.transform
            if useZ { t.translation.z = centerCoord } else { t.translation.x = centerCoord }
            cmds.append(.setTransform(objectID: obj.id, transform: t))
            names.append(.string(obj.name))
            cursor += extents[idx] + gap
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Align Objects Row"), label: "Align Objects Row")
        return .json(.object([
            "axis": .string(useZ ? "z" : "x"),
            "alignedCount": .int(Int64(targets.count)),
            "totalSpan": .double(totalSpan),
            "alignedObjects": .array(names),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateCanalCorridor(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let canalW = max(2.5, min(32.0, args["canalWidth"]?.doubleValue ?? 8.4))
        let length = max(12.0, min(140.0, args["length"]?.doubleValue ?? 44.0))
        let quayW = max(2.0, min(30.0, args["quayWidth"]?.doubleValue ?? 10.0))

        var cmds: [DocumentCommand] = []
        let waterMatID: MaterialID
        if let wm = args["waterMaterial"]?.stringValue {
            waterMatID = try resolveMaterial(wm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "CanalCorridorWater")
            m.baseColorFactor = SIMD4<Double>(0.03, 0.14, 0.22, 1.0)
            m.metallicFactor = 0.15
            m.roughnessFactor = 0.04
            m.clearcoatFactor = 1.0
            m.clearcoatRoughness = 0.015
            m.surfacePattern = .waterRipples
            m.patternScale = 0.55
            cmds.append(.createMaterial(material: m))
            waterMatID = m.id
        }
        let quayMatID: MaterialID
        if let qm = args["quayMaterial"]?.stringValue {
            quayMatID = try resolveMaterial(qm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "CanalCorridorQuayStone")
            m.baseColorFactor = SIMD4<Double>(0.76, 0.72, 0.65, 1.0)
            m.roughnessFactor = 0.56
            m.surfacePattern = .cobblestone
            m.patternScale = 0.9
            cmds.append(.createMaterial(material: m))
            quayMatID = m.id
        }
        let postMatID: MaterialID
        if let pm = args["postMaterial"]?.stringValue {
            postMatID = try resolveMaterial(pm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "CanalMooringTimber")
            m.baseColorFactor = SIMD4<Double>(0.42, 0.12, 0.14, 1.0)
            m.roughnessFactor = 0.50
            m.surfacePattern = .woodGrain
            m.patternScale = 2.0
            cmds.append(.createMaterial(material: m))
            postMatID = m.id
        }

        let waterMesh = MeshHandle.plane(width: canalW + quayW * 2.0 + 40.0, depth: length + 40.0)
        let waterObj = SceneObject(id: ObjectID(), name: makeUniqueName(base: "GrandCanalWater", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(0, 0.0, -length * 0.2)), kind: .mesh(MeshObjectData(meshID: waterMesh.meshID, materialSlots: [waterMatID])))
        cmds.append(.addObject(object: waterObj, mesh: waterMesh, meshName: "GrandCanalWaterMesh"))

        let quayCube = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))
        let qOffset = canalW * 0.5 + quayW * 0.5
        let leftQuay = SceneObject(id: ObjectID(), name: makeUniqueName(base: "CanalQuayLeft", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(-qOffset, 0.12, -length * 0.2), scale: SIMD3(quayW, 0.72, length)), kind: .mesh(MeshObjectData(meshID: quayCube.meshID, materialSlots: [quayMatID])))
        let rightQuay = SceneObject(id: ObjectID(), name: makeUniqueName(base: "CanalQuayRight", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3( qOffset, 0.12, -length * 0.2), scale: SIMD3(quayW, 0.72, length)), kind: .mesh(MeshObjectData(meshID: quayCube.meshID, materialSlots: [quayMatID])))
        cmds.append(.addObject(object: leftQuay, mesh: quayCube, meshName: "CanalQuayMesh"))
        cmds.append(.addObject(object: rightQuay, mesh: nil, meshName: nil))

        // Venetian paline wooden mooring posts flanking the water edge
        let postCyl = MeshHandle.cylinder(radius: 0.12, height: 1.9, segments: 10)
        for i in 0..<5 {
            let z = 6.0 - Double(i) * 5.2
            for side in [-1.0, 1.0] {
                let px = side * (canalW * 0.5 - 0.35)
                let postObj = SceneObject(id: ObjectID(), name: makeUniqueName(base: "CanalPalina_\(side < 0 ? "L" : "R")\(i+1)", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(px, 0.85, z)), kind: .mesh(MeshObjectData(meshID: postCyl.meshID, materialSlots: [postMatID])))
                cmds.append(.addObject(object: postObj, mesh: (i == 0 && side < 0) ? postCyl : nil, meshName: (i == 0 && side < 0) ? "CanalPalinaMesh" : nil))
            }
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Canal Corridor"), label: "Create Canal Corridor")
        return .json(.object([
            "canalWidth": .double(canalW),
            "length": .double(length),
            "waterObject": .string(waterObj.name),
            "leftQuay": .string(leftQuay.name),
            "rightQuay": .string(rightQuay.name),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.5 GRAND MILESTONE: Eiffel Tower, Astral Portal, AI Hero Shot Composer & 5-Format Publisher (220 Native MCP Tools!)

    private func handleObjectAddEiffelTower(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 17.5
        let ironMat: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let trimMat: MaterialID? = try args["trimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let beaconMat: MaterialID? = try args["beaconMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MythicLandmarkGenerators.eiffelIronTower(height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "EiffelIronTower", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [ironMat, trimMat, beaconMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Eiffel Tower")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddAstralPortal(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 3.2
        let ringMat: MaterialID? = try args["ringMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let chevMat: MaterialID? = try args["chevronMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let vorMat: MaterialID? = try args["vortexMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try MythicLandmarkGenerators.crystalAstralPortal(radius: radius)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AstralPortal", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [ringMat, chevMat, vorMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Astral Portal")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneAutoComposeHeroShot(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var minPt = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxPt = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        var foundMesh = false
        for obj in snapshot.objects.values where obj.viewportVisible {
            if case .mesh(let m) = obj.kind, let mesh = snapshot.meshes[m.meshID] {
                let half = (mesh.bounds.max - mesh.bounds.min) * 0.5
                let sHalf = SIMD3<Double>(abs(obj.transform.scale.x) * half.x, abs(obj.transform.scale.y) * half.y, abs(obj.transform.scale.z) * half.z)
                let c = obj.transform.translation + (mesh.bounds.min + mesh.bounds.max) * 0.5 * obj.transform.scale
                minPt = simd_min(minPt, c - sHalf)
                maxPt = simd_max(maxPt, c + sHalf)
                foundMesh = true
            }
        }
        let center = foundMesh ? (minPt + maxPt) * 0.5 : SIMD3<Double>(0, 1.0, 0)
        let radius = foundMesh ? max(1.5, simd_length(maxPt - minPt) * 0.5) : 4.0
        let focalMM = max(16.0, min(120.0, args["focalLengthMM"]?.doubleValue ?? 35.0))
        let azRad = (args["azimuthDegrees"]?.doubleValue ?? 28.0) * .pi / 180.0
        let elRad = (args["elevationDegrees"]?.doubleValue ?? 18.0) * .pi / 180.0
        let dist = radius * (focalMM / 22.0) * 1.45
        let camPos = center + SIMD3<Double>(
            sin(azRad) * cos(elRad) * dist,
            sin(elRad) * dist,
            cos(azRad) * cos(elRad) * dist
        )
        let camName = args["cameraName"]?.stringValue ?? "AutoHeroCam"
        let camRes = try await handleObjectAddCamera([
            "name": .string(camName),
            "position": .from(camPos),
            "target": .from(center),
            "focalLengthMM": .double(focalMM),
            "setActive": .bool(true)
        ])
        if camRes.isError { return camRes }

        var env = (await host.readSnapshot()).environment
        env.postProcess.toneMapper = .agx
        env.postProcess.ssaoEnabled = true
        env.postProcess.bloomEnabled = true
        env.postProcess.fxaaEnabled = true
        if let lookStr = args["colorLook"]?.stringValue, let look = ColorGradeLook(rawValue: lookStr) {
            env.postProcess.colorLook = look
        } else {
            env.postProcess.colorLook = .kodak2383
        }
        let (updated, _, _) = try await host.applyCommand(.updateEnvironment(env), label: "Auto Compose Hero Shot")
        return .json(.object([
            "cameraName": .string(camName),
            "position": .from(camPos),
            "target": .from(center),
            "focusDistance": .double(dist),
            "focalLengthMM": .double(focalMM),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneExportAllFormats(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let outDir = try requireString("outputDirectory", in: args)
        try FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
        let stem = args["baseName"]?.stringValue ?? (snapshot.name.isEmpty ? "MacPolyScene" : snapshot.name)
        let macpolyPath = (outDir as NSString).appendingPathComponent("\(stem).macpoly")
        let glbPath     = (outDir as NSString).appendingPathComponent("\(stem).glb")
        let usdzPath    = (outDir as NSString).appendingPathComponent("\(stem).usdz")
        let objPath     = (outDir as NSString).appendingPathComponent("\(stem).obj")
        let pngPath     = (outDir as NSString).appendingPathComponent("\(stem).png")

        let saveRes = try await handleSceneSave(["path": .string(macpolyPath)])
        if saveRes.isError { return saveRes }
        let glbRes = try await handleExportGLB(["outputPath": .string(glbPath), "allowLoss": .array([.string("all")])])
        if glbRes.isError { return glbRes }
        let usdzRes = try await handleExportUSDZ(["outputPath": .string(usdzPath), "allowLoss": .array([.string("all")])])
        if usdzRes.isError { return usdzRes }
        let objRes = try await handleExportOBJ(["outputPath": .string(objPath), "allowLoss": .array([.string("all")])])
        if objRes.isError { return objRes }
        let width = Int(args["width"]?.intValue ?? 640)
        let height = Int(args["height"]?.intValue ?? 400)
        let spp = Int(args["spp"]?.intValue ?? 24)
        let pngRes = try await handleRenderFrame([
            "engine": .string("pathtracer"),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "spp": .int(Int64(spp)),
            "denoise": .bool(true),
            "outputPath": .string(pngPath),
            "includeBase64Image": .bool(false)
        ])
        if pngRes.isError { return pngRes }

        return .json(.object([
            "macpolyPath": .string(macpolyPath),
            "glbPath": .string(glbPath),
            "usdzPath": .string(usdzPath),
            "objPath": .string(objPath),
            "pngPath": .string(pngPath),
            "formatsExported": .int(5)
        ]))
    }

    // MARK: - V7.6 Andean Inca Sanctuary, Rope Bridge, Stepped Terraces & Material Usage Auditor (224 Native MCP Tools!)

    private func handleObjectAddIncaSunTemple(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 9.2
        let height = args["height"]?.doubleValue ?? 5.6
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let terMat: MaterialID? = try args["terraceMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AndeanSanctuaryGenerators.incaSunTemple(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "IncaSunTemple", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, terMat, goldMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Inca Sun Temple")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddRopeBridge(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let span = args["span"]?.doubleValue ?? 14.0
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let plankMat: MaterialID? = try args["plankMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ropeMat: MaterialID? = try args["ropeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AndeanSanctuaryGenerators.suspensionRopeBridge(span: span)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SuspensionRopeBridge", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, plankMat, ropeMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Suspension Rope Bridge")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateTerraceSteps(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let tiers = max(2, min(10, Int(args["tiers"]?.intValue ?? 4)))
        let baseW = max(6.0, min(80.0, args["baseWidth"]?.doubleValue ?? 22.0))
        let tierD = max(1.2, min(12.0, args["tierDepth"]?.doubleValue ?? 3.2))
        let tierH = max(0.3, min(4.0, args["tierHeight"]?.doubleValue ?? 0.95))
        let startZ = args["startZ"]?.doubleValue ?? 2.0
        let prefix = args["namePrefix"]?.stringValue ?? "IncaTerrace"

        var cmds: [DocumentCommand] = []
        let wallMatID: MaterialID
        if let wm = args["wallMaterial"]?.stringValue {
            wallMatID = try resolveMaterial(wm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "TerraceIncaGranite")
            m.baseColorFactor = SIMD4<Double>(0.58, 0.56, 0.50, 1.0)
            m.roughnessFactor = 0.78
            m.surfacePattern = .incaPolygonalStone
            m.patternScale = 0.85
            cmds.append(.createMaterial(material: m))
            wallMatID = m.id
        }
        let grassMatID: MaterialID
        if let gm = args["grassMaterial"]?.stringValue {
            grassMatID = try resolveMaterial(gm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "TerraceAndeanGrass")
            m.baseColorFactor = SIMD4<Double>(0.18, 0.44, 0.14, 1.0)
            m.roughnessFactor = 0.86
            m.surfacePattern = .emeraldMoss
            m.patternScale = 0.65
            cmds.append(.createMaterial(material: m))
            grassMatID = m.id
        }

        let unitCube = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))
        var createdNames: [JSONValue] = []
        for i in 0..<tiers {
            let w = baseW * (1.0 - Double(i) * 0.08)
            let h = Double(i + 1) * tierH
            let zCenter = startZ - Double(i) * tierD - tierD * 0.5
            let depth = tierD * Double(tiers - i)
            let wName = makeUniqueName(base: String(format: "%@_Wall_%02d", prefix, i + 1), in: snapshot)
            let wallObj = SceneObject(
                id: ObjectID(),
                name: wName,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(0, h * 0.5, zCenter - (depth - tierD) * 0.5), scale: SIMD3(w, h, depth)),
                kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [wallMatID]))
            )
            cmds.append(.addObject(object: wallObj, mesh: i == 0 ? unitCube : nil, meshName: i == 0 ? "TerraceUnitCube" : nil))
            let gName = makeUniqueName(base: String(format: "%@_Grass_%02d", prefix, i + 1), in: snapshot)
            let grassObj = SceneObject(
                id: ObjectID(),
                name: gName,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(0, h + 0.04, zCenter - (depth - tierD) * 0.5), scale: SIMD3(w - 0.3, 0.08, depth - 0.2)),
                kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [grassMatID]))
            )
            cmds.append(.addObject(object: grassObj, mesh: nil, meshName: nil))
            createdNames.append(.string(wName))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Terrace Steps"), label: "Create Terrace Steps")
        return .json(.object([
            "tiers": .int(Int64(tiers)),
            "topElevation": .double(Double(tiers) * tierH),
            "createdWalls": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneInspectMaterialUsage() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var refCounts: [MaterialID: Int] = [:]
        for obj in snapshot.objects.values {
            if case .mesh(let m) = obj.kind {
                for slot in m.materialSlots {
                    if let mid = slot { refCounts[mid, default: 0] += 1 }
                }
            }
        }
        var items: [JSONValue] = []
        var unusedNames: [JSONValue] = []
        for mat in snapshot.materials.values.sorted(by: { $0.name < $1.name }) {
            let count = refCounts[mat.id] ?? 0
            if count == 0 { unusedNames.append(.string(mat.name)) }
            let isEmissive = (mat.emissiveFactor.x + mat.emissiveFactor.y + mat.emissiveFactor.z) > 1e-4
            items.append(.object([
                "name": .string(mat.name),
                "referenceCount": .int(Int64(count)),
                "surfacePattern": .string(mat.surfacePattern.rawValue),
                "isEmissive": .bool(isEmissive)
            ]))
        }
        return .json(.object([
            "totalMaterials": .int(Int64(snapshot.materials.count)),
            "unusedMaterialCount": .int(Int64(unusedNames.count)),
            "unusedMaterials": .array(unusedNames),
            "materials": .array(items)
        ]))
    }

    // MARK: - V7.7 Petra Nabataean Wonders, Caravan Tent, Orphan Material Purger & Siq Canyon Builder (228 Native MCP Tools!)

    private func handleObjectAddPetraTreasury(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 11.4
        let height = args["height"]?.doubleValue ?? 11.8
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let trimMat: MaterialID? = try args["trimMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let portMat: MaterialID? = try args["portalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try DesertWondersGenerators.petraTreasuryFacade(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "PetraTreasury", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, trimMat, portMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Petra Treasury")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddCaravanTent(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 4.6
        let height = args["height"]?.doubleValue ?? 3.2
        let fabMat: MaterialID? = try args["fabricMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let poleMat: MaterialID? = try args["poleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lanMat: MaterialID? = try args["lanternMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try DesertWondersGenerators.desertCaravanTent(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "DesertCaravanTent", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [fabMat, poleMat, lanMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Desert Caravan Tent")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleScenePurgeUnusedMaterials() async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var used = Set<MaterialID>()
        for obj in snapshot.objects.values {
            if case .mesh(let m) = obj.kind {
                for slot in m.materialSlots {
                    if let mid = slot { used.insert(mid) }
                }
            }
        }
        var cmds: [DocumentCommand] = []
        var purgedNames: [JSONValue] = []
        for mat in snapshot.materials.values.sorted(by: { $0.name < $1.name }) {
            if !used.contains(mat.id) {
                cmds.append(.deleteMaterial(materialID: mat.id))
                purgedNames.append(.string(mat.name))
            }
        }
        if cmds.isEmpty {
            return .json(.object([
                "purgedCount": .int(0),
                "purgedMaterials": .array([]),
                "revision": .int(Int64(snapshot.revision))
            ]))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Purge Unused Materials"), label: "Purge Unused Materials")
        return .json(.object([
            "purgedCount": .int(Int64(purgedNames.count)),
            "purgedMaterials": .array(purgedNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateCanyonCorridor(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let corridorW = max(6.0, min(40.0, args["corridorWidth"]?.doubleValue ?? 14.0))
        let length = max(14.0, min(100.0, args["length"]?.doubleValue ?? 36.0))
        let wallH = max(6.0, min(40.0, args["wallHeight"]?.doubleValue ?? 16.0))

        var cmds: [DocumentCommand] = []
        let cliffMatID: MaterialID
        if let cm = args["cliffMaterial"]?.stringValue {
            cliffMatID = try resolveMaterial(cm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "SiqRoseSandstoneCliff")
            m.baseColorFactor = SIMD4<Double>(0.78, 0.44, 0.30, 1.0)
            m.roughnessFactor = 0.80
            m.surfacePattern = .sandstoneCarving
            m.patternScale = 0.45
            cmds.append(.createMaterial(material: m))
            cliffMatID = m.id
        }
        let sandMatID: MaterialID
        if let sm = args["sandMaterial"]?.stringValue {
            sandMatID = try resolveMaterial(sm, in: snapshot).id
        } else {
            var m = MaterialResource(name: "SiqDesertSandRipples")
            m.baseColorFactor = SIMD4<Double>(0.88, 0.62, 0.34, 1.0)
            m.roughnessFactor = 0.76
            m.surfacePattern = .desertSandRipples
            m.patternScale = 0.55
            cmds.append(.createMaterial(material: m))
            sandMatID = m.id
        }

        let sandPlane = MeshHandle.plane(width: corridorW + 50.0, depth: length + 50.0)
        let sandObj = SceneObject(id: ObjectID(), name: makeUniqueName(base: "CanyonSandFloor", in: snapshot), collectionID: snapshot.rootCollectionID, transform: Transform(translation: SIMD3(0, 0, -length * 0.2)), kind: .mesh(MeshObjectData(meshID: sandPlane.meshID, materialSlots: [sandMatID])))
        cmds.append(.addObject(object: sandObj, mesh: sandPlane, meshName: "CanyonSandFloorMesh"))

        // Stepped organic canyon cliff buttresses along both sides of the gorge
        let unitCube = MeshHandle.cube(size: SIMD3<Double>(repeating: 1.0))
        var firstWall = true
        for i in 0..<5 {
            let z = 6.0 - Double(i) * (length / 5.0)
            let hVar = wallH * (0.85 + 0.12 * sin(Double(i) * 1.9))
            let xIn = corridorW * 0.5 + 3.8 + 0.9 * cos(Double(i) * 2.1)
            for side in [-1.0, 1.0] {
                let wName = makeUniqueName(base: "SiqCliff_\(side < 0 ? "L" : "R")\(i+1)", in: snapshot)
                let obj = SceneObject(
                    id: ObjectID(),
                    name: wName,
                    collectionID: snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(side * xIn, hVar * 0.5, z), scale: SIMD3(8.5, hVar, length / 4.2)),
                    kind: .mesh(MeshObjectData(meshID: unitCube.meshID, materialSlots: [cliffMatID]))
                )
                cmds.append(.addObject(object: obj, mesh: firstWall ? unitCube : nil, meshName: firstWall ? "SiqCliffUnitCube" : nil))
                firstWall = false
            }
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Canyon Corridor"), label: "Create Canyon Corridor")
        return .json(.object([
            "corridorWidth": .double(corridorW),
            "length": .double(length),
            "wallHeight": .double(wallH),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.8 Kyoto Zen Garden Teahouse, Sakura Tree, Stepping-Stone Path & Global Light Scaler (232 Native MCP Tools!)

    private func handleObjectAddJapaneseTeahouse(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 6.2
        let height = args["height"]?.doubleValue ?? 4.6
        let timMat: MaterialID? = try args["timberMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofMat: MaterialID? = try args["roofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let shojiMat: MaterialID? = try args["shojiMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try JapaneseGardenGenerators.japaneseTeaHouse(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "JapaneseTeaHouse", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [timMat, roofMat, shojiMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Japanese Teahouse")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddSakuraTree(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 4.8
        let barkMat: MaterialID? = try args["barkMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let blosMat: MaterialID? = try args["blossomMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accMat: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try JapaneseGardenGenerators.sakuraCherryTree(height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SakuraCherryTree", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [barkMat, blosMat, accMat]))
        )
        let (updated, _, _) = try await host.applyCommand(.addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"), label: "Add Sakura Cherry Tree")
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "name": .string(uniqueName),
            "faceCount": .int(Int64(mesh.faceCount)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateSteppingStonePath(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let start = args["start"]?.vec3Value ?? SIMD3<Double>(0, 0.05, 6.0)
        let end = args["end"]?.vec3Value ?? SIMD3<Double>(0, 0.05, -6.0)
        let count = max(3, min(32, Int(args["count"]?.intValue ?? 9)))
        let amp = args["curveAmplitude"]?.doubleValue ?? 1.1
        let radius = max(0.15, min(2.0, args["stoneRadius"]?.doubleValue ?? 0.48))
        let prefix = args["namePrefix"]?.stringValue ?? "SteppingStone"

        var cmds: [DocumentCommand] = []
        let stoneMatID: MaterialID
        if let mName = args["material"]?.stringValue {
            stoneMatID = try resolveMaterial(mName, in: snapshot).id
        } else {
            var m = MaterialResource(name: "ZenSteppingGranite")
            m.baseColorFactor = SIMD4<Double>(0.42, 0.43, 0.41, 1.0)
            m.roughnessFactor = 0.64
            m.surfacePattern = .terrazzo
            m.patternScale = 1.6
            cmds.append(.createMaterial(material: m))
            stoneMatID = m.id
        }

        let dir = end - start
        let horizLen = max(1e-4, hypot(dir.x, dir.z))
        let perp = SIMD3<Double>(-dir.z / horizLen, 0, dir.x / horizLen)
        let stoneCyl = MeshHandle.cylinder(radius: radius, height: 0.14, segments: 9)
        var createdNames: [JSONValue] = []
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            let sway = sin(t * .pi * 2.0) * amp
            let pos = start + dir * t + perp * sway
            let sx = 0.88 + 0.28 * sin(Double(i) * 2.3 + 0.7)
            let sz = 0.84 + 0.26 * cos(Double(i) * 1.9 + 1.1)
            let yaw = Double(i) * 0.65
            let name = makeUniqueName(base: String(format: "%@_%02d", prefix, i + 1), in: snapshot)
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(
                    translation: pos,
                    rotation: Quatd(xyzw: SIMD4<Double>(0, sin(yaw * 0.5), 0, cos(yaw * 0.5))),
                    scale: SIMD3(sx, 1.0, sz)
                ),
                kind: .mesh(MeshObjectData(meshID: stoneCyl.meshID, materialSlots: [stoneMatID]))
            )
            cmds.append(.addObject(object: obj, mesh: i == 0 ? stoneCyl : nil, meshName: i == 0 ? "SteppingStoneCylMesh" : nil))
            createdNames.append(.string(name))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Stepping Stone Path"), label: "Create Stepping Stone Path")
        return .json(.object([
            "stoneCount": .int(Int64(count)),
            "createdStones": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneSetAllLightsIntensityScale(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        guard let mult = args["multiplier"]?.doubleValue, mult > 0.01, mult <= 20.0 else {
            throw MCPToolError(code: "INVALID_MULTIPLIER", message: "multiplier must be between 0.01 and 20.0.")
        }
        var cmds: [DocumentCommand] = []
        var updatedLights: [JSONValue] = []
        for obj in snapshot.objects.values.sorted(by: { $0.name < $1.name }) {
            if case .light(var ld) = obj.kind {
                ld.intensity = max(0.01, ld.intensity * mult)
                cmds.append(.updateLight(objectID: obj.id, light: ld))
                updatedLights.append(.string(obj.name))
            }
        }
        if cmds.isEmpty {
            return .json(.object([
                "multiplier": .double(mult),
                "updatedCount": .int(0),
                "updatedLights": .array([]),
                "revision": .int(Int64(snapshot.revision))
            ]))
        }
        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Scale All Lights Intensity"), label: "Scale All Lights Intensity")
        return .json(.object([
            "multiplier": .double(mult),
            "updatedCount": .int(Int64(updatedLights.count)),
            "updatedLights": .array(updatedLights),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    // MARK: - V7.9 Bavarian Alpine Fairytale Castle, Snowy Pine, Forest & Camera Storyboard Tools

    private func handleObjectAddFairytaleCastle(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let scaleFactor = args["scaleFactor"]?.doubleValue ?? 1.0
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let roofMat: MaterialID? = try args["slateRoofMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let winMat: MaterialID? = try args["windowGlowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AlpineFairytaleGenerators.fairytaleCastleSpire(scale: scaleFactor)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "FairytaleCastle", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, roofMat, goldMat, winMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Fairytale Castle"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddSnowyPine(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 5.5
        let tiers = Int(args["tiers"]?.intValue ?? 6)
        let barkMat: MaterialID? = try args["barkMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let foliageMat: MaterialID? = try args["foliageMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let snowMat: MaterialID? = try args["snowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try AlpineFairytaleGenerators.snowyPineTree(height: height, tiers: tiers)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "SnowyPine", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [barkMat, foliageMat, snowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Snowy Pine"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreatePineForest(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let center = args["center"]?.vec3Value ?? .zero
        let count = max(3, min(64, Int(args["count"]?.intValue ?? 18)))
        let innerR = max(0.5, args["innerRadius"]?.doubleValue ?? 8.0)
        let outerR = max(innerR + 1.5, args["outerRadius"]?.doubleValue ?? 24.0)
        let minH = max(1.8, args["minHeight"]?.doubleValue ?? 3.8)
        let maxH = max(minH, args["maxHeight"]?.doubleValue ?? 7.6)
        let seed = UInt64(max(1, args["seed"]?.intValue ?? 79))
        let prefix = args["namePrefix"]?.stringValue ?? "AlpinePine"

        var cmds: [DocumentCommand] = []
        let barkID: MaterialID
        if let m = args["barkMaterial"]?.stringValue {
            barkID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "AlpinePineBark")
            mat.baseColorFactor = SIMD4(0.18, 0.11, 0.07, 1.0)
            mat.roughnessFactor = 0.86
            mat.surfacePattern = .woodGrain
            mat.patternScale = 2.4
            cmds.append(.createMaterial(material: mat))
            barkID = mat.id
        }
        let foliageID: MaterialID
        if let m = args["foliageMaterial"]?.stringValue {
            foliageID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "AlpinePineNeedles")
            mat.baseColorFactor = SIMD4(0.055, 0.16, 0.095, 1.0)
            mat.roughnessFactor = 0.74
            mat.surfacePattern = .emeraldMoss
            mat.patternScale = 3.2
            cmds.append(.createMaterial(material: mat))
            foliageID = mat.id
        }
        let snowID: MaterialID
        if let m = args["snowMaterial"]?.stringValue {
            snowID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "AlpinePineSnowCap")
            mat.baseColorFactor = SIMD4(0.95, 0.97, 1.0, 1.0)
            mat.roughnessFactor = 0.42
            mat.surfacePattern = .frostedSnowSparkle
            mat.patternScale = 2.0
            cmds.append(.createMaterial(material: mat))
            snowID = mat.id
        }

        // Single shared base conifer mesh instanced at varied heights & yaws for blazing GPU BVH efficiency!
        let baseH = 5.0
        let pineMesh = try AlpineFairytaleGenerators.snowyPineTree(height: baseH, tiers: 6)
        var rngState = seed &* 6364136223846793005 &+ 1442695040888963407
        func nextUnit() -> Double {
            rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
            return Double((rngState >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }

        var createdNames: [JSONValue] = []
        let goldenAngle = 2.39996322972865332
        for i in 0..<count {
            let frac = (Double(i) + 0.5) / Double(count)
            let ang = Double(i) * goldenAngle + (nextUnit() - 0.5) * 0.42
            let rad = innerR + (outerR - innerR) * sqrt(frac)
            let px = center.x + cos(ang) * rad
            let pz = center.z + sin(ang) * rad
            let targetH = minH + (maxH - minH) * nextUnit()
            let scaleY = targetH / baseH
            let scaleXZ = scaleY * (0.86 + 0.28 * nextUnit())
            let yaw = nextUnit() * 2.0 * .pi
            let name = makeUniqueName(base: String(format: "%@_%02d", prefix, i + 1), in: snapshot)
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(
                    translation: SIMD3(px, center.y, pz),
                    rotation: Quatd(xyzw: SIMD4<Double>(0, sin(yaw * 0.5), 0, cos(yaw * 0.5))),
                    scale: SIMD3(scaleXZ, scaleY, scaleXZ)
                ),
                kind: .mesh(MeshObjectData(meshID: pineMesh.meshID, materialSlots: [barkID, foliageID, snowID]))
            )
            cmds.append(.addObject(object: obj, mesh: i == 0 ? pineMesh : nil, meshName: i == 0 ? "AlpinePineSharedMesh" : nil))
            createdNames.append(.string(name))
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Alpine Pine Forest"), label: "Create Alpine Pine Forest")
        return .json(.object([
            "treeCount": .int(Int64(count)),
            "sharedMeshID": .string(pineMesh.meshID.uuidString),
            "createdTrees": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneExportCameraPresetsJSON(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let activeCamID = snapshot.renderSettings.activeCameraID
        var camEntries: [JSONValue] = []
        var jsonObjects: [[String: Any]] = []

        for obj in snapshot.objects.values.sorted(by: { $0.name < $1.name }) {
            guard case .camera(let cam) = obj.kind else { continue }
            let isActive = (obj.id == activeCamID)
            let pos = obj.transform.translation
            let q = obj.transform.rotation.xyzw
            let projectionKind: String
            let focalLengthMM: Double
            let orthoWidth: Double
            switch cam.projection {
            case .perspective(let fl):
                projectionKind = "perspective"
                focalLengthMM = fl
                orthoWidth = 0.0
            case .orthographic(let w):
                projectionKind = "orthographic"
                focalLengthMM = 0.0
                orthoWidth = w
            }
            camEntries.append(.object([
                "objectID": .string(obj.id.uuidString),
                "name": .string(obj.name),
                "isActive": .bool(isActive),
                "translation": .array([.double(pos.x), .double(pos.y), .double(pos.z)]),
                "rotationXYZW": .array([.double(q.x), .double(q.y), .double(q.z), .double(q.w)]),
                "projection": .string(projectionKind),
                "focalLengthMM": .double(focalLengthMM),
                "orthographicWidth": .double(orthoWidth),
                "nearClip": .double(cam.nearClip),
                "farClip": .double(cam.farClip),
                "showSafeFrame": .bool(cam.showSafeFrame)
            ]))
            jsonObjects.append([
                "objectID": obj.id.uuidString,
                "name": obj.name,
                "isActive": isActive,
                "translation": [pos.x, pos.y, pos.z],
                "rotationXYZW": [q.x, q.y, q.z, q.w],
                "projection": projectionKind,
                "focalLengthMM": focalLengthMM,
                "orthographicWidth": orthoWidth,
                "nearClip": cam.nearClip,
                "farClip": cam.farClip,
                "showSafeFrame": cam.showSafeFrame
            ])
        }

        var writtenPath: String? = nil
        if let outPath = args["outputPath"]?.stringValue, !outPath.isEmpty {
            let url = URL(fileURLWithPath: outPath)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let manifest: [String: Any] = [
                "sceneName": snapshot.name,
                "cameraCount": jsonObjects.count,
                "cameras": jsonObjects
            ]
            let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url, options: .atomic)
            writtenPath = url.path
        }

        return .json(.object([
            "sceneName": .string(snapshot.name),
            "cameraCount": .int(Int64(camEntries.count)),
            "outputPath": writtenPath.map { .string($0) } ?? .null,
            "cameras": .array(camEntries)
        ]))
    }

    // MARK: - V8.0 GRAND MILESTONE Tools (240 Native MCP Tools · 60 3D Shaders · 18 HDRI Domes!)

    private func handleObjectAddColosseumArena(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let radius = args["radius"]?.doubleValue ?? 8.5
        let tiers = Int(args["tiers"]?.intValue ?? 3)
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let bronzeMat: MaterialID? = try args["bronzeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let flameMat: MaterialID? = try args["flameMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandV8WondersGenerators.grandColosseumArena(radius: radius, tiers: tiers)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "ColosseumArena", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, bronzeMat, flameMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Roman Colosseum Arena"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddFloatingCitadel(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let scaleFactor = args["scaleFactor"]?.doubleValue ?? 1.0
        let rockMat: MaterialID? = try args["rockMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let marbleMat: MaterialID? = try args["marbleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let crystalMat: MaterialID? = try args["crystalMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try GrandV8WondersGenerators.floatingCrystalCitadel(scale: scaleFactor)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "FloatingCrystalCitadel", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [rockMat, marbleMat, crystalMat, goldMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Floating Crystal Citadel"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateFloatingIslands(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let center = args["center"]?.vec3Value ?? SIMD3<Double>(0, 6.0, -12.0)
        let count = max(3, min(32, Int(args["count"]?.intValue ?? 9)))
        let innerR = max(2.0, args["innerRadius"]?.doubleValue ?? 9.0)
        let outerR = max(innerR + 2.0, args["outerRadius"]?.doubleValue ?? 24.0)
        let minElev = args["minElevation"]?.doubleValue ?? -2.5
        let maxElev = max(minElev, args["maxElevation"]?.doubleValue ?? 5.5)
        let seed = UInt64(max(1, args["seed"]?.intValue ?? 80))
        let prefix = args["namePrefix"]?.stringValue ?? "SkyIsland"

        var cmds: [DocumentCommand] = []
        let rockID: MaterialID
        if let m = args["rockMaterial"]?.stringValue {
            rockID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "SkyIslandBasalt")
            mat.baseColorFactor = SIMD4(0.24, 0.28, 0.34, 1.0)
            mat.roughnessFactor = 0.78
            mat.surfacePattern = .incaPolygonalStone
            mat.patternScale = 1.2
            cmds.append(.createMaterial(material: mat))
            rockID = mat.id
        }
        let crystalID: MaterialID
        if let m = args["crystalMaterial"]?.stringValue {
            crystalID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "SkyIslandNebulaCrystal")
            mat.baseColorFactor = SIMD4(0.32, 0.78, 1.0, 1.0)
            mat.roughnessFactor = 0.14
            mat.surfacePattern = .galaxyNebulaCrystal
            mat.patternScale = 1.4
            cmds.append(.createMaterial(material: mat))
            crystalID = mat.id
        }

        let islandMesh = try GrandV8WondersGenerators.floatingSkyIslandRock(radius: 2.2, depth: 3.1)
        var rng = seed &* 6364136223846793005 &+ 1442695040888963407
        func nextUnit() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }

        var createdNames: [JSONValue] = []
        let goldenAngle = 2.39996322972865332
        for i in 0..<count {
            let frac = (Double(i) + 0.5) / Double(count)
            let ang = Double(i) * goldenAngle + (nextUnit() - 0.5) * 0.40
            let rad = innerR + (outerR - innerR) * sqrt(frac)
            let px = center.x + cos(ang) * rad
            let pz = center.z + sin(ang) * rad
            let py = center.y + minElev + (maxElev - minElev) * nextUnit()
            let sXZ = 0.65 + 0.85 * nextUnit()
            let sY = sXZ * (0.85 + 0.35 * nextUnit())
            let yaw = nextUnit() * 2.0 * .pi
            let name = makeUniqueName(base: String(format: "%@_%02d", prefix, i + 1), in: snapshot)
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(
                    translation: SIMD3(px, py, pz),
                    rotation: Quatd(xyzw: SIMD4<Double>(0, sin(yaw * 0.5), 0, cos(yaw * 0.5))),
                    scale: SIMD3(sXZ, sY, sXZ)
                ),
                kind: .mesh(MeshObjectData(meshID: islandMesh.meshID, materialSlots: [rockID, crystalID]))
            )
            cmds.append(.addObject(object: obj, mesh: i == 0 ? islandMesh : nil, meshName: i == 0 ? "SkyIslandSharedMesh" : nil))
            createdNames.append(.string(name))
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Floating Sky Islands"), label: "Create Floating Sky Islands")
        return .json(.object([
            "islandCount": .int(Int64(count)),
            "sharedMeshID": .string(islandMesh.meshID.uuidString),
            "createdIslands": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneV8MilestoneReport() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let shaderCount = ProceduralSurfacePattern.allCases.filter { $0 != .none }.count
        let hdriCount = EnvironmentPreset.allCases.count
        let meshCount = snapshot.objects.values.filter { if case .mesh = $0.kind { return true }; return false }.count
        let lightCount = snapshot.objects.values.filter { if case .light = $0.kind { return true }; return false }.count
        let cameraCount = snapshot.objects.values.filter { if case .camera = $0.kind { return true }; return false }.count
        let selfIlluminatedShaders: [JSONValue] = [
            .string("obsidianLava"), .string("bioluminescentCircuit"), .string("bioluminescentRunes"),
            .string("bioluminescentCoral"), .string("celestialStarfield"), .string("crystalWaterCaustics"),
            .string("neonRainStreaks"), .string("auroraPlasmaCore"), .string("shojiPaperLattice"),
            .string("galaxyNebulaCrystal")
        ]
        return .json(.object([
            "milestone": .string("MacPoly V8.0 Grand Milestone"),
            "nativeMCPToolCount": .int(Int64(MCPToolRegistry.allSchemas.count)),
            "builtIn3DShaderCount": .int(Int64(shaderCount)),
            "selfIlluminatedShaderCount": .int(Int64(selfIlluminatedShaders.count)),
            "selfIlluminatedShaders": .array(selfIlluminatedShaders),
            "proceduralHDRIDomeCount": .int(Int64(hdriCount)),
            "sceneName": .string(snapshot.name),
            "meshObjectCount": .int(Int64(meshCount)),
            "lightCount": .int(Int64(lightCount)),
            "cameraCount": .int(Int64(cameraCount)),
            "materialCount": .int(Int64(snapshot.materials.count)),
            "activeHDRIPreset": .string(snapshot.environment.preset.rawValue),
            "toneMapper": .string(snapshot.environment.postProcess.toneMapper.rawValue),
            "readyForPathTracing": .bool(meshCount > 0 && cameraCount > 0)
        ]))
    }

    // MARK: - V8.1 Triumphal Arch, Overwater Bungalow, Lagoon Resort Pier & Lighting Contrast QA

    private func handleObjectAddTriumphalArch(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 11.5
        let height = args["height"]?.doubleValue ?? 9.2
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let lanMat: MaterialID? = try args["lanternMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try TropicalClassicalGenerators.romanTriumphalArch(width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "TriumphalArch", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, goldMat, lanMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Roman Triumphal Arch"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddOverwaterBungalow(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 5.4
        let depth = args["depth"]?.doubleValue ?? 6.2
        let timberMat: MaterialID? = try args["timberMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let thatchMat: MaterialID? = try args["thatchMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try TropicalClassicalGenerators.polynesianOverwaterBungalow(width: width, depth: depth)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "OverwaterBungalow", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [timberMat, thatchMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Overwater Bungalow"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateLagoonResortPier(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let pairs = max(1, min(6, Int(args["pairs"]?.intValue ?? 3)))
        let spacingZ = max(6.0, args["spacingZ"]?.doubleValue ?? 8.8)
        let halfOffset = max(3.5, args["pierHalfOffset"]?.doubleValue ?? 5.6)
        let startZ = args["startZ"]?.doubleValue ?? 6.0

        var cmds: [DocumentCommand] = []
        let timberID: MaterialID
        if let m = args["timberMaterial"]?.stringValue {
            timberID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "LagoonTeakTimber")
            mat.baseColorFactor = SIMD4(0.56, 0.36, 0.20, 1.0)
            mat.roughnessFactor = 0.68
            mat.surfacePattern = .stainedOakPlanks
            mat.patternScale = 1.6
            cmds.append(.createMaterial(material: mat))
            timberID = mat.id
        }
        let thatchID: MaterialID
        if let m = args["thatchMaterial"]?.stringValue {
            thatchID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "PolynesianPalmThatch")
            mat.baseColorFactor = SIMD4(0.76, 0.62, 0.38, 1.0)
            mat.roughnessFactor = 0.86
            mat.surfacePattern = .wovenRattan
            mat.patternScale = 1.8
            cmds.append(.createMaterial(material: mat))
            thatchID = mat.id
        }
        let glowID: MaterialID
        if let m = args["glowMaterial"]?.stringValue {
            glowID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "BungalowWarmInterior")
            mat.baseColorFactor = SIMD4(1.0, 0.86, 0.56, 1.0)
            mat.roughnessFactor = 0.16
            mat.emissiveFactor = SIMD3(2.8, 1.9, 0.8)
            cmds.append(.createMaterial(material: mat))
            glowID = mat.id
        }

        // Central timber boardwalk pier deck
        let pierLen = Double(pairs) * spacingZ + 4.0
        let pierCenterZ = startZ - pierLen * 0.5
        let deckMesh = MeshHandle.cube(size: SIMD3<Double>(1.0, 1.0, 1.0))
        let deckObj = SceneObject(
            id: ObjectID(),
            name: makeUniqueName(base: "LagoonBoardwalkDeck", in: snapshot),
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3(0, 1.28, pierCenterZ), scale: SIMD3(2.4, 0.18, pierLen)),
            kind: .mesh(MeshObjectData(meshID: deckMesh.meshID, materialSlots: [timberID]))
        )
        cmds.append(.addObject(object: deckObj, mesh: deckMesh, meshName: "LagoonBoardwalkMesh"))

        // Instanced overwater bungalows flanking left & right facing outward over the turquoise coral lagoon!
        let villaMesh = try TropicalClassicalGenerators.polynesianOverwaterBungalow(width: 5.2, depth: 5.8)
        var createdNames: [JSONValue] = [ .string(deckObj.name) ]
        var meshAdded = false
        for i in 0..<pairs {
            let pz = startZ - 3.0 - Double(i) * spacingZ
            for (sideTag, sx, yawDeg) in [("L", -halfOffset, -78.0), ("R", halfOffset, 78.0)] {
                let yaw = yawDeg * .pi / 180.0
                let vName = makeUniqueName(base: "OverwaterVilla_\(i + 1)\(sideTag)", in: snapshot)
                let vObj = SceneObject(
                    id: ObjectID(),
                    name: vName,
                    collectionID: snapshot.rootCollectionID,
                    transform: Transform(
                        translation: SIMD3(sx, 0.0, pz),
                        rotation: Quatd(xyzw: SIMD4<Double>(0, sin(yaw * 0.5), 0, cos(yaw * 0.5)))
                    ),
                    kind: .mesh(MeshObjectData(meshID: villaMesh.meshID, materialSlots: [timberID, thatchID, glowID]))
                )
                cmds.append(.addObject(object: vObj, mesh: meshAdded ? nil : villaMesh, meshName: meshAdded ? nil : "OverwaterVillaSharedMesh"))
                meshAdded = true
                createdNames.append(.string(vName))
            }
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Lagoon Resort Pier"), label: "Create Lagoon Resort Pier")
        return .json(.object([
            "pairCount": .int(Int64(pairs)),
            "villaCount": .int(Int64(pairs * 2)),
            "createdObjects": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneAnalyzeLightingContrast() async -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        var directionalCount = 0
        var shadowCasters = 0
        var totalLightIntensity = 0.0
        var maxLightIntensity = 0.0
        for obj in snapshot.objects.values {
            if case .light(let ld) = obj.kind {
                if ld.kind == .directional { directionalCount += 1 }
                if ld.castsShadows { shadowCasters += 1 }
                totalLightIntensity += ld.intensity
                maxLightIntensity = max(maxLightIntensity, ld.intensity)
            }
        }
        let emissiveMatCount = snapshot.materials.values.filter {
            ($0.emissiveFactor.x + $0.emissiveFactor.y + $0.emissiveFactor.z) > 0.05 ||
            [.obsidianLava, .bioluminescentCircuit, .bioluminescentRunes, .bioluminescentCoral, .celestialStarfield, .crystalWaterCaustics, .neonRainStreaks, .auroraPlasmaCore, .shojiPaperLattice, .galaxyNebulaCrystal, .bioluminescentMycelium, .bioluminescentJellyfish].contains($0.surfacePattern)
        }.count
        let ambient = max(0.01, snapshot.environment.ambientIntensity)
        let contrastRatio = maxLightIntensity / ambient
        var recommendations: [JSONValue] = []
        if shadowCasters == 0 {
            recommendations.append(.string("Add at least one shadow-casting directional or area key light for crisp spatial grounding."))
        }
        if contrastRatio < 3.0 && maxLightIntensity > 0 {
            recommendations.append(.string("Scene lighting is fairly flat (key/ambient ratio < 3:1); consider lowering ambientIntensity or boosting key light."))
        }
        if snapshot.environment.postProcess.toneMapper == .aces {
            recommendations.append(.string("Tip: Try toneMapper 'agx' for smoother highlight desaturation on bright emissives and skies."))
        }
        if recommendations.isEmpty {
            recommendations.append(.string("Lighting contrast, shadow key, and cinema tone mapping look well balanced!"))
        }
        return .json(.object([
            "directionalLightCount": .int(Int64(directionalCount)),
            "shadowCastingLightCount": .int(Int64(shadowCasters)),
            "emissiveMaterialCount": .int(Int64(emissiveMatCount)),
            "totalLightIntensity": .double(totalLightIntensity),
            "ambientIntensity": .double(snapshot.environment.ambientIntensity),
            "keyToAmbientRatio": .double(contrastRatio),
            "exposureStops": .double(snapshot.environment.exposureStops),
            "hdriPreset": .string(snapshot.environment.preset.rawValue),
            "toneMapper": .string(snapshot.environment.postProcess.toneMapper.rawValue),
            "recommendations": .array(recommendations)
        ]))
    }

    // MARK: - V8.3 Handlers (248 Native MCP Tools!)

    private func handleObjectAddOrientalPalace(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 14.0
        let depth = args["depth"]?.doubleValue ?? 9.5
        let height = args["height"]?.doubleValue ?? 12.5
        let masonryMat: MaterialID? = try args["masonryMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let domeMat: MaterialID? = try args["domeMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try SilkRoadFantasyGenerators.orientalPalace(width: width, depth: depth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "OrientalPalace", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [masonryMat, domeMat, goldMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Oriental Palace"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddFantasyMushroomTree(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let height = args["height"]?.doubleValue ?? 5.4
        let capRadius = args["capRadius"]?.doubleValue ?? 2.4
        let stalkMat: MaterialID? = try args["stalkMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let capMat: MaterialID? = try args["capMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try SilkRoadFantasyGenerators.fantasyMushroomTree(height: height, capRadius: capRadius)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "BiolumMushroomTree", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stalkMat, capMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Bioluminescent Mushroom Tree"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateLanternGarland(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let start = args["start"]?.vec3Value, let end = args["end"]?.vec3Value else {
            throw MCPToolError(
                code: "MISSING_ARGUMENT",
                message: "'start' and 'end' 3D anchor vectors are required.",
                suggestedAction: "Pass start: [x,y,z] and end: [x,y,z]."
            )
        }
        let snapshot = await host.readSnapshot()
        let prefix = args["namePrefix"]?.stringValue ?? "LanternGarland"
        let count = max(2, min(24, Int(args["lanternCount"]?.intValue ?? 9)))
        let sag = max(0.0, min(6.0, args["sag"]?.doubleValue ?? 1.1))
        let radius = max(0.06, min(0.6, args["lanternRadius"]?.doubleValue ?? 0.18))
        let addLights = args["addPointLights"]?.boolValue ?? true

        var cmds: [DocumentCommand] = []
        let lanternMatID: MaterialID
        if let matName = args["lanternMaterial"]?.stringValue {
            lanternMatID = try resolveMaterial(matName, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "\(prefix)WarmGlow")
            mat.baseColorFactor = SIMD4(1.0, 0.84, 0.44, 1.0)
            mat.roughnessFactor = 0.18
            mat.emissiveFactor = SIMD3(5.2, 3.2, 1.1)
            cmds.append(.createMaterial(material: mat))
            lanternMatID = mat.id
        }

        let lanternMesh = MeshHandle.uvSphere(radius: radius, segments: 12, rings: 8)
        var createdNames: [JSONValue] = []
        var meshAdded = false
        for i in 0..<count {
            let t = Double(i + 1) / Double(count + 1)
            let parabolicSag = 4.0 * t * (1.0 - t) * sag
            let pos = start + (end - start) * t - SIMD3<Double>(0, parabolicSag, 0)
            let name = makeUniqueName(base: "\(prefix)_\(i + 1)", in: snapshot)
            let obj = SceneObject(
                id: ObjectID(),
                name: name,
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: pos, scale: SIMD3(1.0, 1.25, 1.0)),
                kind: .mesh(MeshObjectData(meshID: lanternMesh.meshID, materialSlots: [lanternMatID]))
            )
            cmds.append(.addObject(object: obj, mesh: meshAdded ? nil : lanternMesh, meshName: meshAdded ? nil : "\(prefix)LanternMesh"))
            meshAdded = true
            createdNames.append(.string(name))

            if addLights && (i == count / 3 || i == (count * 2) / 3) {
                let lightName = makeUniqueName(base: "\(prefix)Light_\(i + 1)", in: snapshot)
                let lightObj = SceneObject(
                    id: ObjectID(),
                    name: lightName,
                    collectionID: snapshot.rootCollectionID,
                    transform: Transform(translation: pos - SIMD3(0, radius * 1.4, 0)),
                    kind: .light(LightData(kind: .point, color: SIMD3(1.0, 0.78, 0.42), intensity: 4.5, range: 12.0, castsShadows: false))
                )
                cmds.append(.addObject(object: lightObj, mesh: nil, meshName: nil))
                createdNames.append(.string(lightName))
            }
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Lantern Garland"), label: "Create Lantern Garland")
        return .json(.object([
            "lanternCount": .int(Int64(count)),
            "createdObjects": .array(createdNames),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneExportTurntableFramesManifest(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let rawPath = args["path"]?.stringValue, !rawPath.isEmpty else {
            throw MCPToolError(
                code: "MISSING_ARGUMENT",
                message: "'path' is required.",
                suggestedAction: "Provide an output .json file path."
            )
        }
        let snapshot = await host.readSnapshot()
        let frameCount = max(4, min(72, Int(args["frameCount"]?.intValue ?? 24)))
        let elevDeg = max(5.0, min(70.0, args["elevationDegrees"]?.doubleValue ?? 22.0))
        let elevRad = elevDeg * .pi / 180.0

        // Compute world scene bounds across all visible mesh objects
        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        var hasMesh = false
        for obj in snapshot.objects.values where obj.viewportVisible {
            if case .mesh(let md) = obj.kind, let mesh = snapshot.meshes[md.meshID] {
                let b = mesh.bounds
                let corners: [SIMD3<Double>] = [
                    SIMD3(b.min.x, b.min.y, b.min.z), SIMD3(b.max.x, b.min.y, b.min.z),
                    SIMD3(b.min.x, b.max.y, b.min.z), SIMD3(b.max.x, b.max.y, b.min.z),
                    SIMD3(b.min.x, b.min.y, b.max.z), SIMD3(b.max.x, b.min.y, b.max.z),
                    SIMD3(b.min.x, b.max.y, b.max.z), SIMD3(b.max.x, b.max.y, b.max.z)
                ]
                let m = obj.transform.matrix
                for c in corners {
                    let w4 = m * SIMD4<Double>(c.x, c.y, c.z, 1.0)
                    let w3 = SIMD3<Double>(w4.x, w4.y, w4.z)
                    minP = simd_min(minP, w3)
                    maxP = simd_max(maxP, w3)
                }
                hasMesh = true
            }
        }
        let center = hasMesh ? (minP + maxP) * 0.5 : SIMD3<Double>(0, 0.5, 0)
        let diag = hasMesh ? max(1.0, simd_length(maxP - minP)) : 4.0
        let radius = diag * 1.45

        var frames: [JSONValue] = []
        for idx in 0..<frameCount {
            let az = Double(idx) / Double(frameCount) * 2.0 * .pi
            let cx = center.x + cos(az) * cos(elevRad) * radius
            let cy = center.y + sin(elevRad) * radius
            let cz = center.z + sin(az) * cos(elevRad) * radius
            frames.append(.object([
                "frameIndex": .int(Int64(idx)),
                "azimuthDegrees": .double(Double(idx) / Double(frameCount) * 360.0),
                "elevationDegrees": .double(elevDeg),
                "position": .array([.double(cx), .double(cy), .double(cz)]),
                "target": .array([.double(center.x), .double(center.y), .double(center.z)])
            ]))
        }

        let manifest: JSONValue = .object([
            "schema": .string("macpoly.turntable.manifest.v1"),
            "frameCount": .int(Int64(frameCount)),
            "orbitRadius": .double(radius),
            "hdriPreset": .string(snapshot.environment.preset.rawValue),
            "toneMapper": .string(snapshot.environment.postProcess.toneMapper.rawValue),
            "frames": .array(frames)
        ])
        let outURL = URL(fileURLWithPath: rawPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(manifest)
        try data.write(to: outURL, options: .atomic)
        return .json(.object([
            "path": .string(outURL.path),
            "frameCount": .int(Int64(frameCount)),
            "orbitRadius": .double(radius),
            "bytes": .int(Int64(data.count))
        ]))
    }

    // MARK: - V8.4 250+ NATIVE MCP TOOLS GRAND MILESTONE Handlers (252 Tools!)

    private func handleObjectAddHimalayanStupa(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let baseWidth = args["baseWidth"]?.doubleValue ?? 9.5
        let height = args["height"]?.doubleValue ?? 11.8
        let masonryMat: MaterialID? = try args["masonryMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let goldMat: MaterialID? = try args["goldMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let accentMat: MaterialID? = try args["accentMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try HimalayanAlpineGenerators.himalayanStupa(baseWidth: baseWidth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "HimalayanStupa", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [masonryMat, goldMat, accentMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Himalayan Stupa"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddAlpineCableCar(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let length = args["length"]?.doubleValue ?? 3.6
        let width = args["width"]?.doubleValue ?? 2.4
        let height = args["height"]?.doubleValue ?? 2.5
        let hullMat: MaterialID? = try args["hullMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let steelMat: MaterialID? = try args["steelMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassMat: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try HimalayanAlpineGenerators.alpineCableCar(length: length, width: width, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "AlpineCableCar", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [hullMat, steelMat, glassMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Alpine Cable Car"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreatePrayerFlagCanopy(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let apex = args["apex"]?.vec3Value else {
            throw MCPToolError(
                code: "MISSING_ARGUMENT",
                message: "'apex' 3D vector [x, y, z] is required.",
                suggestedAction: "Pass apex: [x, y, z] at the top of the stupa or mast."
            )
        }
        let snapshot = await host.readSnapshot()
        let prefix = args["namePrefix"]?.stringValue ?? "PrayerFlags"
        let radius = max(3.0, min(28.0, args["radius"]?.doubleValue ?? 10.5))
        let anchorY = args["anchorY"]?.doubleValue ?? 1.8
        let strandCount = max(3, min(12, Int(args["strandCount"]?.intValue ?? 6)))
        let flagsPerStrand = max(4, min(18, Int(args["flagsPerStrand"]?.intValue ?? 10)))
        let sag = max(0.0, min(5.0, args["sag"]?.doubleValue ?? 1.2))

        // Authentic 5-element Tibetan prayer flag palette (Blue Sky, White Cloud, Red Fire, Green Water, Yellow Earth)
        let palette: [(String, SIMD4<Double>)] = [
            ("\(prefix)Blue",   SIMD4(0.10, 0.34, 0.86, 1.0)),
            ("\(prefix)White",  SIMD4(0.94, 0.95, 0.96, 1.0)),
            ("\(prefix)Red",    SIMD4(0.84, 0.14, 0.12, 1.0)),
            ("\(prefix)Green",  SIMD4(0.10, 0.62, 0.28, 1.0)),
            ("\(prefix)Yellow", SIMD4(0.95, 0.76, 0.10, 1.0))
        ]
        var cmds: [DocumentCommand] = []
        var matIDs: [MaterialID] = []
        for (mName, col) in palette {
            var mat = MaterialResource(name: mName)
            mat.baseColorFactor = col
            mat.roughnessFactor = 0.78
            mat.subsurfaceFactor = 0.28
            mat.doubleSided = true
            cmds.append(.createMaterial(material: mat))
            matIDs.append(mat.id)
        }

        let flagMesh = MeshHandle.cube(size: SIMD3<Double>(0.42, 0.34, 0.03))
        var meshAdded = false
        var totalFlags = 0
        for s in 0..<strandCount {
            let ang = Double(s) / Double(strandCount) * 2.0 * .pi + 0.28
            let endPt = SIMD3<Double>(apex.x + cos(ang) * radius, anchorY, apex.z + sin(ang) * radius)
            let yaw = -ang
            let rot = Quatd(xyzw: SIMD4<Double>(0, sin(yaw * 0.5), 0, cos(yaw * 0.5)))
            for f in 0..<flagsPerStrand {
                let t = Double(f + 1) / Double(flagsPerStrand + 1)
                let drop = 4.0 * t * (1.0 - t) * sag
                let pos = apex + (endPt - apex) * t - SIMD3<Double>(0, drop, 0)
                let matID = matIDs[(s + f) % matIDs.count]
                let fName = makeUniqueName(base: "\(prefix)_S\(s + 1)_F\(f + 1)", in: snapshot)
                let obj = SceneObject(
                    id: ObjectID(),
                    name: fName,
                    collectionID: snapshot.rootCollectionID,
                    transform: Transform(translation: pos, rotation: rot),
                    kind: .mesh(MeshObjectData(meshID: flagMesh.meshID, materialSlots: [matID]))
                )
                cmds.append(.addObject(object: obj, mesh: meshAdded ? nil : flagMesh, meshName: meshAdded ? nil : "\(prefix)ClothMesh"))
                meshAdded = true
                totalFlags += 1
            }
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Prayer Flag Canopy"), label: "Create Prayer Flag Canopy")
        return .json(.object([
            "strandCount": .int(Int64(strandCount)),
            "totalFlagCount": .int(Int64(totalFlags)),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneExportStudioPortfolioHTML(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let outputPath = args["outputPath"]?.stringValue, !outputPath.isEmpty else {
            throw MCPToolError(
                code: "MISSING_ARGUMENT",
                message: "'outputPath' is required.",
                suggestedAction: "Provide a destination .html file path."
            )
        }
        let snapshot = await host.readSnapshot()
        let title = args["title"]?.stringValue ?? snapshot.name
        let usdzFilename = args["usdzFilename"]?.stringValue
        let width = max(320, min(1920, Int(args["width"]?.intValue ?? 1280)))
        let height = max(240, min(1080, Int(args["height"]?.intValue ?? 720)))
        let spp = max(4, min(128, Int(args["spp"]?.intValue ?? 48)))

        let eval = SceneEvaluator()
        let packet = eval.evaluate(snapshot: snapshot)

        // Render via Hardware Path Tracer if available, falling back cleanly to Metal Rasterizer
        let pngData: Data
        let engineLabel: String
        let renderMs: Double
        if let tracer = try? MetalPathTracer() {
            let out = try tracer.renderFrame(
                packet: packet,
                width: width,
                height: height,
                settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 8, enableDenoiser: true)
            )
            pngData = out.pngData
            engineLabel = "Hardware Metal Path Tracer 2.0 · \(spp) spp"
            renderMs = out.renderTimeMilliseconds
        } else {
            var rSettings = snapshot.renderSettings
            rSettings.width = width
            rSettings.height = height
            rSettings.samplesPerPixel = 4
            let offscreen = try OffscreenRenderer()
            let out = try offscreen.renderFrame(packet: packet, settings: rSettings)
            pngData = out.pngData
            engineLabel = "Metal PBR 2.0 Rasterizer · 4× MSAA"
            renderMs = out.renderTimeMilliseconds
        }

        let b64 = pngData.base64EncodedString()
        let totalFaces = snapshot.objects.values.reduce(0) { acc, obj in
            if case .mesh(let md) = obj.kind, let m = snapshot.meshes[md.meshID] { return acc + m.faceCount }
            return acc
        }
        let shadersUsed = Array(Set(snapshot.materials.values.map(\.surfacePattern).filter { $0 != .none }.map(\.displayName))).sorted()
        let shaderBadges = shadersUsed.isEmpty
            ? "<span class=\"pill\">Solid PBR 2.0</span>"
            : shadersUsed.map { "<span class=\"pill\">\($0)</span>" }.joined(separator: " ")
        let arButton = usdzFilename.map { fname in
            "<a class=\"btn\" rel=\"ar\" href=\"\(fname)\">View in Apple Quick Look AR (.usdz)</a>"
        } ?? ""

        let html = """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <title>\(title) — MacPoly Studio Portfolio</title>
        <style>
          :root { color-scheme: dark; }
          body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", sans-serif; background: #0a0b0f; color: #f5f5f7; }
          .wrap { max-width: 1180px; margin: 0 auto; padding: 36px 24px 64px; }
          header { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 16px; margin-bottom: 24px; }
          h1 { margin: 0; font-size: 32px; font-weight: 700; letter-spacing: -0.02em; }
          .sub { color: #a1a1aa; font-size: 14px; margin-top: 4px; }
          .btn { display: inline-block; padding: 10px 18px; border-radius: 999px; background: #0a84ff; color: #fff; text-decoration: none; font-weight: 600; font-size: 14px; }
          .hero { border-radius: 20px; overflow: hidden; border: 1px solid rgba(255,255,255,0.12); box-shadow: 0 28px 80px rgba(0,0,0,0.65); background: #000; }
          .hero img { display: block; width: 100%; height: auto; }
          .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 14px; margin-top: 22px; }
          .card { background: rgba(255,255,255,0.05); backdrop-filter: blur(20px); border: 1px solid rgba(255,255,255,0.10); border-radius: 16px; padding: 16px 18px; }
          .k { font-size: 12px; color: #a1a1aa; text-transform: uppercase; letter-spacing: 0.05em; }
          .v { font-size: 22px; font-weight: 600; margin-top: 4px; }
          .pills { margin-top: 18px; display: flex; flex-wrap: wrap; gap: 8px; }
          .pill { background: rgba(10,132,255,0.16); border: 1px solid rgba(10,132,255,0.35); color: #7cc4ff; padding: 5px 12px; border-radius: 999px; font-size: 12px; font-weight: 500; }
        </style>
        </head>
        <body>
        <div class="wrap">
          <header>
            <div>
              <h1>\(title)</h1>
              <div class="sub">Rendered natively on Apple Silicon Metal · \(engineLabel) · \(Int(renderMs.rounded())) ms</div>
            </div>
            \(arButton)
          </header>
          <div class="hero"><img src="data:image/png;base64,\(b64)" alt="\(title)" /></div>
          <div class="grid">
            <div class="card"><div class="k">Objects</div><div class="v">\(snapshot.objects.count)</div></div>
            <div class="card"><div class="k">Polygon Faces</div><div class="v">\(totalFaces)</div></div>
            <div class="card"><div class="k">Materials</div><div class="v">\(snapshot.materials.count)</div></div>
            <div class="card"><div class="k">Environment HDRI</div><div class="v">\(snapshot.environment.preset.rawValue)</div></div>
            <div class="card"><div class="k">View Transform</div><div class="v">\(snapshot.environment.postProcess.toneMapper.displayName)</div></div>
          </div>
          <div class="pills">\(shaderBadges)</div>
        </div>
        </body>
        </html>
        """

        let outURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data(html.utf8)
        try data.write(to: outURL, options: .atomic)
        return .json(.object([
            "outputPath": .string(outURL.path),
            "bytes": .int(Int64(data.count)),
            "engine": .string(engineLabel),
            "renderTimeMilliseconds": .double(renderMs),
            "totalFaces": .int(Int64(totalFaces))
        ]))
    }

    // MARK: - V8.5 256 NATIVE MCP TOOLS MILESTONE Handlers (2^8 Tools!)

    private func handleObjectAddVictorianConservatory(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let width = args["width"]?.doubleValue ?? 18.0
        let depth = args["depth"]?.doubleValue ?? 9.0
        let height = args["height"]?.doubleValue ?? 11.5
        let stoneMat: MaterialID? = try args["stoneMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let ironMat: MaterialID? = try args["ironMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glassMat: MaterialID? = try args["glassMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let glowMat: MaterialID? = try args["glowMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try VictorianAbyssalGenerators.victorianConservatory(width: width, depth: depth, height: height)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "VictorianConservatory", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [stoneMat, ironMat, glassMat, glowMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Victorian Conservatory"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleObjectAddDeepSeaJellyfish(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let transform = try parseTransform(from: args)
        let bellRadius = args["bellRadius"]?.doubleValue ?? 1.15
        let tentacleLength = args["tentacleLength"]?.doubleValue ?? 3.2
        let bellMat: MaterialID? = try args["bellMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let marginMat: MaterialID? = try args["marginMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let tentMat: MaterialID? = try args["tentacleMaterial"]?.stringValue.map { try resolveMaterial($0, in: snapshot).id }
        let mesh = try VictorianAbyssalGenerators.deepSeaJellyfish(bellRadius: bellRadius, tentacleLength: tentacleLength)
        let objID = ObjectID()
        let uniqueName = makeUniqueName(base: args["name"]?.stringValue ?? "BiolumJellyfish", in: snapshot)
        let obj = SceneObject(
            id: objID,
            name: uniqueName,
            collectionID: snapshot.rootCollectionID,
            transform: transform,
            kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [bellMat, marginMat, tentMat]))
        )
        let (updated, _, _) = try await host.applyCommand(
            .addObject(object: obj, mesh: mesh, meshName: "\(uniqueName)Mesh"),
            label: "Add Bioluminescent Jellyfish"
        )
        return .json(.object([
            "objectID": .string(objID.uuidString),
            "meshID": .string(mesh.meshID.uuidString),
            "name": .string(uniqueName),
            "vertexCount": .int(Int64(mesh.vertexCount)),
            "faceCount": .int(Int64(mesh.faceCount)),
            "bounds": .from(mesh.bounds),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneCreateHangingBotanicalPlanters(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let prefix = args["namePrefix"]?.stringValue ?? "HangingPlanter"
        let count = max(2, min(12, Int(args["count"]?.intValue ?? 6)))
        let spanX = max(2.0, min(40.0, args["spanX"]?.doubleValue ?? 14.0))
        let ceilingY = max(2.2, min(20.0, args["ceilingY"]?.doubleValue ?? 6.8))
        let zPos = args["zPosition"]?.doubleValue ?? -5.0

        var cmds: [DocumentCommand] = []
        let ironID: MaterialID
        if let m = args["ironMaterial"]?.stringValue {
            ironID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "\(prefix)WroughtIron")
            mat.baseColorFactor = SIMD4(0.10, 0.11, 0.13, 1.0)
            mat.metallicFactor = 0.85
            mat.roughnessFactor = 0.42
            mat.surfacePattern = .wroughtIronScrollwork
            mat.patternScale = 2.0
            cmds.append(.createMaterial(material: mat))
            ironID = mat.id
        }
        let foliageID: MaterialID
        if let m = args["foliageMaterial"]?.stringValue {
            foliageID = try resolveMaterial(m, in: snapshot).id
        } else {
            var mat = MaterialResource(name: "\(prefix)MossFoliage")
            mat.baseColorFactor = SIMD4(0.12, 0.46, 0.22, 1.0)
            mat.roughnessFactor = 0.72
            mat.surfacePattern = .emeraldMoss
            mat.patternScale = 1.6
            cmds.append(.createMaterial(material: mat))
            foliageID = mat.id
        }

        let rodMesh = MeshHandle.cylinder(radius: 0.03, height: 1.8, segments: 8)
        let potMesh = MeshHandle.cone(radiusBottom: 0.22, radiusTop: 0.48, height: 0.46, segments: 14)
        let canopyMesh = MeshHandle.uvSphere(radius: 0.56, segments: 14, rings: 10)
        var addedMeshes = false
        var created: [JSONValue] = []
        for i in 0..<count {
            let frac = count == 1 ? 0.0 : (Double(i) / Double(count - 1) - 0.5)
            let px = frac * spanX
            let dropH = 1.8
            let potY = ceilingY - dropH
            let rodObj = SceneObject(
                id: ObjectID(),
                name: makeUniqueName(base: "\(prefix)_Rod_\(i + 1)", in: snapshot),
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(px, ceilingY - dropH * 0.5, zPos)),
                kind: .mesh(MeshObjectData(meshID: rodMesh.meshID, materialSlots: [ironID]))
            )
            let potObj = SceneObject(
                id: ObjectID(),
                name: makeUniqueName(base: "\(prefix)_Pot_\(i + 1)", in: snapshot),
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(px, potY, zPos)),
                kind: .mesh(MeshObjectData(meshID: potMesh.meshID, materialSlots: [ironID]))
            )
            let bushObj = SceneObject(
                id: ObjectID(),
                name: makeUniqueName(base: "\(prefix)_Canopy_\(i + 1)", in: snapshot),
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(px, potY + 0.36, zPos), scale: SIMD3(1.15, 0.78, 1.15)),
                kind: .mesh(MeshObjectData(meshID: canopyMesh.meshID, materialSlots: [foliageID]))
            )
            cmds.append(.addObject(object: rodObj, mesh: addedMeshes ? nil : rodMesh, meshName: addedMeshes ? nil : "\(prefix)RodMesh"))
            cmds.append(.addObject(object: potObj, mesh: addedMeshes ? nil : potMesh, meshName: addedMeshes ? nil : "\(prefix)PotMesh"))
            cmds.append(.addObject(object: bushObj, mesh: addedMeshes ? nil : canopyMesh, meshName: addedMeshes ? nil : "\(prefix)CanopyMesh"))
            addedMeshes = true
            created.append(.string(bushObj.name))
        }

        let (updated, _, _) = try await host.applyCommand(.batch(commands: cmds, label: "Create Hanging Botanical Planters"), label: "Create Hanging Botanical Planters")
        return .json(.object([
            "planterCount": .int(Int64(count)),
            "createdCanopies": .array(created),
            "revision": .int(Int64(updated.revision))
        ]))
    }

    private func handleSceneExportLookboardContactSheet(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        guard let outputPath = args["outputPath"]?.stringValue, !outputPath.isEmpty else {
            throw MCPToolError(
                code: "MISSING_ARGUMENT",
                message: "'outputPath' is required.",
                suggestedAction: "Provide a destination .png file path."
            )
        }
        let baseSnapshot = await host.readSnapshot()
        let tileW = max(160, min(960, Int(args["tileWidth"]?.intValue ?? 480)))
        let tileH = max(90, min(540, Int(args["tileHeight"]?.intValue ?? 270)))
        let spp = max(4, min(64, Int(args["spp"]?.intValue ?? 24)))

        let looks: [(String, ColorGradeLook)] = [
            ("Kodak 2383", .kodak2383),
            ("Fuji Velvia 50", .fujiVelvia),
            ("Golden Hour", .goldenHour),
            ("Moonlight Teal", .moonlightTeal)
        ]

        let fullW = tileW * 2
        let fullH = tileH * 2
        var stitched = [UInt8](repeating: 255, count: fullW * fullH * 4)
        let eval = SceneEvaluator()
        let tracer = try? MetalPathTracer()
        let offscreen = tracer == nil ? try OffscreenRenderer() : nil
        var totalMs = 0.0

        for (idx, (_, look)) in looks.enumerated() {
            var snapCopy = baseSnapshot
            snapCopy.environment.postProcess.toneMapper = .agx
            snapCopy.environment.postProcess.colorLook = look
            let packet = eval.evaluate(snapshot: snapCopy)
            let tileBytes: [UInt8]
            if let pt = tracer {
                let out = try pt.renderFrame(
                    packet: packet,
                    width: tileW,
                    height: tileH,
                    settings: PathTracerSettings(samplesPerPixel: spp, maxBounces: 6, enableDenoiser: true)
                )
                tileBytes = out.rgba8SRGBBytes
                totalMs += out.renderTimeMilliseconds
            } else if let off = offscreen {
                var rs = snapCopy.renderSettings
                rs.width = tileW
                rs.height = tileH
                rs.samplesPerPixel = 4
                let out = try off.renderFrame(packet: packet, settings: rs)
                tileBytes = out.rgba8SRGBBytes
                totalMs += out.renderTimeMilliseconds
            } else {
                continue
            }
            let ox = (idx % 2) * tileW
            let oy = (idx / 2) * tileH
            for row in 0..<tileH {
                let srcOffset = row * tileW * 4
                let dstOffset = ((oy + row) * fullW + ox) * 4
                for b in 0..<(tileW * 4) {
                    stitched[dstOffset + b] = tileBytes[srcOffset + b]
                }
            }
        }

        let pngData = try OffscreenRenderer.encodeSRGBPNG(
            rgba8Bytes: stitched,
            width: fullW,
            height: fullH,
            transparentBackground: false
        )
        let outURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData.write(to: outURL, options: .atomic)

        return .json(.object([
            "outputPath": .string(outURL.path),
            "width": .int(Int64(fullW)),
            "height": .int(Int64(fullH)),
            "looks": .array(looks.map { .string($0.0) }),
            "renderTimeMilliseconds": .double(totalMs),
            "bytes": .int(Int64(pngData.count))
        ]))
    }

    // MARK: - V9.1 Blender Parity Edit-Mode & Proportional Editing Handlers

    private func parseOptionalUInt64Array(_ key: String, in args: [String: JSONValue]) -> [UInt64]? {
        guard case .array(let items) = args[key] else { return nil }
        let ids = items.compactMap { $0.intValue.map { UInt64(max(0, $0)) } }
        return ids.isEmpty ? nil : ids
    }

    private func handleMeshPokeFaces(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let faceIDs = parseOptionalUInt64Array("faceIDs", in: args)
        let offset = args["offset"]?.doubleValue ?? 0.0
        let newMesh = try mesh.pokeFaces(faceIDs: faceIDs, offset: offset).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "Poke Faces"), label: "Poke Faces")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "faceCount": .int(Int64(newMesh.faceCount)),
            "offset": .double(offset)
        ]))
    }

    private func handleMeshShrinkFatten(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let vertexIDs = parseOptionalUInt64Array("vertexIDs", in: args)
        let distance = try requireDouble("distance", in: args)
        let newMesh = try mesh.shrinkFatten(vertexIDs: vertexIDs, distance: distance).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "Shrink/Fatten"), label: "Shrink/Fatten")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "distance": .double(distance)
        ]))
    }

    private func handleMeshSmoothVertices(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let vertexIDs = parseOptionalUInt64Array("vertexIDs", in: args)
        let factor = args["factor"]?.doubleValue ?? 0.5
        let iterations = Int(args["iterations"]?.intValue ?? 4)
        let newMesh = try mesh.smoothVertices(vertexIDs: vertexIDs, factor: factor, iterations: iterations).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "Smooth Vertices"), label: "Smooth Vertices")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "factor": .double(factor),
            "iterations": .int(Int64(iterations))
        ]))
    }

    private func handleMeshToSphere(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let vertexIDs = parseOptionalUInt64Array("vertexIDs", in: args)
        let factor = args["factor"]?.doubleValue ?? 1.0
        let center = args["center"]?.vec3Value
        let radius = args["radius"]?.doubleValue
        let newMesh = try mesh.toSphere(vertexIDs: vertexIDs, factor: factor, center: center, radius: radius).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "To Sphere"), label: "To Sphere")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "factor": .double(factor)
        ]))
    }

    private func handleMeshSymmetrize(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let axisStr = (args["axis"]?.stringValue ?? "x").lowercased()
        let axis = Axis3D(rawValue: axisStr) ?? .x
        let posToNeg = args["positiveToNegative"]?.boolValue ?? true
        let tol = args["weldTolerance"]?.doubleValue ?? 1e-4
        let newMesh = try mesh.symmetrize(axis: axis, positiveToNegative: posToNeg, weldTolerance: tol).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "Symmetrize"), label: "Symmetrize")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "axis": .string(axis.rawValue),
            "positiveToNegative": .bool(posToNeg),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "faceCount": .int(Int64(newMesh.faceCount))
        ]))
    }

    private func handleMeshSubdivideFaces(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let faceIDs = parseOptionalUInt64Array("faceIDs", in: args)
        let cuts = Int(args["cuts"]?.intValue ?? 1)
        let newMesh = try mesh.subdivideFaces(faceIDs: faceIDs, cuts: cuts).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: newMesh, label: "Subdivide Faces"), label: "Subdivide Faces")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "vertexCount": .int(Int64(newMesh.vertexCount)),
            "faceCount": .int(Int64(newMesh.faceCount)),
            "cuts": .int(Int64(cuts))
        ]))
    }

    private func handleMeshProportionalTransform(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (obj, meshID, mesh) = try resolveMeshObject(try requireString("object", in: args), in: snapshot)
        let center = args["center"]?.vec3Value ?? .zero
        var vertexIDs = parseOptionalUInt64Array("vertexIDs", in: args) ?? []
        if vertexIDs.isEmpty {
            // Find closest vertex to `center` in local space
            var bestID: UInt64?
            var bestDist = Double.greatestFiniteMagnitude
            for v in mesh.vertices {
                let p = SIMD3<Double>(v.position.x, v.position.y, v.position.z)
                let d = simd_length_squared(p - center)
                if d < bestDist {
                    bestDist = d
                    bestID = v.id
                }
            }
            if let bid = bestID { vertexIDs = [bid] }
        }
        guard !vertexIDs.isEmpty else {
            throw MCPToolError(code: "NO_VERTICES", message: "Mesh has no vertices to transform.")
        }
        let translation = args["translation"]?.vec3Value ?? .zero
        let rotDeg = args["rotationDegrees"]?.vec3Value ?? .zero
        let scale = args["scale"]?.vec3Value ?? SIMD3<Double>(1, 1, 1)
        let radius = max(1e-4, args["radius"]?.doubleValue ?? 1.0)
        let falloffStr = (args["falloff"]?.stringValue ?? "smooth").lowercased()
        let falloff = FalloffMode(rawValue: falloffStr) ?? .smooth

        let qx = Quatd(axis: SIMD3<Double>(1, 0, 0), angleDegrees: rotDeg.x)
        let qy = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: rotDeg.y)
        let qz = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: rotDeg.z)
        let xf = Transform(
            translation: translation,
            rotation: qz * qy * qx,
            scale: scale
        )
        let editRes = try mesh.transformVertices(
            vertexIDs: vertexIDs,
            transform: xf.matrix,
            pivot: center,
            proportional: true,
            proportionalRadius: radius,
            falloff: falloff
        ).get()
        _ = try await host.applyCommand(.replaceMesh(meshID: meshID, newMesh: editRes.mesh, label: "Proportional Transform"), label: "Proportional Transform")
        return .json(.object([
            "objectID": .string(obj.id.rawValue.uuidString),
            "objectName": .string(obj.name),
            "seedVertexCount": .int(Int64(vertexIDs.count)),
            "radius": .double(radius),
            "falloff": .string(falloff.rawValue),
            "vertexCount": .int(Int64(editRes.mesh.vertexCount))
        ]))
    }

    // MARK: - V9.2 Animation Constraints & F-Curve Handlers

    private func handleConstraintAdd(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let kindStr = try requireString("kind", in: args)
        let influence = max(0.0, min(1.0, args["influence"]?.doubleValue ?? 1.0))
        let targetID: ObjectID?
        if let targetRef = args["targetObject"]?.stringValue, !targetRef.isEmpty {
            targetID = try resolveObject(targetRef, in: snapshot).id
        } else {
            targetID = nil
        }

        let kind: ObjectConstraintKind
        switch kindStr {
        case "trackTo":
            let ta = args["trackAxis"]?.stringValue.flatMap(TrackAimAxis.init(rawValue:)) ?? .negZ
            let ua = (args["upAxis"]?.stringValue ?? "y").lowercased()
            kind = .trackTo(targetObjectID: targetID, trackAxis: ta, upAxis: Axis3D(rawValue: ua) ?? .y)
        case "copyLocation":
            kind = .copyLocation(
                targetObjectID: targetID,
                useX: args["useX"]?.boolValue ?? true,
                useY: args["useY"]?.boolValue ?? true,
                useZ: args["useZ"]?.boolValue ?? true,
                offset: args["offset"]?.vec3Value ?? .zero
            )
        case "copyRotation":
            kind = .copyRotation(
                targetObjectID: targetID,
                useX: args["useX"]?.boolValue ?? true,
                useY: args["useY"]?.boolValue ?? true,
                useZ: args["useZ"]?.boolValue ?? true
            )
        case "copyScale":
            kind = .copyScale(
                targetObjectID: targetID,
                useX: args["useX"]?.boolValue ?? true,
                useY: args["useY"]?.boolValue ?? true,
                useZ: args["useZ"]?.boolValue ?? true
            )
        case "limitLocation":
            kind = .limitLocation(min: args["min"]?.vec3Value, max: args["max"]?.vec3Value)
        case "limitRotation":
            kind = .limitRotation(minDegrees: args["min"]?.vec3Value, maxDegrees: args["max"]?.vec3Value)
        case "orbitAround":
            let r = args["radius"]?.doubleValue ?? 3.0
            let sp = args["speedDegreesPerSecond"]?.doubleValue ?? 45.0
            let ax = Axis3D(rawValue: (args["upAxis"]?.stringValue ?? "y").lowercased()) ?? .y
            let ph = args["phaseDegrees"]?.doubleValue ?? 0.0
            kind = .orbitAround(targetObjectID: targetID, radius: r, speedDegreesPerSecond: sp, axis: ax, phaseDegrees: ph)
        default:
            throw MCPToolError(code: "INVALID_CONSTRAINT_KIND", message: "Unsupported constraint kind '\(kindStr)'.")
        }

        let constraint = ObjectConstraint(influence: influence, kind: kind)
        _ = try await host.applyCommand(.addConstraint(objectID: obj.id, constraint: constraint), label: "Add \(kind.displayName)")
        return .json(.object([
            "constraintID": .string(constraint.id.uuidString),
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "kind": .string(kind.schemaName),
            "influence": .double(constraint.influence)
        ]))
    }

    private func handleConstraintList(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let list: [JSONValue] = obj.constraints.map { c in
            .object([
                "constraintID": .string(c.id.uuidString),
                "name": .string(c.name),
                "kind": .string(c.kind.schemaName),
                "enabled": .bool(c.enabled),
                "influence": .double(c.influence)
            ])
        }
        return .json(.object([
            "objectID": .string(obj.id.uuidString),
            "objectName": .string(obj.name),
            "count": .int(Int64(list.count)),
            "constraints": .array(list)
        ]))
    }

    private func handleConstraintRemove(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        guard let cid = UUID(uuidString: try requireString("constraintID", in: args)) else {
            throw MCPToolError(code: "INVALID_UUID", message: "Invalid constraintID UUID.")
        }
        _ = try await host.applyCommand(.removeConstraint(objectID: obj.id, constraintID: cid), label: "Remove Constraint")
        return .json(.object([
            "removed": .bool(true),
            "constraintID": .string(cid.uuidString)
        ]))
    }

    private func resolveClipAndTrack(_ args: [String: JSONValue], in snapshot: DocumentSnapshot) throws -> (AnimationClip, AnimationTrack) {
        let clip: AnimationClip
        if let clipRef = args["clip"]?.stringValue, !clipRef.isEmpty {
            if let uuid = ClipID(uuidString: clipRef), let found = snapshot.clips[uuid] {
                clip = found
            } else if let found = snapshot.clips.values.first(where: { $0.name == clipRef }) {
                clip = found
            } else {
                throw MCPToolError(code: "CLIP_NOT_FOUND", message: "Animation clip '\(clipRef)' not found.")
            }
        } else if let activeID = snapshot.renderSettings.activeClipID, let active = snapshot.clips[activeID] {
            clip = active
        } else if let first = snapshot.clips.values.first {
            clip = first
        } else {
            throw MCPToolError(code: "CLIP_NOT_FOUND", message: "No animation clip exists in this scene.")
        }
        let obj = try resolveObject(try requireString("object", in: args), in: snapshot)
        let prop = (args["property"]?.stringValue ?? "translation").lowercased()
        let target: TrackTarget
        switch prop {
        case "translation", "position": target = .objectTranslation(obj.id)
        case "rotation": target = .objectRotation(obj.id)
        case "scale": target = .objectScale(obj.id)
        case "lightintensity", "intensity": target = .lightIntensity(obj.id)
        case "camerafocallength", "focallength": target = .cameraFocalLength(obj.id)
        default: target = .objectTranslation(obj.id)
        }
        guard let track = clip.tracks.first(where: { $0.target == target }) else {
            throw MCPToolError(code: "TRACK_NOT_FOUND", message: "No '\(prop)' animation track found on '\(obj.name)' in clip '\(clip.name)'.")
        }
        return (clip, track)
    }

    private func handleFCurveApplyEasing(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (clip, track) = try resolveClipAndTrack(args, in: snapshot)
        let presetStr = try requireString("preset", in: args)
        guard let preset = FCurveEasingPreset(rawValue: presetStr) else {
            throw MCPToolError(code: "INVALID_EASING", message: "Unknown easing preset '\(presetStr)'.")
        }
        _ = try await host.applyCommand(.applyTrackEasing(clipID: clip.id, trackID: track.id, preset: preset), label: "Apply \(preset.displayName)")
        return .json(.object([
            "clipID": .string(clip.id.uuidString),
            "trackID": .string(track.id.uuidString),
            "preset": .string(preset.rawValue),
            "keyframeCount": .int(Int64(track.keyframes.count))
        ]))
    }

    private func handleFCurveSetExtrapolation(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let snapshot = await host.readSnapshot()
        let (clip, track) = try resolveClipAndTrack(args, in: snapshot)
        let extStr = try requireString("extrapolation", in: args)
        guard let extrap = TrackExtrapolation(rawValue: extStr) else {
            throw MCPToolError(code: "INVALID_EXTRAPOLATION", message: "Unknown extrapolation mode '\(extStr)'.")
        }
        _ = try await host.applyCommand(.setTrackExtrapolation(clipID: clip.id, trackID: track.id, extrapolation: extrap), label: "Set Extrapolation \(extrap.displayName)")
        return .json(.object([
            "clipID": .string(clip.id.uuidString),
            "trackID": .string(track.id.uuidString),
            "extrapolation": .string(extrap.rawValue)
        ]))
    }

    private func makeUniqueName(base: String, in snapshot: DocumentSnapshot) -> String {
        let existing = Set(snapshot.objects.values.map(\.name))
        if !existing.contains(base) { return base }
        var idx = 1
        while true {
            let candidate = String(format: "%@.%03d", base, idx)
            if !existing.contains(candidate) { return candidate }
            idx += 1
        }
    }

    func historySummaryJSON(_ summary: MCPHistorySummary) -> JSONValue {
        .object([
            "canUndo": .bool(summary.canUndo),
            "canRedo": .bool(summary.canRedo),
            "undoActionName": summary.undoActionName.map { .string($0) } ?? .null,
            "redoActionName": summary.redoActionName.map { .string($0) } ?? .null,
            "undoCount": .int(Int64(summary.undoCount)),
            "redoCount": .int(Int64(summary.redoCount)),
            "isDirty": .bool(summary.isDirty)
        ])
    }
}
