import Foundation

/// The things a script works with, and the command behind each of their
/// methods. Every language's library is generated from it, so a method has one
/// name and one meaning everywhere.
enum ScriptingModel {
    /// Fills one field of the command.
    struct Binding {
        enum Source: String {
            /// The ID of the thing itself, or of the object it belongs to.
            case own = "self", owner
            /// A new ID, for something the command creates.
            case new
            case argument
            /// Several fields that come from one of `values`.
            case value
        }
        let field: String
        let source: Source
        var argument: String?
        /// A concept or a group of settings. Nil when the argument has the type of the field.
        var type: String?
        /// The field takes a list of IDs.
        var isList = false
        /// The method needs it although the command does not.
        var isRequired = false

        /// `field`, `field=argument`, `field=argument:type`, `field=self`, `field=[self]`, `field=objects:[object]` or `+value`.
        init(_ text: Substring) {
            if text.hasPrefix("+") {
                field = String(text.dropFirst())
                source = .value
                return
            }
            isRequired = text.hasSuffix("!")
            let parts = (isRequired ? text.dropLast() : text).split(separator: "=", maxSplits: 1)
            var from = parts.count > 1 ? parts[1] : parts[0]
            field = String(parts[0].split(separator: ":")[0])
            if from.hasPrefix("[") {
                isList = true
                from = from.dropFirst().dropLast()
            }
            if parts.count > 1, let source = Source(rawValue: String(from)), source != .argument, source != .value {
                self.source = source
                return
            }
            let named = from.split(separator: ":", maxSplits: 1)
            source = .argument
            argument = String(named[0])
            if named.count > 1 {
                isList = named[1].hasPrefix("[")
                type = String(isList ? named[1].dropFirst().dropLast() : named[1])
            }
        }

        var json: [String: Any] {
            var item: [String: Any] = ["field": field, "from": source.rawValue]
            item["argument"] = argument
            item["type"] = type
            if isList { item["list"] = true }
            if isRequired { item["required"] = true }
            return item
        }
    }

    /// What a method gives back.
    enum Reply {
        case nothing
        /// The result of the command as it is.
        case result
        /// The thing with the new ID.
        case new(String)
        /// All pages of a list, or one list of records. Each thing comes with its name.
        case pages(String, in: String), list(String, in: String)
        /// The one thing in all pages with the name that the script gives.
        case named(String, in: String)
        case ids(String, in: String)
        case value(String)

        var json: [String: Any]? {
            switch self {
            case .nothing: nil
            case .result: ["kind": "result"]
            case .new(let type): ["kind": "new", "type": type]
            case .pages(let type, let field): ["kind": "pages", "type": type, "field": field]
            case .list(let type, let field): ["kind": "list", "type": type, "field": field]
            case .named(let type, let field): ["kind": "named", "type": type, "field": field]
            case .ids(let type, let field): ["kind": "ids", "type": type, "field": field]
            case .value(let type): ["kind": "value", "type": type]
            }
        }
    }

    struct Method {
        let name: String
        let command: String
        let summary: String
        let bindings: [Binding]
        let reply: Reply

        init(_ name: String, _ command: String, _ summary: String, _ bindings: String = "", returns reply: Reply = .nothing) {
            self.name = name
            self.command = command
            self.summary = summary
            self.bindings = bindings.split(separator: " ").map(Binding.init)
            self.reply = reply
        }

        var json: [String: Any] {
            var item: [String: Any] = ["name": name, "command": command, "summary": summary, "bindings": bindings.map(\.json)]
            item["returns"] = reply.json
            return item
        }
    }

    struct Concept {
        let name: String
        let summary: String
        /// What it is reached through. The scene has no owner.
        let owner: String?
        /// Whether it has its own ID. A mesh is known by its object.
        let hasID: Bool
        let methods: [Method]

        var json: [String: Any] {
            var item: [String: Any] = ["name": name, "summary": summary, "hasID": hasID, "methods": methods.map(\.json)]
            item["owner"] = owner
            return item
        }
    }

