import Foundation

/// The description of the commands scripts can use. Client code is generated
/// from it, so it names every field, setting and permission. Tests compare it
/// with the commands the registry accepts.
public enum ScriptingAPI {
    /// The messages between a script and MacPoly. Raise it only if an older
    /// client would break. New commands and optional fields do not count.
    public static let protocolVersion = 1

    struct Field {
        let name: String
        let type: String
        let required: Bool
        var values: [String]?

        /// `name:type`, with `!` when required and `a|b|c` for a choice.
        init(_ text: Substring) {
            let required = text.hasSuffix("!")
            let parts = (required ? text.dropLast() : text).split(separator: ":", maxSplits: 1)
            name = String(parts[0])
            self.required = required
            if parts[1].contains("|") {
                type = "choice"
                values = parts[1].split(separator: "|").map(String.init)
            } else {
                type = String(parts[1])
            }
        }

        /// JSON Schema of the value.
        var schema: [String: Any] {
            func numbers(_ count: Int) -> [String: Any] {
                ["type": "array", "items": ["type": "number"], "minItems": count, "maxItems": count]
            }
            return switch type {
            case "id": ["type": "string", "format": "uuid"]
            case "ids": ["type": "array", "items": ["type": "string", "format": "uuid"], "uniqueItems": true]
            case "text": ["type": "string"]
            case "texts": ["type": "array", "items": ["type": "string"]]
            case "choice": ["type": "string", "enum": values ?? []]
            case "number", "integer": ["type": type]
            case "integers": ["type": "array", "items": ["type": "integer", "minimum": 0], "uniqueItems": true]
            case "flag": ["type": "boolean"]
            case "vector3": numbers(3)
            case "quaternion", "color": numbers(4)
            case "points": ["type": "array", "items": ["type": "number"]]
            case "settings", "record": ["type": "object"]
            case "records": ["type": "array", "items": ["type": "object"]]
            default: ["type": "string", "contentEncoding": "base64"]
            }
        }

        static func list(_ text: String) -> [Field] { text.split(separator: " ").map(Field.init) }

        var json: [String: Any] {
            var item: [String: Any] = ["name": name, "type": type, "required": required]
            item["values"] = values
            return item
        }
    }

    struct Command {
        let name: String
        let summary: String
        /// Nil for commands that say nothing about the project.
        let permission: ExtensionPermission?
        let fields: [Field]
        let result: [Field]

        init(_ name: String, _ permission: ExtensionPermission?, _ summary: String, _ fields: String = "", returns: String = "") {
            self.name = name
            self.permission = permission
            self.summary = summary
            self.fields = Field.list(fields)
            result = Field.list(returns)
        }

        /// False for commands that only read.
        var changes: Bool { permission.map { [.edit, .meshEdit, .materialEdit, .modifierEdit].contains($0) } ?? false }

