import Foundation
import PolyCore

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
            case "points", "numbers", "sizeCurve", "colorCurve": ["type": "array", "items": ["type": "number"]]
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
    /// Which keys a command works on. Without any of these, all keys of the clip.
    private static let keys = " clipID:id ownerID:id curves:texts keys:ids fromFrame:number toFrame:number"
    private static let channel = "channel:" + choice(TextureMapSlot.self) + "!"

    static let commands: [Command] = [
        .init("capabilities", nil, "Lists what this build of MacPoly supports.",
              returns: "operations:texts! properties:texts! meshOperations:texts! modifiers:texts! limits:record! geometry:record! events:texts!"),
        .init("objects.list", .read, "Lists the objects in the project, one page at a time.", page,
              returns: "total:integer! objects:records!"),
        .init("object.get", .read, "Reads one object's name, position, rotation, scale and parent.", "id:id!",
              returns: "id:id! name:text! translation:vector3! rotation:quaternion! degrees:vector3! scale:vector3! visible:flag! meshID:id parentID:id"),
        .init("object.add", .edit, "Adds a basic shape around its origin. size is its width, height and depth in meters, with the height 0 for a plane or circle. Without it each is 2 m wide, and a cube, sphere, cylinder or cone is 2 m high. A torus is 2.5 m wide and 0.5 m high.",
              "id:id! meshID:id! name:text! primitive:cube|plane|sphere|cylinder|cone|torus|circle|geoSphere! size:vector3", returns: "id:id! meshID:id! name:text!"),
        .init("object.rename", .edit, "Renames an object.", "id:id! name:text!"),
        .init("object.transform", .edit, "Moves, turns or scales an object. Values replace the current ones. degrees turn it around x, y and z, and rotation is a quaternion: give one of them.",
              "id:id! translation:vector3 rotation:quaternion degrees:vector3 scale:vector3"),
        .init("object.parent", .edit, "Puts an object under a parent, or takes it out when there is no parent.",
              "id:id! parentID:id preserveWorld:flag"),
        .init("object.visibility", .edit, "Shows or hides objects in the view.", "ids:ids! visible:flag!"),
        .init("object.lock", .edit, "Locks objects so that they cannot be changed, or unlocks them.", "ids:ids! locked:flag!"),
        .init("object.collection", .edit, "Moves objects into a collection.", "ids:ids! collectionID:id!"),
        .init("objects.set", .edit, "Sets the same values on many objects. Settings that are left out stay as they are on each. Objects without that part are named in skipped.",
              "ids:ids! visible:flag renderVisible:flag locked:flag part:place|light|camera settings:settings", returns: "ids:ids! skipped:ids!"),
        .init("objects.material", .materialEdit, "Puts a material on many objects, or changes the materials they have. A material changes on every object that uses it.",
              "ids:ids! slot:integer materialID:id settings:settings", returns: "ids:ids! skipped:ids!"),
        .init("objects.modifier", .modifierEdit, "Changes one kind of modifier on many objects. Index counts from 0 among those of that kind.",
              "ids:ids! kind:text! index:integer enabled:flag settings:settings", returns: "ids:ids! skipped:ids!"),
        .init("scene.arrange", .edit, "Orders, groups and parents rows of the scene list: before or after another row, or inside a collection or object. Nothing moves in the scene.",
              "ids:ids collectionIDs:ids place:before|after|inside! toObjectID:id toCollectionID:id"),
        .init("object.remove", .edit, "Deletes objects and keeps their children.", "ids:ids!"),
        .init("collections.list", .read, "Lists the collections in the project, one page at a time.", page,
              returns: "total:integer! collections:records!"),
        .init("collection.add", .edit, "Adds a collection, inside another one if you name it.",
              "collectionID:id! name:text! parentCollectionID:id", returns: "collectionID:id! name:text!"),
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
              returns: "id:id! meshID:id! name:text!"),
        .init("mesh.replace", .meshEdit, "Replaces the geometry of an object.", "id:id! " + buffers, returns: meshCounts),
        .init("mesh.positions", .meshEdit, "Moves the points of a mesh without changing its faces.", "id:id! positions:f64x3!"),
        .init("mesh.edit", .meshEdit, "Runs one mesh operation, such as extrude or bevel, on part of a mesh. Pick the part in words with part. " + PartWords.help,
              "id:id! operation:text! part:text vertices:integers edges:integers faces:integers target:all|result settings:settings",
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
        .init("mesh.paintColors", .meshEdit, "Paints the colors that a mesh carries itself, along a line of places on its surface in world meters. No image or UV map is needed. Colors are linear. paletteColor names a color of the palette instead. wholeFaces gives each face one flat color.",
              "id:id! positions:f64x3! radius:number! color:vector3 strength:number hardness:number mode:paint|erase|smooth wholeFaces:flag mirror:flag faces:integers paletteColor:text",
              returns: "corners:integer!"),
        .init("mesh.fillColors", .meshEdit, "Fills a mesh, or some of its faces, with one linear color.", "id:id! color:vector3! faces:integers"),
        .init("physics.refine", .meshEdit, "Splits the faces of cloth or a soft body that has too few to bend.", "id:id!", returns: "faces:integer!"),
        .init("light.add", .edit, "Adds a light. The strength of a directional light is in lux and starts at 5. A point light starts at 50 and a spot at 80, in candela. An area light starts at 18, and is 2 m by 1.5 m.",
              "id:id! name:text! kind:" + AutomationStage.lightKinds.joined(separator: "|") + "! translation:vector3 lookAt:vector3 settings:settings", returns: "id:id! name:text!"),
        .init("light.set", .edit, "Changes a light. Settings that are left out stay as they are.", "id:id! settings:settings!"),
        .init("camera.add", .edit, "Adds a camera. Pictures use it from then on, unless active is false.",
              "id:id! name:text! translation:vector3 lookAt:vector3 active:flag settings:settings", returns: "id:id! name:text!"),
        .init("camera.set", .edit, "Changes a camera, or makes it the one that pictures use. Settings that are left out stay as they are.", "id:id! active:flag settings:settings"),
        .init("object.lookAt", .edit, "Points a light or a camera at a place. Other objects turn the side to it that faces away from you in the front view.", "id:id! lookAt:vector3!"),
        .init("volume.add", .edit, "Adds a box of smoke, fire or fog, on the ground unless you place it. Fog shows at once. Smoke and fire need an emitter and the tool volume_bake.",
              "id:id! name:text! kind:\(choice(SceneVolume.Kind.self))! translation:vector3 settings:settings", returns: "id:id! name:text!"),
        .init("volume.set", .edit, "Changes smoke, fire or fog. Settings that are left out stay as they are. With a new size, keep names sides of the box that stay in place.",
              "id:id! kind:\(choice(SceneVolume.Kind.self)) keep:texts settings:settings"),
        .init("volume.emitter", .edit, "Lets a mesh give off smoke or fire, or changes how it does.", "id:id! sourceID:id! enabled:flag settings:settings"),
        .init("volume.obstacle", .edit, "Lets smoke or fire flow around a mesh.", "id:id! sourceID:id! enabled:flag"),
        .init("volume.removeSource", .edit, "Takes a mesh out of the emitters and obstacles of smoke or fire.", "id:id! sourceID:id!"),
        .init("particles.set", .edit, "Lets a mesh give off particles, or changes them. A starter sets everything at once, and settings change it further.",
              "id:id! starter:\(choice(ParticleStarter.self)) settings:settings"),
        .init("particles.remove", .edit, "Stops a mesh from giving off particles.", "id:id!"),
        .init("force.add", .edit, "Adds wind, a vortex, an attraction or turbulence. With nearID it stands beside that object, and wind blows toward it.",
              "id:id! name:text! kind:\(choice(ForceField.Kind.self))! nearID:id settings:settings", returns: "id:id!"),
        .init("force.set", .edit, "Changes a force, or turns an empty object into one.", "id:id! kind:\(choice(ForceField.Kind.self)) settings:settings"),
        .init("force.remove", .edit, "Makes a force a plain empty object again.", "id:id!"),
        .init("shatter.break", .meshEdit, "Breaks a closed mesh into solid pieces that are ready for physics, and hides the original.", "id:id! settings:settings",
              returns: "pieces:ids! mass:number! strength:number neededStrength:number warning:text"),
        .init("shatter.set", .edit, "Changes the strength or the mass of shattered pieces that hold together. Name a piece or the original.", "id:id! settings:settings!"),
        .init("shatter.restore", .edit, "Deletes the pieces and brings the original back as it was.", "id:id!", returns: "id:id!"),
        .init("rigs.list", .read, "Lists the armatures in the project.", returns: "rigs:records!"),
        .init("object.attachToBone", .edit, "Puts objects on a bone, such as a sword in a hand. They stay where they are, move onto the bone when place is bone, or go into the closed hand when place is hand.",
              "ids:ids! skeletonID:id! boneID:id! place:keep|bone|hand clipID:id frame:integer", returns: "notes:texts!"),
        .init("object.pickUp", .edit, "Lets a bone take objects from a frame on.",
              "ids:ids! skeletonID:id! boneID:id! place:keep|bone|hand clipID:id frame:integer", returns: "notes:texts!"),
        .init("object.letGo", .edit, "Lets go of objects from a frame on. They stay where they are at that frame.", "ids:ids! clipID:id frame:integer", returns: "notes:texts!"),
        .init("object.detachFromBone", .edit, "Takes objects off their bone for the whole animation, and leaves them where they are at the frame.",
              "ids:ids! clipID:id frame:integer", returns: "notes:texts!"),
        .init("rig.get", .read, "Lists the bones, bone groups, saved poses, IK chains and driven shapes of an armature.", "skeletonID:id!",
              returns: "name:text! bones:records! groups:records! poses:records! ik:records! shapes:records!"),
        .init("rig.remove", .edit, "Deletes an armature. Meshes bound to it keep their shape.", "skeletonID:id!"),
        .init("rig.lockBone", .edit, "Protects the weights of a bone from changes, or frees them.", "skeletonID:id! boneID:id! locked:flag!"),
        .init("rig.getWeights", .read, "Reads which bones move each point of a mesh. joints and weights hold four numbers for each point, in the order of mesh.read, and joints counts the bones from 0. When points follow more than four bones, moreJoints and moreWeights hold four more numbers for each point.", "id:id!",
              returns: "skeletonID:id! bones:ids! joints:u32! weights:f32x4! moreJoints:u32 moreWeights:f32x4"),
        .init("rig.setWeights", .edit, "Sets exact weights in the form that rig.getWeights gives. indices names some points, counted from 0, and the others keep theirs. Without it there are weights for every point. moreJoints and moreWeights are for points with five to eight bones, and leaving them out gives each point up to four.",
              "id:id! skeletonID:id! bones:ids! joints:u32! weights:f32x4! moreJoints:u32 moreWeights:f32x4 indices:u32", returns: "changed:integer!"),
        .init("rig.reduceBones", .edit, "Takes bones away for a game, in one undo step. What they pulled on goes to the bones around them that move most alike, and every clip keeps its look. Without count, all the bones that are named go. With count, at most that many of them stay, and MacPoly removes the ones that show the least. "
                  + "shift says how far the surface moves at most, in meters, and is missing when no clip moves the armature. Bones that a goal, a grip or an attached object needs are refused.",
              "skeletonID:id! bones:ids! count:integer", returns: "before:integer! after:integer! points:integer! removed:records! shift:record notes:texts! summary:text!"),
        .init("rig.parentBone", .edit, "Puts a bone under another bone without moving it. Leave parentBoneID out for a root bone.",
              "skeletonID:id! boneID:id! parentBoneID:id"),
        .init("rig.mirrorBone", .edit, "Copies a bone and those below it to the other side.", "skeletonID:id! boneID:id!", returns: "bones:records!"),
        .init("rig.group", .edit, "Changes the groups that color and hide bones for the person who poses. ready adds groups for body, arms, legs and more next to the ones that are there, colors gives groups their colors while none has one, showAll shows every bone, and add, update and remove work on one group. bones replaces what is in the group. Hidden bones keep working.",
              "skeletonID:id! operation:add|update|remove|ready|colors|showAll groupID:id name:text bones:ids groupColor:" + choice(BoneGroupColor.self) + "|none visible:flag", returns: "groups:records!"),
        .init("rig.removePose", .edit, "Deletes a saved pose.", "skeletonID:id! poseID:id!"),
        .init("rig.matchIK", .edit, "Hands bones over to IK (value 1) or back to their own turns (value 0) without a jump.", "skeletonID:id! ikID:id! value:number"),
        .init("rig.removeIK", .edit, "Removes an IK chain.", "skeletonID:id! ikID:id!"),
        .init("rig.driveShape", .edit, "Lets the turn of a bone bring in a shape. Without a rotation, the bone's present pose brings it in fully. Set enabled to false to stop.",
              "skeletonID:id! id:id! shapeKeyID:id! boneID:id rotation:quaternion falloffDegrees:number value:number enabled:flag"),
        .init("character.add", .edit, "Adds a character with bones, weights, colors and ready moves. Its feet stay flat and do not slide. The detail goes from lowPoly, about 820 triangles, to highest, with separate fingers and about 250,000. The face gets shape keys with the names of ARKit, such as eyeBlinkLeft and jawOpen, unless expressions is false, and blinks by itself unless blinks is false. The faceStyle anime gives a drawn face on a grown-up body, which character.face can shape. From medium detail on, hands is full, with a bone for every finger joint, unless you choose simple. Colors are linear.",
              "id:id! skeletonID:id! name:text! build:" + choice(CharacterBody.Build.self) + " height:number head:number legs:number width:number detail:" + choice(CharacterBody.Detail.self) + " faceStyle:" + choice(FaceShape.Style.self) + " skin:color hair:color top:color bottom:color shoes:color eyes:color lips:color belt:color eyeWhites:color pupils:color brows:color mouth:color nails:color hands:full|simple handSize:number fingerLength:number fingerThickness:number knuckles:number nailLength:number expressions:flag blinks:flag "
                  + "translation:vector3 turnDegrees:number moves:texts style:" + choice(HumanMove.Style.self) + " speed:number fps:integer",
              returns: "id:id! name:text! skeletonID:id! clips:records! expressions:texts! grip:record gunGrip:records"),
        .init("character.hair", .edit, "Gives a character hair that follows its head and goes out to games with it, or changes hair that this command made. Use the ID of that hair to change it. Leave out what should stay. "
                  + "Locks are solid and suit low-poly characters, cards are strips with a picture of strands, and strands are fine hairs for pictures, which games do not get. Color is linear. "
                  + "\(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) are drawn in layers of pointed locks and braids. The reply lists their layers, and layers changes them: {name, rename, like, remove, kind: locks, braid or bow, guides, traced, mirrored, ribbon, seed, "
                  + HairLayerSetting.all.map(\.key).joined(separator: ", ") + "}. A new name makes a layer from guides, or from the layer named in like. "
                  + "Braids and long locks get bones of their own. swing goes from 0, fixed to the head, to 1, and stiffness from 0, loose, to 1, springy. overEyes is how much of the eyes the hair may cover: at 0 every lock ends above them or bends around them, also on a head with other eyes, and 1 lets it fall as drawn. A new drawn style has 0.3. shineHeight is how high the band of light runs, from 0 over the fringe to 1 near the top, shineStrength how bright it is, from 0 like the hair to 1 white, and darkness how dark gaps, roots and undersides are, from 0 like the hair to 1 black. The band is as wide as shine says in each layer, and gaps opens dark gaps between its locks. ribbonColor colors the ribbons. Drawn hair starts with clean tones and ink lines, which material settings can change. "
                  + "A guide is a list of points [x, y, z] from root to tip. 1 is the height of the head, 0 its middle, x goes to its left, y up and z to the face. "
                  + "To draw hair after a picture, say in picture where its head stands: {center: [x, y] in pixels from the upper left corner, size: pixels from chin to crown, turn, nod, lean in degrees}. Then traced takes lines over the picture instead of guides, with points [x, y], [x, y, lift] or [x, y, lift, depth]. "
                  + "They lie lift over the skin, 0.1 unless given, or at a depth toward whoever looks, counted from the middle of the head, for hair that hangs free. "
                  + HairLayerSetting.all.map { "\($0.key): \($0.words)" }.joined(separator: " "),
              "id:id! skeletonID:id! style:" + HairStyle.styleNames.joined(separator: "|") + " finish:" + choice(HairStyle.Finish.self) + " length:number volume:number parting:number curl:number mess:number density:number seed:integer color:color layers:records picture:settings swing:number stiffness:number overEyes:number shineHeight:number shineStrength:number darkness:number ribbonColor:color",
              returns: "id:id! triangles:integer! layers:records swing:number stiffness:number overEyes:number shineHeight:number shineStrength:number darkness:number"),
        .init("character.face", .edit, "Shapes the face of a character that was added with faceStyle anime, or gives it a look. Changes made by hand stay. Each setting goes from -1 to 1, and 0 is the plain style. "
                  + "The settings are \(FaceShape.Setting.allCases.map(\.rawValue).joined(separator: ", ")). A preset is a face to start from, and the settings change it further. What is not named stays, unless reset or a preset is given. The amount of a look goes from 0 to 1.",
              "id:id! preset:" + choice(FaceShape.Preset.self) + " settings:settings look:" + choice(FaceLook.self) + " amount:number reset:flag", returns: "id:id! look:text! settings:record!"),
        .init("character.blink", .edit, "Lets a face blink by itself about every four seconds, or stops it with enabled set to false. The mesh needs a shape that closes the eyes, with blink in its name. New characters blink already.",
              "id:id! enabled:flag", returns: "id:id! enabled:flag!"),
        .init("character.ruffle", .edit, "Gathers cloth into folds around a character: a layered skirt at the waist, a frilled collar at the neck, puffed sleeves, or cuffs at the wrists. It fits every body and its clothes, and moves with the bones. Put clothes on first. Use the ID of a ruffle to change it, and leave out what should stay. "
                  + "Settings: style (\(RuffleStyle.allCases.map(\.rawValue).joined(separator: ", ")), a finished look to begin with), layers (1 to 8), \(Ruffle.numbers.map { "\($0.key) (\($0.range.lowerBound.formatted()) to \($0.range.upperBound.formatted()))" }.joined(separator: ", ")), edge (\(Ruffle.Edge.allCases.map(\.rawValue).joined(separator: ", "))), "
                  + "print (\(ClothPrint.allCases.map(\.rawValue).joined(separator: ", "))), symbols (texts such as heart 1 -20 0.5 0.8 for the symbol, its tier, angle, height and size), stitches (true or false), bloomers (true or false, short ones under a skirt that keep hips and upper thighs covered), color and trim (linear red, green, blue), seed, and triangles as a limit, where 0 takes it away.",
              "id:id! skeletonID:id! place:" + choice(Ruffle.Place.self) + " settings:settings", returns: "id:id! triangles:integer!"),
        .init("character.hands", .edit, "Poses the fingers of a character with full hands, or closes them around the object gripID until each finger touches it. pose is blended with toward by amount, from 0 to 1. curl, spread and thumb go on top, from -1 to 1. "
                  + "Without a clip the pose holds in the still pose and in every clip that moves these fingers. With a clip and a frame it sets one key. With gripID the palm goes to the object first: what a hand carries settles into it and keeps its direction, and to anything else the hand moves with its arm. The pose hip lays the palm on the side of the waist, in the clip, or in the still pose without one. wrist false moves only the fingers. grasp says how to hold gripID: pinch between the tips of thumb and index finger, between with index and middle finger, around with the whole hand, or auto, which pinches what is thinner than about a centimeter. With a pinch, curl and spread move only the free fingers.",
              "skeletonID:id! side:left|right|both pose:" + choice(HandPose.Ready.self) + " toward:" + choice(HandPose.Ready.self) + " amount:number curl:number spread:number thumb:number gripID:id grasp:" + choice(HandGrasp.self) + " wrist:flag clipID:id frame:integer",
              returns: "touching:records! clips:texts! notes:texts!"),
        .init("character.dress", .edit, "Dresses a character in clothes that fit its body, bend with it and go out to games with it. Name an outfit, or pieces: \(Garment.Kind.allCases.map(\.rawValue).joined(separator: ", ")). "
                  + "What it wears already stays on, unless replace is true. The settings change the pieces that are named, or all it wears. bootShape heeled gives boots a block heel, a slim ankle and a worn toe. shirtShape blouse gives a shirt a tucked hem and gathered button front. Colors are linear.",
              "skeletonID:id! outfit:" + choice(Outfit.self) + " pieces:texts takeOff:texts looseness:number length:number sleeves:number bootShape:" + choice(Garment.BootShape.self) + " shirtShape:" + choice(Garment.ShirtShape.self) + " color:color trim:color triangles:integer replace:flag",
              returns: "pieces:records! triangles:integer!"),
        .init("character.strap", .edit, "Puts belts, straps, cuffs and boot lacing on a character, over its clothes. They bend with it and go out to games with it. Dress it first. "
                  + "strapSet adds a ready set. strap adds one strap, or changes the one that id names; an unused id becomes the new strap's. What is left out stays. remove takes off that strap, or all. "
                  + "strap is {name, form, part, height, span, sweep, tilt, lean, turn, points, closed, width, thickness, edge, overlap, holes, stitched, eyelets, bow, panels, dip, fittings, leather, metal, thread, detail}. "
                  + "form is \(Strap.Form.allCases.map(\.rawValue).joined(separator: " or ")). part is \(Strap.Part.allCases.map(\.rawValue).joined(separator: ", ")). height goes from 0 to 1 up the part. "
                  + "span 0 goes around the part, and more goes up along it, which a lacing needs. Over a shoulder, span is how far down both ends reach. sweep 360 closes, and fewer degrees leave a strap open around turn. "
                  + "A corset has panels, and dip is how far its lower edge comes to a point in front. The width of a corset or a sole is its height. turn is where it closes, in degrees from the front toward the left. Sizes are in meters. "
                  + "fittings are {kind, place, size, count, spacing}, with place from 0 to 1 along the strap and kind \(Strap.Fitting.Kind.allCases.map(\.rawValue).joined(separator: ", ")). "
                  + "Colors look like #6b4a2f. Each hanging piece turns on a bone of its own, named under hooks.",
              "skeletonID:id! id:id strapSet:" + choice(StrapSet.self) + " strap:settings remove:flag", returns: "straps:records! triangles:integer!"),
        .init("character.moves", .edit, "Gives an armature of a person ready moves, worked out for its own legs: \(HumanMove.allCases.map(\.rawValue).joined(separator: ", ")). Leave moves out for the first five. The clip of sitDown stays seated, and its seat is how high a chair has to be and how far behind, in meters. Weapon moves also return the grip: where a handle goes in the right hand. Gun moves return gunGrip: how the gun lies in the hand and where its parts are, in meters.",
              "skeletonID:id! name:text moves:texts style:" + choice(HumanMove.Style.self) + " speed:number fps:integer replace:flag", returns: "clips:records! grip:record gunGrip:records"),
        .init("character.gun", .edit, "Makes a rifle or a pistol that fits a character, puts it in its right hand and writes its moves: ready, aim, fire, reload and run. The bolt or slide and the magazine move in the clips. "
                  + "Give three new IDs: for the gun, its bolt or slide, and its magazine. A gun of this kind in the hand is used again, and a gun of the other kind is hidden.",
              "skeletonID:id! ids:ids! gun:" + choice(HumanGun.self) + "! moves:texts style:" + choice(HumanMove.Style.self) + " speed:number fps:integer replace:flag",
              returns: "gunID:id! boltID:id! magazineID:id! isNew:flag! hidden:ids! clips:records!"),
        .init("animal.add", .edit, "Adds a four-legged animal with bones, weights, colors and moves. The dog, the horse and the deer are one body with other numbers, so set some to get another animal. Lengths are shares of the shoulder height, and angles are in degrees. Colors are linear.",
              "id:id! skeletonID:id! name:text! animal:" + choice(AnimalBody.Kind.self) + " height:number length:number legs:number neck:number neckAngle:number head:number headAngle:number snout:number ears:number tail:number tailWidth:number tailAngle:number width:number cannon:number "
                  + "hooves:flag mane:flag antlers:flag coat:color belly:color hair:color feet:color nose:color eyes:color earFur:color horn:color translation:vector3 turnDegrees:number moves:texts speed:number fps:integer",
              returns: "id:id! name:text! skeletonID:id! clips:records!"),
        .init("animal.shape", .edit, "Changes the shape, size or colors of an animal from animal.add. What you leave out stays. Naming an animal starts from its usual numbers. The place, the bones, the materials and the clips stay, and its moves are made again for the new legs.",
              "id:id! animal:" + choice(AnimalBody.Kind.self) + " height:number length:number legs:number neck:number neckAngle:number head:number headAngle:number snout:number ears:number tail:number tailWidth:number tailAngle:number width:number cannon:number "
                  + "hooves:flag mane:flag antlers:flag coat:color belly:color hair:color feet:color nose:color eyes:color earFur:color horn:color", returns: "id:id!"),
        .init("animal.moves", .edit, "Gives an animal from animal.add its moves, worked out for its own legs: \(AnimalMove.allCases.map(\.rawValue).joined(separator: ", ")). Leave moves out for all of them.",
              "skeletonID:id! name:text moves:texts speed:number fps:integer replace:flag", returns: "clips:records!"),
        .init("motion.check", .read, "Tells how fast a game has to move the character in each clip, and finds sliding feet, loops that jump, flights that fall too fast or too slowly, and gaps at joints.",
              "skeletonID:id! clipID:id speed:number", returns: "clips:records!"),
        .init("motion.transfer", .edit, "Brings a clip of one armature to another with other proportions, bone names or rest pose. Planted feet stay planted. Bones are matched on their own. Correct them with bones and sourceBones, one for one.",
              "skeletonID:id! sourceSkeletonID:id! clipID:id! name:text tempo:" + choice(MotionTransferSettings.Tempo.self) + " travel:" + choice(MotionTransferSettings.Travel.self)
                  + " facesForward:flag plantFeet:flag loops:flag startFrame:integer endFrame:integer fps:integer bones:ids sourceBones:ids stillBones:ids replace:flag",
              returns: "clipID:id! name:text! frames:integer! fps:integer! loops:flag! speed:number! feetPlanted:flag! matches:records! findings:texts! notes:texts!"),
        .init("key.move", .edit, "Moves keys in time by frames, and in value by an amount. Rotation counts in degrees. Choose keys by owner, curve, ID or frames, or leave all of these out for the whole clip.",
              "frames:number value:number axes:integers" + keys),
        .init("key.scale", .edit, "Stretches the time between keys about a frame that stays in place. A factor of 2 is half the speed.",
              "pivotFrame:number! factor:number!" + keys),
        .init("key.handle", .edit, "Turns the curve handle on one side of one key. The slope is units a second, and the weight is the share of the segment it spans.",
              "side:incoming|outgoing! slope:number! axis:integer weight:number aligned:flag" + keys),
        .init("key.remove", .edit, "Deletes keys. Choose them by owner, curve, ID or frames.", String(keys.dropFirst())),
        .init("curve.edit", .edit, "Sets, copies, cuts or duplicates keys, eases them, or changes what a curve does between and outside its keys. "
                  + "insert puts a key at frame on one curve, or on a channel of its owner: position, rotation, scale or a single value such as lightIntensity.",
              "operation:" + AutomationAnimation.curveOperations.joined(separator: "|") + "!" + keys + " frame:number value:number vector:vector3 channel:position|rotation|scale|" + choice(AnimatedChannel.self) + " boneID:id elementID:id key:text "
                  + "interpolation:" + choice(InterpolationMode.self) + " ease:none|" + choice(KeyEaseCurve.Shape.self) + " direction:" + choice(KeyEaseCurve.Direction.self)
                  + " frames:number toTimeFrame:number toClipID:id toObjectID:id extrapolation:" + choice(TrackExtrapolation.self)
                  + " kind:" + curveModifiers.map(\.name).joined(separator: "|") + " settings:settings",
              returns: "skipped:texts!"),
        .init("marker.edit", .edit, "Adds, changes or removes a timeline marker. From a marker with a camera on, the shot uses that camera.",
              "operation:add|update|remove! markerID:id! clipID:id name:text frame:number cameraID:id clearCamera:flag"),
        .init("clip.set", .edit, "Renames a clip or changes its first and last frame. A loop key right after the end moves along.",
              "clipID:id name:text startFrame:integer endFrame:integer"),
        .init("composite.get", .read, "Lists the steps that finish renders: color, glow, masks and blending. Each node comes with its settings and place.",
              returns: "usedInRenders:flag! nodes:records! links:records! outputID:id colors:" + choice(CompositeTone.self) + "!"),
        .init("composite.look", .edit, "Replaces the compositing with a ready look and uses it in renders, unless that was switched off. Object in Color keeps the color of the given objects. "
                  + "Looks with distance start that many meters from the camera, or 5.",
              "look:" + choice(CompositeLook.self) + "! objectIDs:ids distance:number"),
        .init("composite.add", .edit, "Adds a step where it has an effect right away: after one node, or before the finished picture. With fromID only that node is connected to it. "
                  + "compositeOperations lists the operations and their settings.",
              "nodeID:id! operation:" + AutomationCompositing.variants.map(\.name).joined(separator: "|") + "! name:text settings:settings objectIDs:ids materialIDs:ids afterID:id fromID:id x:number y:number",
              returns: "nodeID:id!"),
        .init("composite.set", .edit, "Changes a step. Settings that are left out stay as they are. objectIDs and materialIDs choose what a mask covers.",
              "nodeID:id! name:text settings:settings objectIDs:ids materialIDs:ids x:number y:number"),
        .init("composite.source", .edit, "Chooses what a source or mask reads: an image of the project, or a render by another camera, scene or view layer. Without any, the shot.",
              "nodeID:id! name:text sceneID:id viewLayerID:id cameraID:id imageID:id"),
        .init("composite.edit", .edit, "Connects, copies, mutes or removes steps, chooses the finished picture, or decides whether renders use the compositing. "
                  + "colorsLikeScene gives the picture the exposure and tone mapping of the scene, colorsAsInFile leaves the colors of images as they are. "
                  + "connect goes from fromID to nodeID, and disconnect without input frees every input.",
              "operation:" + AutomationCompositing.operations.joined(separator: "|") + "! nodeID:id fromID:id input:text newNodeID:id"),
        .init("materials.list", .materialRead, "Lists the materials in the project, one page at a time.", page,
              returns: "total:integer! materials:records!"),
        .init("images.list", .materialRead, "Lists the images in the project, one page at a time.", page,
              returns: "total:integer! images:records!"),
        .init("material.slots", .materialRead, "Lists the material in each slot of an object. An empty slot is null.", "id:id!",
              returns: "slots:ids!"),
        .init("material.add", .materialEdit, "Adds a material.", "materialID:id! name:text! settings:settings", returns: "materialID:id! name:text!"),
        .init("material.set", .materialEdit, "Renames a material or changes its settings. materials.list shows the IDs.", "materialID:id! name:text settings:settings"),
        .init("material.copy", .materialEdit, "Makes a copy of a material.", "materialID:id! newMaterialID:id! name:text", returns: "materialID:id! name:text!"),
        .init("material.remove", .materialEdit, "Deletes a material that no object uses.", "materialID:id!"),
        .init("materials.removeUnused", .materialEdit, "Deletes every material that no object uses.", returns: "materialIDs:ids!"),
        .init("material.assign", .materialEdit, "Puts a material on an object.", "id:id! slot:integer materialID:id!"),
        .init("material.unassign", .materialEdit, "Empties a material slot of an object.", "id:id! slot:integer"),
        .init("material.texture", .materialEdit, "Uses an image that is already in the project as a texture.",
              "materialID:id! " + channel + " imageID:id! settings:settings"),
        .init("material.clearTexture", .materialEdit, "Removes a texture from a material.", "materialID:id! " + channel),
        .init("palette.get", .materialRead, "Reads the palette of the project: its colors, its looks and what follows them.",
              returns: "hasPalette:flag! look:text looks:texts! colors:records! paintedObjects:texts"),
        .init("palette.edit", .materialEdit, "Changes the palette of the project, and everything that follows it, in one step. look chooses the look that shows. "
              + "swatches are {name, color, roughness, metallic, looks: [{look, color}], rename, remove}, with colors such as #6b4a2f. looks are {name, like, rename, remove}. "
              + "links are {material, color}, by name. fills are {object, color, faces}. collect gathers the colors that the project has. remove takes the palette away.",
              "collect:flag swatches:records looks:records look:text links:records fills:records remove:flag", returns: "notes:texts!"),
        .init("textures.combine", .materialEdit, "Gives several textured objects one material with one shared set of images and a new UV map, looking the same as before. Materials that cannot be one, such as with another clear coat, get a set of their own, also when they are on one object.",
              "ids:ids! name:text settings:settings", returns: "materialID:id! images:record! notes:texts! sets:records!"),
        .init("textures.bake", .materialEdit, "Draws what detailed objects show into one set of images for their low-poly copies. Low-poly materials that cannot be one, such as glass and metal, get a set each. Each pair is {low: id, high: [ids]}.",
              "pairs:records! maps:texts name:text settings:settings", returns: "materialID:id! images:record! notes:texts! sets:records!"),
        .init("textures.bakeLight", .materialEdit, "Traces the light and shadow that fall on objects and draws them into one image with a second UV map, as games want it. The colors stay as they are.",
              "ids:ids! name:text settings:settings", returns: "imageID:id! materialIDs:ids! width:integer! height:integer! notes:texts!"),
        .init("textures.bakePointLight", .materialEdit, "Traces the light and shadow that fall on objects and keeps them in the points of their meshes, without an image or a second UV map. Shadows are only as fine as the points. The settings are samples and bounces.",
              "ids:ids! settings:settings", returns: "ids:ids! points:integer! notes:texts!"),
        .init("textures.removeLight", .materialEdit, "Takes baked light away again, from images with their UV map and from points.", "ids:ids!"),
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
        .init("gridFill", on: "edge", "Fills one even boundary loop with quads. Span sets the columns (0 fits automatically). Offset turns the grid by edges. Set simple to false for Smooth Boundary Blend.", "span:integer offset:integer simple:flag"),
        .init("inset", on: "face", "Makes smaller faces inside faces. Faces that lie in one plane share a border, or each gets its own with individual.", "thickness:number! depth:number individual:flag"),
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

    /// For curve.edit with addModifier.
    static let curveModifiers: [Variant] = [
        .init("affine", "Multiplies the values and adds an amount.", "scale:number offset:number"),
        .init("limit", "Keeps the values between two bounds.", "minimum:number! maximum:number!"),
        .init("wave", "Adds an even wave.", "amplitude:number! hertz:number!"),
        .init("noise", "Adds a random wobble. Another seed gives another pattern.", "amplitude:number! hertz:number! seed:integer"),
        .init("stepped", "Holds each value for some frames.", "frames:number!")
    ]

    static let materialSettings = Field.list("""
        baseColor:color metallic:number roughness:number normalScale:number occlusionStrength:number emissive:vector3 doubleSided:flag \
        clearcoat:number clearcoatRoughness:number sheenColor:vector3 sheenRoughness:number transmission:number ior:number tintDepth:number softEdges:number dispersion:number \
        iridescence:number iridescenceThicknessNM:number surfacePattern:\(choice(ProceduralSurfacePattern.self)) patternScale:number \
        subsurface:number subsurfaceColor:vector3 skinRadiusMM:vector3 skinMask:flag skinDetail:number alphaMode:opaque|mask|blend alphaCutoff:number
        """)
    static let textureSettings = Field.list("wrap:\(choice(SamplerWrap.self)) filter:\(choice(SamplerFilter.self))")

    static let combineSettings = Field.list("""
        size:integer padding:integer detail:\(choice(TextureSetSettings.Detail.self)) rotation:\(choice(UVPackSettings.Rotation.self)) \
        sharePlaces:flag keepMaps:flag trim:flag cut:flag
        """)
    static let lightBakeSettings = Field.list("size:integer samples:integer bounces:integer padding:integer smooth:flag")
    static let bakeSettings = Field.list("size:integer padding:integer distance:number occlusionSamples:integer pack:flag trim:flag cut:flag")
    /// For objects.set, by part. Positions are in meters and rotations in degrees, from the parent or in the world. A light range of 0 has no limit.
    static let placeSettings = Field.list("positionX:number positionY:number positionZ:number rotationX:number rotationY:number rotationZ:number scaleX:number scaleY:number scaleZ:number world:flag")
    static let lightSettings = Field.list("color:vector3 intensity:number range:number castsShadows:flag innerCone:number outerCone:number width:number height:number")
    static let cameraSettings = Field.list("focalLength:number orthographicWidth:number sensorWidth:number sensorHeight:number shiftRight:number shiftUp:number squeeze:number blur:flag fStop:number")

    /// For volume.add and volume.set. The last row is for fog, the three before it are for smoke and fire.
    static let volumeSettings = Field.list("""
        size:vector3 density:number color:vector3 anisotropy:number glow:number temperature:number flameDetail:number firelight:number seed:integer \
        detail:\(choice(VolumeDetail.self)) cells:integer startFrame:integer endFrame:integer \
        buoyancy:number weight:number swirl:number turbulence:number fade:number cooling:number burn:number \
        openSides:texts \
        falloff:\(choice(FogShape.Falloff.self)) height:number edge:number noise:number noiseSize:number drift:vector3
        """)
    static let emitterSettings = Field.list("smoke:number heat:number fuel:number speed:number inheritsMotion:number startFrame:integer endFrame:integer")

    /// For particles.set. Objects and collections are named by their IDs.
    static let particleSettings = Field.list("""
        enabled:flag showEmitter:flag origin:\(choice(ParticleEmitter.Origin.self)) look:text lookObjects:texts lookCollection:text \
        startFrame:integer endFrame:integer rate:number burst:integer speed:number speedVariation:number life:number lifeVariation:number \
        size:number sizeVariation:number turn:number turnVariation:number spreadDegrees:number inherit:number gravity:number drag:number \
        hit:\(choice(ParticleEmitter.Hit.self)) bounce:number friction:number sizeOverLife:sizeCurve colorOverLife:colorCurve seed:integer substeps:integer
        """)
    /// For force.add and force.set. A radius of 0 reaches everywhere.
    static let forceSettings = Field.list("strength:number radius:number falloff:number swirlSize:number seed:integer affects:texts")
    /// For shatter.break. shatter.set takes only strength and mass.
    static let shatterSettings = Field.list("""
        pieces:integer seed:integer focus:vector3 focusStrength:number insideMaterial:text hold:flag strength:number mass:number
        """)

    static let types: [String: String] = [
        "id": "A UUID as text. A script picks a new one for anything it creates.", "ids": "A list of UUIDs.",
        "text": "Text.", "texts": "A list of texts.", "number": "A finite number.", "integer": "A whole number.",
        "integers": "A list of whole numbers. Mesh parts count from 0 in the order of mesh.read.", "flag": "true or false.",
        "choice": "One of the listed values.", "vector3": "Three numbers: x, y, z. Y is up and lengths are in meters.",
        "quaternion": "Four numbers: x, y, z, w. object.transform also takes three: the degrees around x, y and z.",
        "color": "Numbers from 0 to 1: red, green, blue, opacity. A command can leave out the opacity.",
        "points": "One flat list of numbers: x, y, z, x, y, z and so on.",
        "numbers": "One flat list of numbers. A ramp has five for each color: position, red, green, blue, opacity. A curve has two for each point.",
        "settings": "Named settings. See meshOperations, modifiers, curveModifiers, compositeOperations, materialSettings, textureSettings, combineSettings, bakeSettings, lightBakeSettings, volumeSettings, emitterSettings, placeSettings, lightSettings, cameraSettings, particleSettings, forceSettings and shatterSettings.",
        "sizeCurve": "One flat list of numbers: life from 0 to 1, a factor on the size, and so on. An empty list keeps the size.",
        "colorCurve": "One flat list of numbers: life from 0 to 1, red, green, blue, opacity, and so on. An empty list keeps the material.",
        "record": "An object with named values.", "records": "A list of objects with named values.",
        "f64x3": "Base64 of little-endian 64-bit floats, three for each point.",
        "f32x2": "Base64 of little-endian 32-bit floats, two for each corner.",
        "f32x4": "Base64 of little-endian 32-bit floats, four for each corner, or for each point in weights.",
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
            "curveModifiers": curveModifiers.map(\.json),
            "compositeOperations": AutomationCompositing.variants.map(\.json),
            "materialSettings": materialSettings.map(\.json),
            "textureSettings": textureSettings.map(\.json),
            "combineSettings": combineSettings.map(\.json),
            "bakeSettings": bakeSettings.map(\.json),
            "lightBakeSettings": lightBakeSettings.map(\.json),
            "volumeSettings": volumeSettings.map(\.json),
            "emitterSettings": emitterSettings.map(\.json),
            "particleSettings": particleSettings.map(\.json),
            "forceSettings": forceSettings.map(\.json),
            "shatterSettings": shatterSettings.map(\.json),
            "placeSettings": placeSettings.map(\.json),
            "lightSettings": lightSettings.map(\.json),
            "cameraSettings": cameraSettings.map(\.json),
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
                throw ScriptError(.notPermitted, "'\(name)' needs the permission \(permission.rawValue). Add it to the permissions the script asks for.", command: index)
            }
        }
    }

    static let limits = ["batchCommands": AutomationRegistry.maxCommands, "messageBytes": AutomationRegistry.maxBytes,
                         "sessionCommands": ScriptSession.maxCommands, "vertices": AutomationRegistry.maxVertices]
}