    static let concepts: [Concept] = [
        Concept(name: "scene", summary: "The project's scene, on a copy that belongs to this script.", owner: nil, hasID: false, methods: [
            Method("add", "object.add", "Adds a cube, plane, sphere, cylinder, cone, torus, circle or geoSphere. Each is 2 m wide.", "id=new meshID=new name primitive=shape", returns: .new("object")),
            Method("addSized", "object.add", "Adds a basic shape with this width, height and depth in meters. A plane and a circle have the height 0.", "id=new meshID=new name primitive=shape size!", returns: .new("object")),
            Method("addMesh", "mesh.add", "Adds an object with its own geometry.", "id=new meshID=new name +geometry", returns: .new("object")),
            Method("addMaterial", "material.add", "Adds a material.", "materialID=new name settings:materialSettings", returns: .new("material")),
            Method("addLight", "light.add", "Adds a light: directional, point, spot or area. It looks at the middle of the scene.", "id=new name kind! settings:lightSettings", returns: .new("object")),
            Method("addCamera", "camera.add", "Adds a camera that pictures use from then on. It looks at the middle of the scene.", "id=new name settings:cameraSettings", returns: .new("object")),
            Method("objects", "objects.list", "Every object, with its name.", returns: .pages("object", in: "objects")),
            Method("materials", "materials.list", "Every material, with its name.", returns: .pages("material", in: "materials")),
            Method("find", "objects.list", "The one object with this name.", returns: .named("object", in: "objects")),
            Method("findMaterial", "materials.list", "The one material with this name.", returns: .named("material", in: "materials")),
            Method("addCollection", "collection.add", "Adds a collection.", "collectionID=new name", returns: .new("collection")),
            Method("collections", "collections.list", "Every collection, with its name.", returns: .pages("collection", in: "collections")),
            Method("findCollection", "collections.list", "The one collection with this name.", returns: .named("collection", in: "collections")),
            Method("removeUnusedMaterials", "materials.removeUnused", "Deletes every material that no object uses."),
            Method("selection", "selection.get", "The selected objects. The last one is active.", returns: .ids("object", in: "ids")),
            Method("select", "selection.set", "Selects objects. The last one becomes active.", "ids=objects:[object]")
        ]),
        Concept(name: "object", summary: "A thing with a place in the scene.", owner: "scene", hasID: true, methods: [
            Method("read", "object.get", "Its name, position, rotation, scale and parent.", "id=self", returns: .result),
            Method("place", "object.transform", "Moves, turns or scales it. Parts that are left out stay as they are.", "id=self +place"),
            Method("lookAt", "object.lookAt", "Points it at a place. Lights and cameras shine and look there.", "id=self lookAt=point"),
            Method("changeLight", "light.set", "Changes a light. Settings that are left out stay as they are.", "id=self settings:lightSettings!"),
            Method("changeCamera", "camera.set", "Changes a camera. Settings that are left out stay as they are.", "id=self settings:cameraSettings!"),
            Method("rename", "object.rename", "Changes its name.", "id=self name"),
            Method("show", "object.visibility", "Shows or hides it in the view.", "ids=[self] visible"),
            Method("lock", "object.lock", "Locks it so that it cannot be changed, or unlocks it.", "ids=[self] locked"),
            Method("setCollection", "object.collection", "Moves it into a collection.", "ids=[self] collectionID=collection:collection"),
            Method("setParent", "object.parent", "Puts it under a parent without moving it.", "id=self parentID=parent:object"),
            Method("clearParent", "object.parent", "Takes it out of its parent without moving it.", "id=self"),
            Method("setMaterial", "material.assign", "Puts a material in the first slot.", "id=self materialID=material:material"),
            Method("clearMaterial", "material.unassign", "Empties the first material slot.", "id=self"),
            Method("modifiers", "modifiers.list", "Its modifiers, first to last, with their names.", "id=self", returns: .list("modifier", in: "modifiers")),
            Method("remove", "object.remove", "Deletes it and keeps its children.", "ids=[self]")
        ]),
        Concept(name: "mesh", summary: "The shape of an object.", owner: "object", hasID: false, methods: [
            Method("read", "mesh.read", "Its points and faces.", "id=owner", returns: .value("geometry")),
            Method("replace", "mesh.replace", "Gives it other points and faces.", "id=owner +geometry"),
            Method("reduce", "mesh.reduce", "Brings it down to a number of triangles. Vertex groups or bones named in protect keep more detail.",
                   "id=owner triangles! protect protection symmetric")
        ]),
        Concept(name: "modifier", summary: "A live change to an object's shape.", owner: "object", hasID: true, methods: [
            Method("rename", "modifier.set", "Changes its name.", "id=owner modifierID=self name!"),
            Method("enable", "modifier.set", "Turns it on or off.", "id=owner modifierID=self enabled!"),
            Method("move", "modifier.move", "Moves it to another place in the list, from 0.", "id=owner modifierID=self index"),
            Method("apply", "modifier.apply", "Makes it, and those above it, part of the mesh.", "id=owner modifierID=self"),
            Method("remove", "modifier.remove", "Removes it.", "id=owner modifierID=self")
        ]),
        Concept(name: "material", summary: "A named surface.", owner: "scene", hasID: true, methods: [
            Method("rename", "material.set", "Changes its name.", "materialID=self name!"),
            Method("change", "material.set", "Changes settings. The ones that are left out stay as they are.", "materialID=self settings:materialSettings!"),
            Method("setTexture", "material.texture", "Uses an image of the project as a texture.", "materialID=self channel imageID settings:textureSettings"),
            Method("clearTexture", "material.clearTexture", "Removes a texture.", "materialID=self channel"),
            Method("copy", "material.copy", "Makes a copy of it.", "materialID=self newMaterialID=new", returns: .new("material")),
            Method("remove", "material.remove", "Deletes it. No object may use it.", "materialID=self")
        ]),
        Concept(name: "collection", summary: "A named group of objects.", owner: "scene", hasID: true, methods: [
            Method("rename", "collection.set", "Changes its name.", "collectionID=self name!"),
            Method("show", "collection.set", "Shows or hides its objects in the view.", "collectionID=self visible!"),
            Method("lock", "collection.set", "Locks its objects so that they cannot be changed, or unlocks them.", "collectionID=self locked!"),
            Method("setParent", "collection.set", "Puts it inside another collection.", "collectionID=self parentCollectionID=parent:collection!")
        ])
    ]