        /// JSON Schema of the fields, for tools that want one, such as MCP.
        var schema: [String: Any] {
            ["type": "object", "additionalProperties": false, "required": fields.filter(\.required).map(\.name),
             "properties": Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0.schema) })]
        }

        var json: [String: Any] {
            var item: [String: Any] = ["name": name, "summary": summary, "changes": changes,
                                       "fields": fields.map(\.json), "result": result.map(\.json), "input": schema]
            item["permission"] = permission?.rawValue
            return item
        }
    }

    /// A mesh operation or modifier kind, with its own settings.
    struct Variant {
        let name: String
        let summary: String
        /// The part of a mesh the operation works on: face, edge, vertex, any or all.
        let works: String?
        let settings: [Field]

        init(_ name: String, on works: String? = nil, _ summary: String, _ settings: String = "") {
            self.name = name
            self.works = works
            self.summary = summary
            self.settings = Field.list(settings)
        }

        var json: [String: Any] {
            var item: [String: Any] = ["name": name, "summary": summary, "settings": settings.map(\.json)]
            item["on"] = works
            return item
        }
    }

    private static func choice<T: CaseIterable & RawRepresentable>(_ type: T.Type) -> String where T.RawValue == String {
        type.allCases.map(\.rawValue).joined(separator: "|")
    }

    private static let buffers = "positions:f64x3! counts:u32! indices:u32! uvs:f32x2 colors:f32x4 materials:u32"
    private static let meshCounts = "vertexCount:integer! edgeCount:integer! faceCount:integer!"
    private static let page = "offset:integer count:integer"
    private static let channel = "channel:" + choice(TextureMapSlot.self) + "!"

    static let commands: [Command] = [
        .init("capabilities", nil, "Lists what this build of MacPoly supports.",
              returns: "operations:texts! properties:texts! meshOperations:texts! modifiers:texts! limits:record! geometry:record! events:texts!"),
        .init("objects.list", .read, "Lists the objects in the project, one page at a time.", page,
              returns: "total:integer! objects:records!"),
        .init("object.get", .read, "Reads one object's name, position, rotation, scale and parent.", "id:id!",
              returns: "id:id! name:text! translation:vector3! rotation:quaternion! scale:vector3! visible:flag! meshID:id parentID:id"),
        .init("object.add", .edit, "Adds a basic shape.",
              "id:id! meshID:id! name:text! primitive:cube|plane|sphere|cylinder|cone|torus!", returns: "id:id! meshID:id!"),
        .init("object.rename", .edit, "Renames an object.", "id:id! name:text!"),
        .init("object.transform", .edit, "Moves, turns or scales an object. Values replace the current ones.",
              "id:id! translation:vector3 rotation:quaternion scale:vector3"),
        .init("object.parent", .edit, "Puts an object under a parent, or takes it out when there is no parent.",
              "id:id! parentID:id preserveWorld:flag"),
        .init("object.visibility", .edit, "Shows or hides objects in the view.", "ids:ids! visible:flag!"),
        .init("object.lock", .edit, "Locks objects so that they cannot be changed, or unlocks them.", "ids:ids! locked:flag!"),
        .init("object.collection", .edit, "Moves objects into a collection.", "ids:ids! collectionID:id!"),
        .init("object.remove", .edit, "Deletes objects and keeps their children.", "ids:ids!"),
        .init("collections.list", .read, "Lists the collections in the project, one page at a time.", page,
              returns: "total:integer! collections:records!"),
        .init("collection.add", .edit, "Adds a collection, inside another one if you name it.",
              "collectionID:id! name:text! parentCollectionID:id", returns: "collectionID:id!"),
        .init("collection.set", .edit, "Renames, moves, shows, hides or locks a collection.",
              "collectionID:id! name:text parentCollectionID:id visible:flag renderVisible:flag locked:flag"),
        .init("selection.get", .read, "Lists the selected objects. The last one is active.", returns: "ids:ids!"),
        .init("selection.set", .edit, "Selects objects. The last one becomes active.", "ids:ids!", returns: "count:integer!"),
        .init("property.get", .read, "Reads one number, such as translation.x.",
              "id:id! property:translation.x|translation.y|translation.z|scale.x|scale.y|scale.z!", returns: "value:number!"),
        .init("property.set", .edit, "Sets one number, such as translation.x.",
              "id:id! property:translation.x|translation.y|translation.z|scale.x|scale.y|scale.z! value:number!", returns: "value:number!"),
        .init("mesh.read", .meshRead, "Reads the geometry of an object.", "id:id! include:texts",
              returns: "meshID:id! " + buffers + " edges:u32x2 edgeFlags:u32"),
        .init("mesh.add", .meshEdit, "Adds an object with its own geometry.", "id:id! meshID:id! name:text! " + buffers,
              returns: "id:id! meshID:id!"),
        .init("mesh.replace", .meshEdit, "Replaces the geometry of an object.", "id:id! " + buffers, returns: meshCounts),
        .init("mesh.positions", .meshEdit, "Moves the points of a mesh without changing its faces.", "id:id! positions:f64x3!"),
        .init("mesh.edit", .meshEdit, "Runs one mesh operation, such as extrude or bevel, on part of a mesh.",
              "id:id! operation:text! vertices:integers edges:integers faces:integers target:all|result settings:settings",
              returns: meshCounts + " resultCount:integer!"),
        .init("mesh.reduce", .meshEdit, "Brings a mesh down to a number of triangles and keeps its outline, maps, materials and bone weights.",
              "id:id! triangles:integer! protect:texts protection:number symmetric:flag",
              returns: meshCounts + " triangles:integer! before:integer! notes:texts!"),
        .init("mesh.layers", .meshRead, "Lists the UV maps and color layers of a mesh.", "id:id!", returns: "uv:records! color:records!"),
        .init("mesh.addLayer", .meshEdit, "Adds a UV map or color layer and makes it the one to edit. A UV map starts as a copy of the present one.",
              "id:id! layer:uv|color! name:text!", returns: "layerID:integer!"),
        .init("mesh.setLayer", .meshEdit, "Renames or moves a UV map or color layer, or makes it the one to edit or to render.",
              "id:id! layer:uv|color! layerID:integer! name:text index:integer active:flag render:flag"),
        .init("mesh.removeLayer", .meshEdit, "Removes a UV map or color layer.", "id:id! layer:uv|color! layerID:integer!"),
        .init("physics.refine", .meshEdit, "Splits the faces of cloth or a soft body that has too few to bend.", "id:id!", returns: "faces:integer!"),
        .init("rigs.list", .read, "Lists the armatures in the project.", returns: "rigs:records!"),
        .init("rig.get", .read, "Lists the bones, saved poses, IK chains and driven shapes of an armature.", "skeletonID:id!",
              returns: "name:text! bones:records! poses:records! ik:records! shapes:records!"),
        .init("rig.remove", .edit, "Deletes an armature. Meshes bound to it keep their shape.", "skeletonID:id!"),
        .init("rig.lockBone", .edit, "Protects the weights of a bone from changes, or frees them.", "skeletonID:id! boneID:id! locked:flag!"),
        .init("rig.parentBone", .edit, "Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone.",
              "skeletonID:id! boneID:id! parentBoneID:id"),
        .init("rig.mirrorBone", .edit, "Copies a bone and those below it to the other side.", "skeletonID:id! boneID:id!", returns: "bones:records!"),
        .init("rig.removePose", .edit, "Deletes a saved pose.", "skeletonID:id! poseID:id!"),
        .init("rig.matchIK", .edit, "Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump.", "skeletonID:id! ikID:id! value:number"),
        .init("rig.removeIK", .edit, "Removes an IK chain.", "skeletonID:id! ikID:id!"),
        .init("rig.driveShape", .edit, "Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop.",
              "skeletonID:id! id:id! shapeKeyID:id! boneID:id rotation:quaternion falloffDegrees:number value:number enabled:flag"),
        .init("character.add", .edit, "Adds a low-poly character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. Colors are linear.",
              "id:id! skeletonID:id! name:text! build:" + choice(CharacterBody.Build.self) + " height:number head:number legs:number width:number skin:color hair:color top:color bottom:color shoes:color eyes:color "
                  + "translation:vector3 turnDegrees:number moves:texts style:" + choice(HumanMove.Style.self) + " speed:number fps:integer",
              returns: "id:id! skeletonID:id! clips:records! grip:record"),
        .init("character.moves", .edit, "Gives an armature of a person ready moves, worked out for its own legs: \(HumanMove.allCases.map(\.rawValue).joined(separator: ", ")). Leave moves out for the first five. Weapon moves also return the grip: where a handle goes in the right hand.",
              "skeletonID:id! name:text moves:texts style:" + choice(HumanMove.Style.self) + " speed:number fps:integer replace:flag", returns: "clips:records! grip:record"),
        .init("motion.check", .read, "Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints.",
              "skeletonID:id! clipID:id speed:number", returns: "clips:records!"),
        .init("materials.list", .materialRead, "Lists the materials in the project, one page at a time.", page,
              returns: "total:integer! materials:records!"),
        .init("images.list", .materialRead, "Lists the images in the project, one page at a time.", page,
              returns: "total:integer! images:records!"),
        .init("material.slots", .materialRead, "Lists the material in each slot of an object. An empty slot is null.", "id:id!",
              returns: "slots:ids!"),
        .init("material.add", .materialEdit, "Adds a material.", "materialID:id! name:text! settings:settings", returns: "materialID:id!"),
        .init("material.set", .materialEdit, "Renames a material or changes its settings.", "materialID:id! name:text settings:settings"),
        .init("material.copy", .materialEdit, "Makes a copy of a material.", "materialID:id! newMaterialID:id! name:text", returns: "materialID:id!"),
        .init("material.remove", .materialEdit, "Deletes a material that no object uses.", "materialID:id!"),
        .init("materials.removeUnused", .materialEdit, "Deletes every material that no object uses.", returns: "materialIDs:ids!"),
        .init("material.assign", .materialEdit, "Puts a material on an object.", "id:id! slot:integer materialID:id!"),
        .init("material.unassign", .materialEdit, "Empties a material slot of an object.", "id:id! slot:integer"),
        .init("material.texture", .materialEdit, "Uses an image that is already in the project as a texture.",
              "materialID:id! " + channel + " imageID:id! settings:settings"),
        .init("material.clearTexture", .materialEdit, "Removes a texture from a material.", "materialID:id! " + channel),
        .init("modifiers.list", .modifierRead, "Lists the modifiers of an object, first to last.", "id:id!", returns: "modifiers:records!"),
        .init("modifier.add", .modifierEdit, "Adds a modifier to an object.",
              "id:id! modifierID:id! kind:text! name:text enabled:flag index:integer settings:settings", returns: "modifierID:id!"),
        .init("modifier.set", .modifierEdit, "Changes a modifier. Settings that are left out stay as they are.",
              "id:id! modifierID:id! name:text enabled:flag settings:settings"),
        .init("modifier.move", .modifierEdit, "Moves a modifier to another place in the list.", "id:id! modifierID:id! index:integer!"),
        .init("modifier.remove", .modifierEdit, "Removes a modifier.", "id:id! modifierID:id!"),
        .init("modifier.apply", .modifierEdit, "Makes a modifier, and those above it, part of the mesh.", "id:id! modifierID:id!",
              returns: meshCounts),
        .init("graph.get", .modifierRead, "Lists the geometry nodes of an object.", "id:id!", returns: "nodes:records!"),
        .init("graph.mute", .modifierEdit, "Turns one geometry node off or on.", "id:id! nodeID:id! muted:flag!"),
        .init("graph.clear", .modifierEdit, "Removes the geometry nodes of an object.", "id:id!")
    ]

    private static let axis = "axis:" + choice(Axis3D.self)

    static let meshOperations: [Variant] = [
        .init("bevel", on: "edge", "Rounds or cuts off edges.", "width:number! segments:integer profile:number corner:" + choice(MeshBevelCorner.self)),
        .init("bridge", on: "edge", "Joins two open borders with new faces.", "twist:integer cuts:integer"),
        .init("clearSeam", on: "edge", "Removes seam marks."),
        .init("clearSharp", on: "edge", "Removes sharp marks."),
        .init("cut", on: "all", "Cuts along points on the surface.", "points:points! closed:flag through:flag direction:vector3"),
        .init("delete", on: "any", "Deletes parts of the mesh."),
        .init("dissolve", on: "edge", "Removes edges and joins the faces beside them."),
        .init("dissolveVertices", on: "vertex", "Removes points and joins the faces around them."),
        .init("extrude", on: "face", "Pulls faces out or pushes them in.", "distance:number! individual:flag"),
        .init("fill", on: "edge", "Closes an open border with a face."),
        .init("flipNormals", on: "face", "Turns faces inside out."),
        .init("inset", on: "face", "Makes smaller faces inside faces.", "thickness:number! depth:number"),
        .init("loopCut", on: "edge", "Adds rings of edges across a strip of faces.", "count:integer slide:number"),
        .init("markSeam", on: "edge", "Marks edges as seams for unwrapping."),
        .init("markSharp", on: "edge", "Marks edges as sharp."),
        .init("merge", on: "vertex", "Merges points into one."),
        .init("poke", on: "face", "Splits faces into triangles around their centers.", "offset:number"),
        .init("recalculateNormals", on: "any", "Points all faces outward."),
        .init("rotate", on: "any", "Turns part of a mesh, in scene space.", "degrees:number! axis:vector3 pivot:vector3"),
        .init("scale", on: "any", "Scales part of a mesh, in scene space.", "factors:vector3! pivot:vector3"),
        .init("shadeFlat", on: "face", "Shows faces flat."),
        .init("shadeSmooth", on: "face", "Shows faces smooth."),
        .init("shrinkFatten", on: "any", "Moves points along their normals.", "distance:number!"),
        .init("smooth", on: "any", "Evens out points.", "factor:number iterations:integer"),
        .init("sphere", on: "any", "Moves points toward a sphere.", "factor:number"),
        .init("spin", on: "face", "Sweeps faces around an axis.", axis + " degrees:number steps:integer"),
        .init("split", on: "edge", "Separates the faces along edges."),
        .init("subdivide", on: "face", "Divides faces into smaller ones.", "cuts:integer"),
        .init("translate", on: "any", "Moves part of a mesh, in scene space.", "offset:vector3! pivot:vector3"),
        .init("triangulate", on: "any", "Splits faces into triangles."),
        .init("uvProject", on: "face", "Projects texture coordinates onto faces.", "method:planar|box|cylindrical scale:number " + axis),
        .init("uvUnwrap", on: "all", "Unwraps texture coordinates.", "angleDegrees:number textureSize:integer paddingPixels:integer"),
        .init("weld", on: "vertex", "Merges points that are close together.", "distance:number")
    ] + MeshTool.allCases.map(Variant.init)

    static let modifiers: [Variant] = [
        .init("array", "Repeats the object.", "count:integer offset:vector3 rotationDegrees:vector3 scale:vector3"),
        .init("bevel", "Rounds edges or corners.",
              "width:number segments:integer filter:\(choice(BevelFilter.self)) angleDegrees:number points:flag profile:number corner:\(choice(MeshBevelCorner.self)) earlierCorners:flag"),
        .init("body", "Builds a round body around the edges.", "radius:number detail:integer smoothing:integer"),
        .init("boolean", "Adds, cuts out or keeps the overlap with another object.", "targetObject:id! booleanOp:union|difference|intersection"),
        .init("build", "Lets the faces appear one after another.",
              "progress:number seconds:number start:number order:\(choice(BuildSettings.Order.self)) \(axis) reversed:flag wholeParts:flag seed:integer"),
        .init("curve", "Bends the object along a curve.", "targetObject:id! \(axis) curveOffset:number rollDegrees:number stretch:flag"),
        .init("curveArray", "Repeats the object along a curve.",
              "targetObject:id! \(axis) spacing:\(choice(CurveArraySettings.Spacing.self)) count:integer distance:number gap:number curveOffset:number rollDegrees:number"),
        .init("decimate", "Reduces the number of faces.", "ratio:number preserveBoundaries:flag"),
        .init("displace", "Roughens the surface with noise.", "strength:number noiseScale:number octaves:integer seed:integer"),
        .init("follow", "Moves with another object, such as clothing with a body.",
              "targetObject:id manner:\(choice(FollowSettings.Manner.self)) smoothing:integer strength:number reach:number fit:text"),
        .init("hide", "Leaves out part of the mesh."),
        .init("mirror", "Mirrors the object.", "\(axis) weldCenter:flag weldTolerance:number bisect:flag"),
        .init("project", "Places pictures on the object as a projector would.",
              "source:id width:number aspect:number roll:number uvLayer:integer"),
        .init("relief", "Raises the surface by the brightness of a picture.",
              "image:id height:number level:number repeats:number direction:\(choice(PictureReliefSettings.Direction.self)) uvLayer:integer"),
        .init("remesh", "Rebuilds the surface with even faces.", "voxelSize:number maxResolution:integer"),
        .init("screw", "Sweeps the object around an axis.", "angleDegrees:number steps:integer screwOffset:number \(axis)"),
        .init("shrinkwrap", "Pulls the object onto another surface.",
              "targetObject:id! axis:x|y|z|none negativeDirection:flag bidirectional:flag surfaceOffset:number maxDistance:number strength:number"),
        .init("simpleDeform", "Twists, bends or tapers the object.",
              "deformMode:\(choice(SimpleDeformMode.self)) \(axis) angleDegrees:number factor:number"),
        .init("smooth", "Evens out the surface.", "factor:number iterations:integer"),
        .init("solidify", "Gives thin surfaces a thickness.", "thickness:number offset:number createRim:flag"),
        .init("span", "Bends the object between two others, like a cable.",
              "from:id to:id \(axis) leaving:\(choice(TrackAimAxis.self)) arriving:\(choice(TrackAimAxis.self)) stretch:flag bend:number sag:number roll:number"),
        .init("subdivide", "Makes the surface smooth and round.",
              "levels:integer viewportLevels:integer preserveBoundaries:flag pinBoundaryCorners:flag"),
        .init("transfer", "Copies surface data from another object.",
              "targetObject:id! transferChannel:uv|mask|normal|materialSlot maxDistance:number"),
        .init("triangulate", "Splits faces into triangles."),
        .init("waves", "Makes waves or ripples that move with time.",
              "shape:\(choice(WaveSettings.Shape.self)) up:\(choice(Axis3D.self)) center:id height:number length:number speed:number shift:number angle:number fade:number"),
        .init("weightedNormal", "Improves shading on large flat faces.",
              "normalMode:\(choice(WeightedNormalSettings.Mode.self)) normalWeight:number normalThreshold:number keepSharp:flag"),
        .init("weld", "Merges points that are close together.", "weldTolerance:number connectedOnly:flag"),
        .init("wireframe", "Turns edges into thin bars.", "thickness:number replaceOriginal:flag")
    ]

    static let materialSettings = Field.list("""
        baseColor:color metallic:number roughness:number normalScale:number occlusionStrength:number emissive:vector3 doubleSided:flag \
        clearcoat:number clearcoatRoughness:number sheenColor:vector3 sheenRoughness:number transmission:number ior:number dispersion:number \
        iridescence:number iridescenceThicknessNM:number surfacePattern:\(choice(ProceduralSurfacePattern.self)) patternScale:number \
        subsurface:number subsurfaceColor:vector3 alphaMode:opaque|mask|blend alphaCutoff:number
        """)
    static let textureSettings = Field.list("wrap:\(choice(SamplerWrap.self)) filter:\(choice(SamplerFilter.self))")

    private static let types: [String: String] = [
        "id": "A UUID as text. A script picks a new one for anything it creates.", "ids": "A list of UUIDs.",
        "text": "Text.", "texts": "A list of texts.", "number": "A finite number.", "integer": "A whole number.",
        "integers": "A list of whole numbers. Mesh parts count from 0 in the order of mesh.read.", "flag": "true or false.",
        "choice": "One of the listed values.", "vector3": "Three numbers: x, y, z. Y is up and lengths are in meters.",
        "quaternion": "Four numbers: x, y, z, w.", "color": "Four numbers from 0 to 1: red, green, blue, opacity.",
        "points": "One flat list of numbers: x, y, z, x, y, z and so on.",
        "settings": "Named settings. See meshOperations, modifiers, materialSettings and textureSettings.",
        "record": "An object with named values.", "records": "A list of objects with named values.",
        "f64x3": "Base64 of little-endian 64-bit floats, three for each point.",
        "f32x2": "Base64 of little-endian 32-bit floats, two for each corner.",
        "f32x4": "Base64 of little-endian 32-bit floats, four for each corner.",
        "u32": "Base64 of little-endian 32-bit unsigned integers.",
        "u32x2": "Base64 of little-endian 32-bit unsigned integers, two for each edge."
    ]

    /// Permissions a script can ask for.
    public static let permissions: [ExtensionPermission] = [.read, .edit, .meshRead, .meshEdit, .materialRead, .materialEdit,
                                                            .modifierRead, .modifierEdit, .tools]

    static let permissionByCommand = Dictionary(uniqueKeysWithValues: commands.map { ($0.name, $0.permission) })

    /// The checked-in copy is `Schemas/scripting-v1.json`.
    public static func description() -> Data {
        let value: [String: Any] = [
            "protocol": protocolVersion,
            "commands": commands.map(\.json),
            "model": ScriptingModel.json,
            "meshOperations": meshOperations.map(\.json),
            "modifiers": modifiers.map(\.json),
            "materialSettings": materialSettings.map(\.json),
            "textureSettings": textureSettings.map(\.json),
            "permissions": permissions.map(\.rawValue),
            "errors": ScriptError.Code.allCases.map(\.rawValue),
            "types": types,
            "limits": limits
        ]
        // Every value above is valid JSON, so this cannot fail.
        let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return (data ?? Data()) + Data("\n".utf8)
    }

    /// Checks that each command exists and is allowed, before any of it runs.
    /// Scripts, agents and any later client share this rule.
    public static func requireAllowed(_ names: [String], granted: Set<ExtensionPermission>) throws {
        for (index, name) in names.enumerated() {
            guard let permission = permissionByCommand[name] else {
                throw ScriptError(.unknownCommand, "There is no command '\(name.prefix(64))' in this version of MacPoly.", command: index)
            }
            if let permission, !granted.contains(permission) {
                throw ScriptError(.notPermitted, "'\(name)' needs the permission \(permission.rawValue).", command: index)
            }
        }
    }

    static let limits = ["batchCommands": AutomationRegistry.maxCommands, "messageBytes": AutomationRegistry.maxBytes,
                         "sessionCommands": ScriptSession.maxCommands, "vertices": AutomationRegistry.maxVertices]
}