    /// Values without an identity: the name a script uses, and the field it fills.
    /// Libraries turn geometry into the buffers of `mesh.add`.
    static let values: [String: [String: String]] = [
        "place": ["position": "translation", "rotation": "rotation", "degrees": "degrees", "scale": "scale"],
        "geometry": ["points": "positions", "faces": "counts indices"]
    ]

    /// Commands behind the methods that are generated for each kind: `mesh.bevel(…)` and `object.addBevel(…)`.
    static let byKind = ["mesh.edit": "meshOperations", "modifier.add": "modifiers"]

    /// Commands that scripts use only by their own name.
    static let plain: Set<String> = ["capabilities", "property.get", "property.set", "mesh.positions", "images.list", "material.slots",
                                     "graph.get", "graph.mute", "graph.clear",
                                     "mesh.layers", "mesh.addLayer", "mesh.setLayer", "mesh.removeLayer", "mesh.paintColors", "mesh.fillColors", "palette.get", "palette.edit", "physics.refine", "textures.combine", "textures.bake", "textures.bakeLight", "textures.bakePointLight", "textures.removeLight", "rigs.list", "rig.get",
                                     "rig.remove", "rig.lockBone", "rig.getWeights", "rig.setWeights", "rig.reduceBones", "rig.parentBone", "rig.mirrorBone", "rig.group", "rig.removePose", "rig.matchIK", "rig.removeIK",
                                     "rig.driveShape", "character.add", "character.hair", "character.blink", "character.face", "character.dress", "character.strap", "character.hands", "character.ruffle", "character.moves", "character.gun", "animal.add", "animal.shape", "animal.moves", "motion.check", "motion.transfer",
                                     "object.attachToBone", "object.pickUp", "object.letGo", "object.detachFromBone",
                                     "key.move", "key.scale", "key.handle", "key.remove", "curve.edit", "marker.edit", "clip.set",
                                     "composite.get", "composite.look", "composite.add", "composite.set", "composite.source", "composite.edit",
                                     "volume.add", "volume.set", "volume.emitter", "volume.obstacle", "volume.removeSource",
                                     "objects.set", "objects.material", "objects.modifier", "scene.arrange",
                                     "particles.set", "particles.remove", "force.add", "force.set", "force.remove",
                                     "shatter.break", "shatter.set", "shatter.restore"]

    static var json: [String: Any] {
        ["concepts": concepts.map(\.json), "values": values, "byKind": byKind, "plain": plain.sorted()]
    }
}
