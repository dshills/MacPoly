import CoreGraphics
import CryptoKit
import Foundation
import PolyMetal
import PolyCore
import PolyEvaluation
import PolyExchange
import simd

/// Game characters that move well, in one or two calls: a body with bones, ready moves for any human armature, and a check of the motion.
extension MCPToolRegistry {
    static let characterSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let moves = S.array(items: S.string("A move.", enumValues: HumanMove.allCases.map(\.rawValue)), description: "Ready moves, one clip for each. Default idle, walk, run, jump and attack. Try wave, nod, shakeHead, point, cheer, sitDown, talk or dance for unarmed gestures. Flips fall at real gravity. shoulderCarry and carryWalk hold a long tool over the right shoulder. Attach the tool to Hand.R with object_attach_to_bone and place hand. Weapon moves close the hands: swordReady and swordSlash hold a one-handed weapon on the right, twoHandReady and twoHandChop hold one handle in both hands, bowReady and bowShot hold a bow on the left and draw it to the chin with the right hand, staffReady and staffStrike hold a staff with the hands apart. rifleReady, rifleAim, rifleFire, rifleReload and rifleRun hold a rifle in both hands, and pistolReady, pistolAim, pistolFire, pistolReload and pistolRun a pistol. The left hand takes out the magazine, brings a full one from the belt and loads.")
        let style = S.string("How the moves feel. Default natural.", enumValues: HumanMove.Style.allCases.map(\.rawValue))
        let speed = S.number("Pace of the moves, 0.25 to 3. Default 1, the natural pace of these legs."), fps = S.integer("Frames per second of the clips. Default 30.")
        let colors = CharacterBody.Part.allCases.map { ($0.rawValue, S.string("Color of the \($0.title.lowercased()), such as #c98a5e." + (CharacterBody.Part.lowPoly.contains($0) ? "" : " Not for lowPoly."))) }
        let gesture = S.string("With matchPose, key this hand only on Picture Pose. hip moves the arm to the waist. hold curls the fingers without adding a prop. Requires medium detail or higher with full hands.", enumValues: HandPose.Ready.allCases.map(\.rawValue))
        let handles = FigureReference.Mark.armHandles.map { mark in
            (mark.rawValue, S.array(items: S.number("Normalized coordinate"), description: "With matchPose, correct this joint using [x, y] from the top left, 0 to 1. Left and right are the person's own."))
        }
        return [
            MCPToolSchema(
                name: "character_add",
                description: "Add a game character that is ready to move, low-poly or with a face, clothes and separate fingers: bones, weights, colors and clips for idle, walk, run, jump and attack, in one undo step. "
                    + "The moves are worked out for the legs and shoes of this body, so feet stay flat and do not slide. The reply gives the speed in meters per second at which the game has to move the character in each clip. "
                    + "For a standing illustration, add it with scene_reference_picture and pass its pictureID as picture to estimate proportions and colors on this Mac. "
                    + "It faces +Z and stands on the floor. Give it hair with character_hair and clothes with character_dress. Add props as objects of their own, and give them bones with rig_bind_automatic_weights.",
                inputSchema: S.object(properties: [
                    "name": S.string("Name of the character. The armature is called '<name> Rig' and the clips '<name> Walk' and so on."),
                    "pictureHands": S.object(properties: ["left": gesture, "right": gesture]),
                    "armMarks": S.object(properties: Dictionary(uniqueKeysWithValues: handles)),
                    "matchPose": S.boolean("With picture, also key the estimated arms, head tilt and stance in a separate editable Picture Pose clip. Needs both elbows and wrists visible. Default false. Does not infer props or grips."),
                    "picture": S.string("Existing reference picture name or UUID. One front-facing person, head to boots. Creates a fitted starter rig with a preset wardrobe. Defaults to medium detail and anime. Explicit proportions and colors override the estimates."),
                    "build": S.string("Proportions to begin with. Default hero.", enumValues: CharacterBody.Build.allCases.map(\.rawValue)),
                    "detail": S.string("lowPoly has about 820 triangles, a simple face and a simple hand. medium, high and highest have a face, folds in the clothes and separate fingers, with about 17,000, 65,000 and 250,000 triangles. All take the same moves. Default lowPoly.", enumValues: CharacterBody.Detail.allCases.map(\.rawValue)),
                    "skirt": S.string("Add a skirt with editable swing in every move. storybook includes a buttoned blouse, puff sleeves, gloves, a bodice, belt, overskirt and laced boots. For storybook, top tints the train, bottom the dress and shoes the leather. Requires full hands.", enumValues: NewFigure.Skirt.allCases.map(\.rawValue)),
                    "mallet": S.boolean("Make an editable mallet and two fitted motions, shoulderCarry and carryWalk. Requires individual fingers. Default false."),
                    "bareLegs": S.boolean("Shape exposed knees and calves between shorts and ankle shoes. Requires medium or higher detail. Default false."),
                    "facePreset": S.string("Start with an editable anime face. Use resolute for focused eyes, defiant for narrow eyes and red lips, or atelier for shaded cheeks and a more angular gaze. Requires medium detail or above. Omit faceStyle or choose anime.", enumValues: FaceShape.Preset.allCases.map(\.rawValue)),
                    "faceStyle": S.string("natural, or anime: a drawn face with large eyes and lashes on a grown-up body, which character_face can shape. anime needs medium detail or more. Default natural.", enumValues: FaceShape.Style.allCases.map(\.rawValue)),
                    "hair": S.string("Hair that an anime figure starts with. Change it later with character_hair. Default \(NewFigure.usualHair.rawValue); none leaves it out.", enumValues: LayeredCut.allCases.map(\.rawValue) + ["none"]),
                    "hands": S.object(properties: [
                        "kind": S.string("full gives every finger joint a bone, with knuckles and nails, for poses and grips with character_hands. simple moves all fingers together and has fewer bones, for games that count them. lowPoly is always simple. Default full.", enumValues: ["full", "simple"]),
                        "size": S.number("The whole hand, 0.6 to 1.6. Default 1."), "fingerLength": S.number("0.7 to 1.4. Default 1."), "fingerThickness": S.number("0.7 to 1.4. Lower is more slender. Default 1."),
                        "knuckles": S.number("How clearly knuckles and sinews show, 0 to 2. Default 1."), "nailLength": S.number("0 without nails, 1 short, up to 3 long.")
                    ]),
                    "height": S.number("Meters from the soles to the crown, 0.1 to 20. Defaults to 1.72 with a picture, otherwise from the build, such as 1.5 for hero."),
                    "head": S.number("Head as a share of the height, 0.10 to 0.42. Bigger looks younger and cuter. Default from the build."),
                    "legs": S.number("Floor to hip joint as a share of the height, 0.25 to 0.60. Default from the build."),
                    "width": S.number("0.6 is thin, 1 ordinary, 1.8 very broad. Default from the build."),
                    "colors": S.object(properties: Dictionary(uniqueKeysWithValues: colors)),
                    "expressions": S.boolean("Gives the face shape keys with the names of ARKit: \(FaceExpression.basic.map(\.rawValue).joined(separator: ", ")). Left and right are the character's own. Move them with face_slider_edit or shape_key_edit; GLB, FBX and USD keep them. Default true."),
                    "blinks": S.boolean("Blinks by itself, about every four seconds in clips of two seconds or more. Needs expressions. Change it later with face_slider_edit. Default true."),
                    "translation": S.vec3("Where the soles stand, in meters. Omit to find open floor space near the origin. Pass [0, 0, 0] to force the origin."), "turnDegrees": S.number("Turn to the left, seen from above. Default 0, facing +Z."),
                    "moves": moves, "style": style, "speed": speed, "fps": fps
                ], required: ["name"])),
            MCPToolSchema(
                name: "character_moves",
                description: "Give any armature of a person ready moves in one undo step: idle, walk, run, jump, attack, friendly gestures such as wave, nod, point, cheer, sit down, talk and dance, flips, or stances and blows with a weapon, as clips named '<character> Walk' and so on. "
                    + "Works on armatures from character_add and rig_add_human, and on imported ones with common bone names, tall or short. Each move is worked out for this body, so feet stay flat and do not slide. For weapon moves the reply says where in the right hand a handle goes, and for sitDown how high the seat has to be. For a move of your own, use rig_animate.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Name or UUID of the armature, or of the mesh that follows it."), "moves": moves, "style": style, "speed": speed, "fps": fps,
                    "carryObject": S.string("Optional loose mesh name or UUID. shoulderCarry and carryWalk pick it up in the right hand. Model the handle along its longest local axis with the origin at the grip. Full hands close on the mesh. Other clips leave it alone."),
                    "name": S.string("First word of the clip names. Default the name of the character."),
                    "replace": S.boolean("Make clips anew that already have these names. Default false.")
                ], required: ["skeleton"])),
            MCPToolSchema(
                name: "character_gun",
                description: "Give a character a rifle or a pistol in one undo step: a simple gun that fits its hands and arms, held by the right hand, with clips for ready, aim, fire, reload and run. "
                    + "The slide or bolt moves when it fires, and the magazine leaves the gun and comes back when it reloads. Both hands stay on the gun. Call it again to change the moves of a gun that is there. For your own gun model, use character_moves, whose reply gives the grip and the size.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Name or UUID of the armature, or of the mesh that follows it."),
                    "gun": S.string("Which gun. The other kind is hidden if the hand holds it already.", enumValues: HumanGun.allCases.map(\.rawValue)),
                    "moves": S.array(items: S.string("A move of this gun.", enumValues: HumanMove.allCases.filter { $0.gun != nil }.map(\.rawValue)), description: "Default all five moves of this gun."),
                    "style": style, "speed": speed, "fps": fps, "replace": S.boolean("Make clips anew that already have these names. Default false.")
                ], required: ["skeleton", "gun"])),
            MCPToolSchema(
                name: "motion_check",
                description: "Check whether clips of an armature look right in a game, without changing anything: how fast the game has to move the character, whether feet slide or sink into the floor, "
                    + "whether loops start again without a jump, whether a flight falls the way gravity makes it fall, and whether the mesh comes apart at a joint. Each finding names the frame, the size and what helps.",
                inputSchema: S.object(properties: [
                    "skeleton": S.string("Name or UUID of the armature, or of the mesh that follows it. Leave out to check every armature."),
                    "clips": S.array(items: S.string("Clip name or UUID."), description: "Default all clips that move the armature."),
                    "speed": S.number("Meters per second at which your game moves the character in these clips. By default the speed that suits the feet best is found and given.")
                ]))
        ]
    }()

    func handleCharacter(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        if let schema = Self.characterSchemas.first(where: { $0.name == tool })?.inputSchema, let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let snapshot = await host.readSnapshot()
        do {
            switch tool {
            case "character_add": return try await characterAdd(args, snapshot)
            case "character_moves": return try await characterMoves(args, snapshot)
            case "character_gun": return try await characterGun(args, snapshot)
            default: return try motionCheck(args, snapshot)
            }
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "CHARACTER_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch is CancellationError {
            throw MCPToolError(code: "CANCELLED", message: "The work was cancelled. Nothing was changed.")
        }
    }

    private static func refused(_ message: String) -> MCPToolError { MCPToolError(code: "INVALID_SETTING", message: message + " Nothing was changed.") }

    private static func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ value: JSONValue?, _ setting: String) throws -> T? where T.RawValue == String {
        guard let text = value?.stringValue else { return nil }
        guard let found = T.allCases.first(where: { $0.rawValue.lowercased() == text.lowercased() }) else { throw refused("'\(text)' is not a choice for \(setting). Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
        return found
    }

    private static func moveSettings(_ args: [String: JSONValue]) throws -> HumanMoveSettings {
        var settings = HumanMoveSettings(replaces: args["replace"]?.boolValue ?? false)
        if let list = args["moves"]?.arrayValue { settings.moves = try list.compactMap { try $0.stringValue.flatMap(HumanMove.init(word:)) ?? choice(HumanMove.self, $0, "moves") } }
        if let style = try choice(HumanMove.Style.self, args["style"], "style") { settings.style = style }
        if let speed = args["speed"]?.doubleValue { settings.speed = speed }
        if let fps = args["fps"]?.intValue { settings.fps = Int(clamping: fps) }
        return settings
    }

    /// Linear color from "#rrggbb".
    static func color(_ text: String, _ part: String) throws -> SIMD3<Double> {
        let digits = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { throw refused("The color of the \(part) has to look like #c98a5e.") }
        func linear(_ shift: UInt32) -> Double { let c = Double(value >> shift & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return [linear(16), linear(8), linear(0)]
    }

    private static func describe(_ made: MadeMove) -> JSONValue {
        let motion = made.motion
        var item: [String: JSONValue] = [
            "move": .string(motion.move.rawValue), "clip": .string(made.name), "clipID": .string(made.clipID.uuidString), "frames": .int(Int64(motion.frames)),
            "seconds": .double(rounded(Double(motion.frames) / Double(motion.fps))), "loops": .bool(motion.move.loops), "metersPerSecond": .double(rounded(motion.speed))
        ]
        if let hit = motion.hitFrame { item["hitFrame"] = .int(Int64(hit)) }
        if let height = motion.height { item["jumpHeight"] = .double(rounded(height)) }
        if let seat = motion.seat { item["seat"] = .object(["height": .double(rounded(seat.height)), "behind": .double(rounded(seat.behind)), "note": .string("Meters. The top of the seat is this high above the floor, and its middle is this far behind the place where the figure stands. The last frame stays seated.")]) }
        return .object(item)
    }

    /// Where a weapon goes, once a move holds one.
    private static func grip(_ made: [MadeMove], _ skeletonID: SkeletonID, isBow: Bool = false, in scene: DocumentSnapshot) throws -> JSONValue? {
        guard made.contains(where: { $0.motion.move.handsOnWeapon > 0 && $0.motion.move.gun == nil && $0.motion.move.isBow == isBow }), let grip = try scene.weaponGrip(skeletonID: skeletonID, isBow: isBow) else { return nil }
        if isBow {
            return .object(["bone": .string(grip.bone), "position": .from(grip.position), "direction": .from(grip.direction), "arrow": .from(grip.fingers),
                            "note": .string("To hold a bow whose origin is the middle of its grip, call object_attach_to_bone with this bone and place hand: that works in any pose. These numbers are for the pose at rest, not for a frame of a move: upper limb along direction, string on the side away from arrow, the way the arrow flies. The arrow leaves at hitFrame.")])
        }
        return .object(["bone": .string(grip.bone), "position": .from(grip.position), "direction": .from(grip.direction), "palm": .from(grip.palm),
                        "note": .string("To hold a weapon whose origin is the middle of its handle, call object_attach_to_bone with this bone and place hand: that works in any pose. These numbers are for the pose at rest, not for a frame of a move: handle at position, blade along direction.")])
    }

    /// Where a gun goes, how large it has to be, and where the left hand reaches for its parts.
    private static func gunGrip(_ made: [MadeMove], _ skeletonID: SkeletonID, in scene: DocumentSnapshot) throws -> JSONValue? {
        let guns = HumanGun.allCases.filter { gun in made.contains { $0.motion.move.gun == gun } }
        guard !guns.isEmpty else { return nil }
        return .array(try guns.compactMap { gun in
            guard let grip = try scene.gunGrip(gun, skeletonID: skeletonID) else { return nil }
            let m = grip.measure
            return .object(["gun": .string(gun.rawValue), "bone": .string(grip.bone), "position": .from(grip.position), "barrel": .from(grip.barrel), "up": .from(grip.up),
                            "barrelHeight": .double(rounded(m.barrelHeight)), "back": .double(rounded(m.back)), "front": .double(rounded(m.front)),
                            "support": .from(m.support), "magazine": .from(m.magazine), "bolt": .from(m.bolt), "boltTravel": .double(rounded(m.travel)),
                            "note": .string("World space at rest. Put the middle of the grip at position, with the barrel along barrel and the sights toward up. back and front are the ends of the gun, and support, magazine and bolt are the places the left hand holds, all in meters from the middle of the grip: left, up and along the barrel. An object that follows this bone from there stays in the hands. The shot leaves at hitFrame.")])
        })
    }

    private static func rounded(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }

    private static func hands(_ args: [String: JSONValue], detail: CharacterBody.Detail) throws -> HandModel.Look? {
        let isDetailed = detail != .lowPoly
        guard let given = args["hands"]?.objectValue else { return isDetailed ? .ordinary : nil }
        let known: Set = ["kind", "size", "fingerLength", "fingerThickness", "knuckles", "nailLength"]
        if let stray = given.keys.sorted().first(where: { !known.contains($0) }) { throw refused("hands has no setting '\(stray)'. Use \(known.sorted().joined(separator: ", ")).") }
        let kind = given["kind"]?.stringValue ?? "full"
        guard ["full", "simple"].contains(kind) else { throw refused("'\(kind)' is no kind of hands. Use full or simple.") }
        if kind == "simple" { return nil }
        guard isDetailed else { throw refused("A lowPoly character has simple hands. Use detail medium or more for full hands.") }
        return .init(size: given["size"]?.doubleValue ?? 1, fingerLength: given["fingerLength"]?.doubleValue ?? 1, fingerThickness: given["fingerThickness"]?.doubleValue ?? 1,
                     knuckles: given["knuckles"]?.doubleValue ?? 1, nails: given["nailLength"]?.doubleValue ?? 1)
    }

    /// Use the meshes at rest. Evaluating every modifier and clip just to add
    /// a figure would make placement depend on playback and scene complexity.
    static func figurePlace(in scene: DocumentSnapshot, height: Double, long: Double? = nil, turn: Double) -> SIMD3<Double> {
        let taken = scene.objects.values.compactMap { object -> BoundingBox3d? in
            guard let data = object.kind.meshData, let mesh = scene.meshes[data.meshID],
                  scene.effectiveViewportVisible(objectID: object.id) else { return nil }
            return mesh.bounds.transformed(by: scene.worldMatrix(objectID: object.id))
        }
        return NewFigure.freePlace(height: height, long: long, turn: turn, among: taken, in: scene)
    }

    private func characterAdd(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let name = NumberedName.counted(try requireString("name", in: args), among: Set(snapshot.objects.values.map(\.name)))
        var fit: FigureReference?
        if let key = args["picture"]?.stringValue {
            let pictures = snapshot.referencePictures.filter { $0.name == key || $0.id.uuidString.caseInsensitiveCompare(key) == .orderedSame }
            guard pictures.count == 1, let picture = pictures.first, let image = snapshot.images[picture.imageID] else {
                throw Self.refused("Choose a single existing reference picture. Use scene_reference_picture to add one or list its ID.")
            }
            fit = try await Task.detached(priority: .userInitiated) { try FigureReference.read(image) }.value
        }
        if let match = args["matchPose"], match.boolValue == nil { throw Self.refused("Give matchPose as true or false.") }
        let matchPose = args["matchPose"]?.boolValue == true
        var gestures = NewFigure.PictureHands()
        if let supplied = args["pictureHands"] {
            guard matchPose, let sides = supplied.objectValue, !sides.isEmpty,
                  sides.allSatisfy({ ["left", "right"].contains($0.key) && $0.value.stringValue != nil }) else {
                throw Self.refused("With matchPose set to true, give pictureHands a left or right pose, or both.")
            }
            gestures.left = try Self.choice(HandPose.Ready.self, sides["left"], "pictureHands.left")
            gestures.right = try Self.choice(HandPose.Ready.self, sides["right"], "pictureHands.right")
        }
        var corrections = [FigureReference.Mark: SIMD2<Double>]()
        if let supplied = args["armMarks"] {
            guard matchPose, let marks = supplied.objectValue else { throw Self.refused("Use armMarks with matchPose set to true.") }
            for (key, point) in marks {
                guard let mark = FigureReference.Mark(rawValue: key), FigureReference.Mark.armHandles.contains(mark),
                      let xy = point.arrayValue, xy.count == 2, let x = xy[0].doubleValue, let y = xy[1].doubleValue,
                      (0...1).contains(x), (0...1).contains(y) else {
                    throw Self.refused("Give leftElbow, leftWrist, rightElbow or rightWrist as [x, y] from the top left, 0 to 1.")
                }
                corrections[mark] = [x, y]
            }
        }
        let matched = fit?.pose(moving: corrections)
        if matchPose, matched == nil {
            throw Self.refused("For matchPose, give a front-facing picture with both elbows and wrists visible. Omit matchPose to fit only the proportions and colors.")
        }
        let build = try Self.choice(CharacterBody.Build.self, args["build"], "build") ?? (fit == nil ? .hero : .realistic)
        var colors = fit?.colors ?? [:]
        for (key, value) in args["colors"]?.objectValue ?? [:] {
            guard let part = CharacterBody.Part(rawValue: key) else { throw Self.refused("There is no color for '\(key)'. Use \(CharacterBody.Part.allCases.map(\.rawValue).joined(separator: ", ")).") }
            if let text = value.stringValue { colors[part] = try Self.color(text, key) }
        }
        let skirt = try Self.choice(NewFigure.Skirt.self, args["skirt"], "skirt")
        let requestedDetail = try Self.choice(CharacterBody.Detail.self, args["detail"], "detail")
        let style = try Self.choice(FaceShape.Style.self, args["faceStyle"], "faceStyle")
        let preset = try Self.choice(FaceShape.Preset.self, args["facePreset"], "facePreset")
        if args["facePreset"] != nil, preset == nil || style == .natural || requestedDetail == .lowPoly {
            throw Self.refused("Choose an anime facePreset with medium or higher detail, or omit facePreset.")
        }
        let face = preset?.face ?? FaceShape(style ?? (fit != nil && requestedDetail != .lowPoly ? .anime : .natural))
        let height = args["height"]?.doubleValue ?? (fit == nil ? nil : FigureReference.defaultHeight)
        // The picture and face can both supply an implicit detail level.
        // Resolve it once so the hands and the body always use the same one.
        if let value = args["mallet"], value.boolValue == nil { throw Self.refused("Give mallet as true or false.") }
        let mallet = args["mallet"]?.boolValue ?? false
        let detail = requestedDetail ?? (fit != nil || skirt == .storybook || mallet ? .medium : face.style == .anime ? .high : .lowPoly)
        var body = CharacterBody(build, height: height, head: args["head"]?.doubleValue ?? fit?.head,
                                 legs: args["legs"]?.doubleValue ?? fit?.legs, width: args["width"]?.doubleValue ?? fit?.width,
                                 detail: detail, face: face, hand: try Self.hands(args, detail: detail), colors: colors)
        if let value = args["bareLegs"] {
            guard let bare = value.boolValue else { throw Self.refused("Give bareLegs as true or false.") }
            body.bareLegs = bare
        } else if skirt == .storybook { body.bareLegs = true }
        let objectID = ObjectID()
        let hair = args["hair"]?.stringValue == "none" ? nil : try Self.choice(LayeredCut.self, args["hair"], "hair") ?? NewFigure.usualHair
        if args["hair"]?.stringValue.map({ $0 != "none" }) ?? false, face.style != .anime { throw Self.refused("Drawn hair goes with faceStyle anime. Give this figure hair with character_hair.") }
        let turn = args["turnDegrees"]?.doubleValue ?? 0
        let place = args["translation"]?.vec3Value ?? Self.figurePlace(in: snapshot, height: body.height, turn: turn)
        let made = try NewFigure.add(body, name: name, objectID: objectID, at: place, turn: turn,
                                     expressions: args["expressions"]?.boolValue ?? true, blinks: args["blinks"]?.boolValue ?? true,
                                     moves: try Self.moveSettings(args), hair: hair, skirt: skirt,
                                     picturePose: matchPose ? matched : nil, pictureHands: gestures, mallet: mallet, to: snapshot)
        let done = try await applyRigging(made.command, from: snapshot, label: "Add \(name)")
        let mesh = done.objects[objectID]?.kind.meshData.flatMap { done.meshes[$0.meshID] }
        var reply: [String: JSONValue] = [
            "object": .string(done.objects[objectID]?.name ?? name), "objectID": .string(objectID.uuidString),
            "skeleton": .string(done.skeletons[made.skeletonID]?.name ?? ""), "skeletonID": .string(made.skeletonID.uuidString),
            "hair": made.hairID.flatMap { done.objects[$0]?.name }.map { .string($0) } ?? .null,
            "translation": .from(place), "height": .double(body.height), "triangles": .int(Int64(mesh.map { $0.cornerCount - 2 * $0.faceCount } ?? 0)),
            "expressions": .array((done.objects[objectID]?.kind.meshData?.shapeKeys ?? []).map { .string($0.name) }),
            "bones": .array((done.skeletons[made.skeletonID]?.joints ?? []).map { .string($0.name) }), "clips": .array(made.moves.map(Self.describe)),
            "grip": try Self.grip(made.moves, made.skeletonID, in: done) ?? .null, "bowGrip": try Self.grip(made.moves, made.skeletonID, isBow: true, in: done) ?? .null,
            "gunGrip": try Self.gunGrip(made.moves, made.skeletonID, in: done) ?? .null,
            "next": .string("Look at it with render_frame. Change the feel with character_moves and replace, and write the file for your engine with game_asset_export.")
        ]
        if let preset { reply["facePreset"] = .string(preset.rawValue) }
        if let prop = made.malletID { reply["malletID"] = .string(prop.uuidString) }
        if let id = made.pictureClipID, let clip = done.clips[id] {
            reply["picturePose"] = .object(["name": .string(clip.name), "clipID": .string(id.uuidString)])
        }
        if let fit {
            reply["pictureFit"] = .object(["head": .double(body.head), "legs": .double(body.legs),
                                          "width": .double(body.width), "landmarks": .int(Int64(fit.marks.count)), "poseAvailable": .bool(matched != nil)])
        }
        return .json(.object(reply))
    }

    /// An armature by its own name, or by the name of a mesh that follows it.
    func armature(_ name: String, in snapshot: DocumentSnapshot) throws -> SkeletonResource {
        let named = snapshot.objects.values.filter { $0.id.uuidString.lowercased() == name.lowercased() || $0.name.lowercased() == name.lowercased() }
        let rigs = Set(named.compactMap { $0.kind.meshData?.skinBinding?.skeletonID })
        if rigs.count == 1, let rig = snapshot.skeletons[rigs.first!], !snapshot.skeletons.values.contains(where: { $0.name.lowercased() == name.lowercased() }) { return rig }
        return try resolveSkeleton(name, in: snapshot)
    }

    private func characterMoves(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let rig = try armature(try requireString("skeleton", in: args), in: snapshot)
        let prop = try args["carryObject"].map { _ in try resolveObject(requireString("carryObject", in: args), in: snapshot).id }
        let made = try snapshot.humanMovesCommand(try Self.moveSettings(args), skeletonID: rig.id, name: args["name"]?.stringValue)
        var command = try HairMotion.adding(to: made.command, of: rig.id, in: snapshot)
        var carry: JSONValue = .null
        if let prop {
            let result = try CarryMotion.adding(prop, to: command, moves: made.moves, of: rig.id, in: snapshot)
            command = result.command
            carry = .object(["objectID": .string(prop.uuidString), "fingersTouching": .object(result.contacts.mapValues { .int(Int64($0)) })])
        }
        let done = try await applyRigging(command, from: snapshot, label: made.moves.count == 1 ? "Add \(made.moves[0].name)" : "Add Moves")
        return .json(.object(["skeleton": .string(rig.name), "clips": .array(made.moves.map(Self.describe)), "carry": carry,
                              "grip": try Self.grip(made.moves, rig.id, in: done) ?? .null, "bowGrip": try Self.grip(made.moves, rig.id, isBow: true, in: done) ?? .null,
                              "gunGrip": try Self.gunGrip(made.moves, rig.id, in: done) ?? .null,
                              "next": .string("Play one with animation_clip and activate. Look at a few frames with render_frame, or check the motion with motion_check.")]))
    }

    private func characterGun(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) async throws -> MCPToolCallResult {
        let rig = try armature(try requireString("skeleton", in: args), in: snapshot)
        guard let gun = try Self.choice(HumanGun.self, args["gun"], "gun") else { throw Self.refused("Say which gun: \(HumanGun.allCases.map(\.rawValue).joined(separator: " or ")).") }
        var settings = try Self.moveSettings(args)
        if args["moves"]?.arrayValue == nil { settings.moves = gun.moves }
        let made = try snapshot.gunCommand(GunRequest(gun, skeletonID: rig.id, settings: settings), attach: { try BoneAttachmentMotion.command(for: $0, in: $1) })
        let done = try await applyRigging(HairMotion.adding(to: made.command, of: rig.id, in: snapshot), from: snapshot, label: made.isNew ? "Add \(gun.title)" : "Add Moves")
        func name(_ id: ObjectID?) -> JSONValue { id.flatMap { done.objects[$0]?.name }.map { .string($0) } ?? .null }
        return .json(.object([
            "skeleton": .string(rig.name), "gun": name(made.gunID), "gunID": .string(made.gunID.uuidString), "isNew": .bool(made.isNew),
            "pieces": .object([gun == .pistol ? "slide" : "bolt": name(made.pieces.bolt), "magazine": name(made.pieces.magazine)]),
            "hidden": .array(made.hidden.map { name($0) }), "clips": .array(made.moves.map(Self.describe)),
            "next": .string("Look at a few frames with render_frame. The shot leaves at hitFrame. Write everything for your engine with game_asset_export.")
        ]))
    }

    private func motionCheck(_ args: [String: JSONValue], _ snapshot: DocumentSnapshot) throws -> MCPToolCallResult {
        let rigs = try args["skeleton"]?.stringValue.map { [try armature($0, in: snapshot)] } ?? snapshot.skeletons.values.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        guard !rigs.isEmpty else { throw MCPToolError(code: "NO_SKELETON", message: "The project has no armature.", suggestedAction: "Add a character with character_add.") }
        let wanted = args["clips"]?.arrayValue?.compactMap(\.stringValue)
        var found = Set<String>(), list = [JSONValue](), isGood = true
        for rig in rigs {
            let figure = try MotionCheck.Figure(rig.id, in: snapshot)
            for clip in MotionCheck.clips(of: rig, in: snapshot) {
                if let wanted {
                    guard let name = wanted.first(where: { $0.lowercased() == clip.name.lowercased() || $0.lowercased() == clip.id.uuidString.lowercased() }) else { continue }
                    found.insert(name)
                }
                let check = try MotionCheck(clip, of: figure, in: snapshot, speed: args["speed"]?.doubleValue, cancelled: { Task.isCancelled })
                isGood = isGood && check.findings.isEmpty
                var item: [String: JSONValue] = [
                    "clip": .string(check.name), "skeleton": .string(rig.name), "ok": .bool(check.findings.isEmpty), "seconds": .double(Self.rounded(check.seconds)), "loops": .bool(check.loops),
                    "findings": .array(check.findings.map { finding in
                        var entry: [String: JSONValue] = ["problem": .string(finding.problem.rawValue), "message": .string(finding.message), "fix": .string(finding.fix)]
                        if let frame = finding.frame { entry["frame"] = .int(Int64(frame)) }
                        return .object(entry)
                    })
                ]
                if let speed = check.speed { item["metersPerSecond"] = .double(Self.rounded(speed)) }
                if let slide = check.slide { item["slideMeters"] = .double(Self.rounded(slide)) }
                if let flight = check.flight {
                    item["flight"] = .object(["firstFrame": .int(Int64(flight.first)), "lastFrame": .int(Int64(flight.last)), "seconds": .double(Self.rounded(flight.seconds)),
                                              "riseMeters": .double(Self.rounded(flight.rise)), "gravity": .double(Self.rounded(flight.gravity))])
                }
                if check.travel > 0.001 { item["travelMeters"] = .double(Self.rounded(check.travel)) }
                if !check.notes.isEmpty { item["notes"] = .array(check.notes.map { .string($0) }) }
                list.append(.object(item))
            }
        }
        if let missing = wanted?.first(where: { !found.contains($0) }) {
            let names = Set(rigs.flatMap { MotionCheck.clips(of: $0, in: snapshot).map(\.name) }).sorted().joined(separator: ", ")
            throw MCPToolError(code: "CLIP_NOT_FOUND", message: "No clip named '\(missing)' moves this armature.", suggestedAction: names.isEmpty ? "Add moves with character_moves." : "Clips: \(names).")
        }
        guard !list.isEmpty else { throw MCPToolError(code: "NO_CLIPS", message: "No clip moves this armature.", suggestedAction: "Add moves with character_moves or rig_animate.") }
        return .json(.object(["ok": .bool(isGood), "clips": .array(list)]))
    }
}

// MARK: - Character Studio

extension MCPToolRegistry {
    private static let studioRecipeField = JSONValue.object([
        "type": .string("object"), "description": .string("Complete editable draft returned by character_studio_recipe or character_studio_open.")
    ])
    private static let studioAddFields = MCPSchemaBuilder.object(properties: [
        "recipe": studioRecipeField,
        "portrait": MCPSchemaBuilder.string("Unbound portrait mesh name or UUID, such as Head II. Omit the recipe for a fitted walking body. Without a portrait, a recipe is required."),
        "translation": MCPSchemaBuilder.vec3("Floor position in meters. Defaults to the origin for a portrait and open floor space for a new figure.")
    ])

    private static let portraitFields: JSONValue = {
        func slider(_ description: String) -> JSONValue {
            .object(["type": .string("number"), "description": .string(description),
                     "minimum": .int(-1), "maximum": .int(1)])
        }
        return .object([
            "type": .string("object"), "additionalProperties": .bool(false), "minProperties": .int(1),
            "description": .string("Fitted Head II character. Change any available state.portrait sliders from -1 to 1. Zero restores that slider's starting appearance. Omit to preserve."),
            "properties": .object([
                "shoulders": slider("Shoulder width with fitted clothing."),
                "chest": slider("Chest with fitted clothing."),
                "waist": slider("Waist with fitted clothing."),
                "hips": slider("Hips with fitted clothing."),
                "age": slider("Relative age from younger to older."),
                "skinTone": slider("Relative skin tone from deeper to lighter.")
            ])
        ])
    }()

    private static let groomFields: JSONValue = {
        func amount(_ description: String, signed: Bool = false) -> JSONValue {
            .object(["type": .string("number"), "description": .string(description),
                     "minimum": .int(signed ? -1 : 0), "maximum": .int(1)])
        }
        return .object([
            "type": .string("object"), "additionalProperties": .bool(false), "minProperties": .int(1),
            "description": .string("Style all hair layers on a fitted Head II character together. Omit values to preserve them. Review separately from other edits."),
            "properties": .object([
                "clump": amount("Group child strands around their guide."),
                "frizz": amount("Variation in strand direction."),
                "luster": amount("Hair finish from matte to glossy."),
                "children": .object(["type": .string("integer"), "minimum": .int(0), "maximum": .int(4),
                                     "description": .string("Child strands per guide, within each layer's segment budget.")]),
                "breeze": amount("A nonzero strength creates and selects a copy of the active performance. Change sign to reverse direction. Zero leaves the take unchanged.", signed: true)
            ])
        ])
    }()

    private static let performanceFields: JSONValue = {
        func amount(_ label: String, signed: Bool = false) -> JSONValue {
            .object(["type": .string("number"), "description": .string(label),
                     "minimum": .int(signed ? -1 : 0), "maximum": .int(1)])
        }
        return .object([
            "type": .string("object"), "additionalProperties": .bool(false), "minProperties": .int(1),
            "description": .string("Create and select an editable copy of the fitted portrait’s active performance. Request separately from other edits. Give a nonzero control or speech cues."),
            "properties": .object([
                "glance": amount("Glance from left (-1) to right (1).", signed: true),
                "blink": amount("Blink strength."),
                "smile": amount("Smile strength."),
                "breath": amount("Breath strength."),
                "speech": MCPSchemaBuilder.string("Mouth timing, one line per cue in increasing frame order. Give frame, ARPAbet sound or OPEN or REST, and optional strength from 0 to 1.")
            ])
        ])
    }()

    private static let boneParameters: [String: JSONValue] = [
        "frequency": MCPSchemaBuilder.number("Frequency in Hz, 0.5 to 16."),
        "damping": MCPSchemaBuilder.number("Damping ratio, 0.1 to 3."),
        "inertia": MCPSchemaBuilder.number("Response to movement, 0 to 2."),
        "gravityResponse": MCPSchemaBuilder.number("Response to gravity, 0 to 2."),
        "travel": MCPSchemaBuilder.vec3("Maximum XYZ excursions in meters, each 0 to 0.5."),
        "support": MCPSchemaBuilder.number("Support, 0 to 1."),
        "tiltDegrees": MCPSchemaBuilder.number("Rotation limit in degrees, 0 to 60.")
    ]

    private static func maskLocations(paint: Bool) -> JSONValue {
        func field(_ description: String, _ minimum: Double, _ maximum: Double) -> JSONValue {
            .object(["type": .string("number"), "description": .string(description),
                     "minimum": .double(minimum), "maximum": .double(maximum)])
        }
        var properties: [String: JSONValue] = [
            "side": MCPSchemaBuilder.string(paint ? "Character side. Choose both to mirror." : "Character side.",
                                            enumValues: paint ? ["left", "right", "both"] : ["left", "right"]),
            "x": field("Horizontal position from the region center. Positive moves outward.", -1, 1),
            "y": field("Vertical position from the region center. Positive moves up.", -1, 1)
        ]
        if paint {
            properties["radius"] = field("Brush radius in normalized region units.", 0.08, 2)
            properties["value"] = field("Zero pins and one restores the unpainted response.", 0, 1)
        }
        let required = properties.keys.sorted().map(JSONValue.string)
        if !paint {
            properties["region"] = MCPSchemaBuilder.string("Region to inspect. Defaults to chest.",
                                                          enumValues: ["chest", "glutes", "thighs", "abdomen", "waist", "upperArms"])
        }
        return .object([
            "type": paint ? .array([.string("array"), .string("null")]) : .string("array"),
            "minItems": .int(1), "maxItems": .int(Int64(AnatomyMask.capacity)),
            "description": .string(paint
                ? "Replace this region's ordered brush stamps. Null clears the mask."
                : "Read the retained motion fraction on chest (default), glutes, thighs, abdomen, waist or upperArms after edits. Use rig_get_weights for actual skin weights."),
            "items": .object(["type": .string("object"), "additionalProperties": .bool(false),
                              "required": .array(required), "properties": .object(properties)])
        ])
    }

    private static let draftChanges: JSONValue = {
        typealias S = MCPSchemaBuilder
        let nullable: JSONValue = .array([.string("object"), .string("null")])
        let shape = S.object(properties: [
            "projection": S.number("Projection, 0 to 1."), "spacing": S.number("Spacing, -1 to 1."),
            "placement": S.number("Vertical position, -1 to 1."), "fullness": S.number("Fullness, -1 to 1.")
        ])
        let profile: [String: JSONValue] = [
            "enabled": S.boolean("Animate the response."), "mask": maskLocations(paint: true),
            "left": S.object(properties: boneParameters),
            "right": .object(["type": nullable, "properties": .object(boneParameters),
                              "description": .string("Override settings on the right. Null links the two sides.")])
        ]
        func strandControl(_ description: String) -> JSONValue {
            .object(["type": .string("number"), "minimum": .int(0), "maximum": .int(1),
                     "description": .string(description)])
        }
        let support = S.number("Support from clothing, 0 to 1.")
        var chest = profile
        chest["shape"] = shape
        chest["armContact"] = S.boolean("Use the arms as colliders.")
        chest["garmentSupport"] = support
        let lower: [String: JSONValue] = [
            "enabled": S.boolean("Animate enabled lower profiles."), "garmentSupport": support,
            "seatHeight": .object(["type": .array([.string("number"), .string("null")]),
                                   "minimum": .double(0.1), "maximum": .double(1.5),
                                   "description": .string("Seat height in meters above the figure floor. Null removes the seat.")]),
            "glutes": S.object(properties: profile), "thighs": S.object(properties: profile)
        ]
        let upper: [String: JSONValue] = [
            "enabled": S.boolean("Animate enabled upper profiles."), "garmentSupport": support,
            "armContact": S.boolean("Use arm contact for upper-body motion."),
            "breathing": S.string("Breathing mode.", enumValues: ["followPose", "hold", "off"]),
            "breathAmount": .object(["type": .string("number"), "minimum": .int(0), "maximum": .int(1),
                                    "description": .string("Breathing strength from 0 to 1.")]),
            "abdomen": S.object(properties: profile), "waist": S.object(properties: profile),
            "upperArms": S.object(properties: profile)
        ]
        return .object([
            "type": .string("object"),
            "additionalProperties": .bool(true),
            "description": .string("Native recipe settings. Objects merge, arrays replace, null clears optional fields. Configure breastDynamics, lowerBodyDynamics and upperBodyDynamics separately."),
            "properties": .object([
                "dynamicsPreset": S.string("Add missing motion groups without changing existing settings. Explicit patches and null clears take precedence.",
                    enumValues: StudioCharacter.DynamicsPreset.allCases.map(\.rawValue)),
                "portraitStudy": .object([
                    "type": .array([.string("boolean"), .string("null")]),
                    "description": .string("Use the natural portrait sculpt and allow contours.left.depth and contours.right.depth from -1 to 1. Saves version 9, or 10 with strandHair. False or null clears the sculpt and these two depths.")
                ]),
                "portraitMaterials": .object([
                    "type": .array([.string("boolean"), .string("null")]),
                    "description": .string("Enable detailed skin, eyes and fitted fibers for a natural medium or high detail character. True requires version 7 or later. False or null clears this option.")
                ]),
                "strandHair": .object([
                    "type": nullable, "additionalProperties": .bool(false),
                    "description": .string("Windblown strands (version 8, or 10 with portraitStudy) use the hair color when wearsHair is true. Send {} for defaults on first use, patch individual controls, or send null to restore the previous cut."),
                    "properties": .object([
                        "length": strandControl("Free length from 10 to 78 cm before layering. Default 0.78."),
                        "density": strandControl("Number of strands across the scalp. Default 0.65."),
                        "windResponse": strandControl("Response to gusts. Zero keeps the hair still relative to the head. Default 0.8."),
                        "scalpCoverage": strandControl("Extent of the hairline over the scalp. Default 0.85.")
                    ])
                ]),
                "breastDynamics": .object([
                    "type": nullable, "properties": .object(chest),
                    "description": .string("Chest settings alone use version 2 unpainted or 3 painted. Null clears the chest setup.")
                ]),
                "lowerBodyDynamics": .object([
                    "type": nullable, "properties": .object(lower), "additionalProperties": .bool(false),
                    "description": .string("Configure glutes and thighs in version 4 or later. Null clears only lower profiles.")
                ]),
                "upperBodyDynamics": .object([
                    "type": nullable, "properties": .object(upper), "additionalProperties": .bool(false),
                    "description": .string("Configure abdomen, waist, upper arms and breathing in version 5 or later. Null clears only upper profiles.")
                ])
            ])
        ])
    }()

    private static let bakeFields = MCPSchemaBuilder.object(properties: [
        "skeleton": MCPSchemaBuilder.string("Armature name or UUID."),
        "joint": MCPSchemaBuilder.string("Free leaf joint name or UUID."),
        "clip": MCPSchemaBuilder.string("Source clip name or UUID. The original stays unchanged."),
        "controls": MCPSchemaBuilder.object(properties: boneParameters)
    ], required: ["skeleton", "joint", "clip", "controls"])

    // Only the private script host dispatches these actions.
    static let studioCopySchemas = [
        MCPToolSchema(name: "character_studio_bake",
                      description: "Bake one free dynamic bone into a separate take on the script's copy. Supply partial controls or {} for existing settings or defaults.", inputSchema: bakeFields),
        MCPToolSchema(name: "character_studio_add",
                      description: "Insert a Studio recipe or fit a body to an editable portrait on the script's scene copy.", inputSchema: studioAddFields),
        MCPToolSchema(name: "character_studio_edit",
                      description: "Edit a scene character, relight Head II skin or fit a pair of reference pictures to a Head II portrait or Iona on the script's copy. Returns before and after values.",
                      inputSchema: studioSchemas.first { $0.name == "character_studio_review" }!.inputSchema)
    ]

    static let studioSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        let target = S.string("Body or armature name or UUID from character_studio_inspect.")
        let portraitTarget = S.string("Body or armature name or UUID. Inspection, paired photo fitting and skin relighting also accept a Head II mesh name or portraitID from character_studio_inspect.")
        var face = faceSchemas.first?.inputSchema["properties"]?.objectValue ?? [:]
        face.removeValue(forKey: "character")
        return [
            MCPToolSchema(name: "character_studio_recipe",
                description: "Create or inspect a Studio draft. Start with a preset (default Mira) or complete recipe. Merge native fields, for example {\"height\":1.8,\"motion\":\"wave\"}. Set changes.strandHair to an object for windblown strands or null to restore the prior cut. Returns the full validated recipe without changing the scene.",
                inputSchema: S.object(properties: [
                    "preset": S.string("Starting design.", enumValues: StudioCharacter.Preset.allCases.map(\.rawValue)),
                    "facePreset": S.string("Replace the face style and sliders before merging changes.face.settings. Omit to keep the current face.",
                                           enumValues: ["natural"] + FaceShape.Preset.allCases.map(\.rawValue)),
                    "recipe": studioRecipeField,
                    "changes": draftChanges, "maskSamples": maskLocations(paint: false)
                ])),
            MCPToolSchema(name: "character_studio_open",
                description: "Read and validate a .mpcharacter recipe. The current scene and Studio window are unchanged.",
                inputSchema: S.object(properties: ["inputPath": S.string("Existing .mpcharacter file.")], required: ["inputPath"])),
            MCPToolSchema(name: "character_studio_save",
                description: "Save a validated Studio recipe to a new .mpcharacter file. Existing files are preserved.",
                inputSchema: S.object(properties: ["recipe": studioRecipeField, "outputPath": S.string("New .mpcharacter file.")], required: ["recipe", "outputPath"])),
            MCPToolSchema(name: "character_studio_review_bake",
                description: "Review a separate take of body dynamics for one free leaf joint. Supply partial controls or {} for existing settings or defaults. Show the new take and rig settings before calling character_studio_apply.",
                inputSchema: bakeFields),
            MCPToolSchema(name: "character_studio_keys",
                description: "Inspect, add, edit, move or remove native motion keys in a Studio recipe. Returns a new draft, current keys and limits. Times are playable frames of the selected motion.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField,
                    "track": S.string("Face, eye, hand or joint region.", enumValues: ["face", "eye", "hand"] + StudioCharacter.PoseRegion.allCases.map(\.rawValue)),
                    "side": S.string("Wearer's side, required only for eye and hand.", enumValues: ["left", "right"]),
                    "action": S.string("Default list. Replace moves a key when given fromFrame.", enumValues: ["list", "add", "replace", "delete", "clear"]),
                    "frame": S.integer("Destination or sampled frame. Required for add, replace and delete."),
                    "fromFrame": S.integer("Original frame to move from, only with replace."),
                    "cue": .object(["type": .string("object"), "description": .string("Patch to a sampled or existing pose. Face uses smileL/R, lidL/R, browL/R, jaw. Eye takes gaze [x,y] and squint. Hand takes gesture, fingers and optional only. An explicit gesture resets the fingers before applying overrides. Use source to follow the original motion. Pose takes degrees and centimeters dictionaries.")])
                ], required: ["recipe", "track"])),
            MCPToolSchema(name: "character_studio_shape",
                description: "Read or adjust the Studio diagram's ten body controls. Returns settings and limits. Locks are separate from the draft and apply to this request.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField,
                    "values": .object(["type": .string("object"), "additionalProperties": .bool(true),
                                       "properties": .object(Dictionary(uniqueKeysWithValues: StudioCharacter.BodyFeature.allCases.map {
                        ($0.rawValue, S.number("\($0.range.lowerBound) to \($0.range.upperBound)"))
                    }))]),
                    "reset": S.array(items: S.string("Diagram control.", enumValues: StudioCharacter.BodyFeature.allCases.map(\.rawValue)), description: "Reset these unlocked controls to neutral."),
                    "locked": S.array(items: S.string("Diagram control.", enumValues: StudioCharacter.BodyFeature.allCases.map(\.rawValue)), description: "Protected controls, skipped on reset.")
                ], required: ["recipe"])),
            MCPToolSchema(name: "character_studio_groom",
                description: "List the draft's fitted hair layers, then inspect one layer or edit its controls and guides. Returns an updated recipe and the actual fitted guide lines. For layered hair only. Clear strandHair before editing the underlying guides.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField,
                    "layer": S.string("Omit for the layer list. Use an exact layer name to inspect or edit."),
                    "side": S.string("Wearer's side. Default linked. Select one side to comb a mirrored lock.", enumValues: ["left", "right", "linked"]),
                    "numbers": .object(["type": .string("object"), "description": .string("Layer control names to numbers. Null restores one control.")]),
                    "guides": S.array(items: S.integer("Zero-based index."), description: "One or more distinct guide indices for handle, comb or lock edits."),
                    "locked": S.boolean("Set protection for these guides on both sides in a separate call. Unlock before editing or resetting. Locks require recipe version 6."),
                    "tip": S.vec3("Set tip offset in head heights, each component -0.5 to 0.5."),
                    "bend": S.vec3("Set bend offset on guides having at least three points, each component -0.5 to 0.5."),
                    "sweep": S.vec3("Add this comb stroke across the selected guides, each component -1 to 1."),
                    "lengthDelta": S.number("Add to the current comb length. Native length is limited to 0.65 through 1.45."),
                    "mirror": S.boolean("Reflect the new comb stroke or reset on the opposite side."),
                    "clearComb": S.boolean("Remove selected strokes without moving handles."),
                    "reset": S.boolean("Restore all settings and handles of this layer.")
                ], required: ["recipe"])),
            MCPToolSchema(name: "character_studio_fit",
                description: "Inspect fitted clothing and compare native corrections on a draft. A proposed recipe is separate. Review the measurements and preview before keeping it. Nothing in the project changes.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField,
                    "action": S.string("Default pose. Measure one frame, check clearance or review a native correction.", enumValues: ["pose", "measure", "ease", "motion", "refine", "wear", "arm", "hem", "reset", "strength"]),
                    "frame": S.integer("Playable frame for pose or hem, default zero."),
                    "garment": S.string("For pose, request a local adjustment of one piece. Required for reset and strength.", enumValues: ["shirt", "jacket", "boots", "gloves"]),
                    "region": S.string("Target one contact region of the chosen garment.", enumValues: StudioCharacter.Clearance.Region.allCases.map(\.rawValue)),
                    "budgetMM": S.number("Pose adjustment budget, 1 to 10 mm. Default 6."),
                    "coverage": S.string("Compare the chosen piece across playable frames. Default frame.", enumValues: ["frame", "keys", "sample", "all"]),
                    "allFrames": S.boolean("For measure and wear, check all frames instead of training frames."),
                    "limitMM": S.number("Motion or wear offset limit, 2 to 16 mm. Default 14."),
                    "side": S.string("For arm, wearer’s side.", enumValues: ["left", "right"]),
                    "lift": S.number("Arm lift adjustment in degrees."),
                    "bend": S.number("Wrist bend adjustment in degrees."),
                    "hemRoomMM": S.integer("For hem, compare against this much opening in mm, 0 through 6."),
                    "amount": S.number("For strength, scale an existing fit from 0 to 1.")
                ], required: ["recipe"])),
            MCPToolSchema(name: "character_studio_preview",
                description: "Measure a draft and preview its standing pose or exact motion frame. Returns a square PNG and numeric controls without changing the scene.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField,
                    "frame": S.integer("Playable frame starting at zero. Omit for the standing pose."),
                    "view": S.string("Camera crop. Default body. Editor views ignore standing posture and lock the camera. Omit frame for those views.",
                                     enumValues: ["body", "portrait", "leftHand", "rightHand", "editFigure", "editPortrait", "editProfile"]),
                    "portraitMaterials": S.boolean("Override portrait materials for this preview only. Omit to follow the recipe. False temporarily shows the plain materials."),
                    "clay": S.boolean("In editPortrait or editProfile, inspect the form in neutral clay without changing the materials."),
                    "hideHair": S.boolean("In editPortrait or editProfile, omit hair from the image and depth test. The recipe is unchanged."),
                    "azimuth": S.number("Degrees around the wearer. Default 0. Use -90 for editProfile, 0 for editFigure or 0 and ±35 for editPortrait."),
                    "zoom": S.number("Crop magnification from 0.5 to 3. Default 1.45 for editPortrait and editProfile, otherwise 1. Hands use fixed magnification."),
                    "size": S.integer("Square image side from 64 to 1024 pixels. Default 384."),
                    "capture": S.boolean("Include the inline PNG. False reports only measurements and timing.")
                ], required: ["recipe"])),
            MCPToolSchema(name: "character_studio_export",
                description: "Build and verify a rigged GLB for exactly one draft or scene character. Review the returned report with the person before calling again with approval and a new .glb destination.",
                inputSchema: S.object(properties: [
                    "recipe": studioRecipeField, "character": target,
                    "outputPath": S.string("New .glb file. Omit for in-memory verification and loss review."),
                    "acceptReview": S.string("Only after approval, return the exact review ID for this character and delivery report.")
                ])),
            MCPToolSchema(name: "character_studio_review_add",
                description: "Prepare a Studio figure or fit a body to an existing portrait. Review the state and placement with the person before character_studio_apply.",
                inputSchema: studioAddFields),
            MCPToolSchema(name: "character_studio_inspect",
                description: "List human characters and Head II portraits. Give a characterID for body and joint measurements in meters, rig, face, clothing and clips. Give a portraitID for shape keys and photo fit. Supported portraits and their bodies report state.relightSkin. Changes nothing.",
                inputSchema: S.object(properties: ["character": portraitTarget])),
            MCPToolSchema(name: "character_studio_review",
                description: "Preview an editable Character Studio change, including Head II skin relighting, paired photo fitting on a Head II mesh or Iona, and portrait controls, hair or a performance on a fitted character. Returns before and after values and a single-use checkpoint. Show the changes to the person before calling character_studio_apply. Changes nothing in the project.",
                inputSchema: S.object(properties: [
                    "character": portraitTarget,
                    "portrait": portraitFields,
                    "groom": groomFields,
                    "performance": performanceFields,
                    "relightSkin": S.boolean("Legacy toggle. True selects even from source, false restores source. Review separately with character only."),
                    "skinLightMode": S.string("Head II skin. Review separately with character only. Source restores original color, even softens baked shadows, detail preserves freckles and eyelid contrast, softLids softens lid shadows on the Detail texture. Inspect state.skinLightMode first.", enumValues: PortraitSkinLight.Mode.allCases.map(\.rawValue)),
                    "frontPhoto": S.string("Front scene_reference_picture name or UUID. Pair with profilePhoto to fit four editable shapes on a standalone or attached Head II portrait, or on Iona. Review fitting alone."),
                    "profilePhoto": S.string("Side reference picture name or UUID for frontPhoto. Use a full left or right profile. Fitting replaces four photo shapes. Adjust each with shape_key_set_weight on the portrait mesh."),
                    "age": S.number("Iona scene portrait only. Relative aging from -1 (younger) to 1 (older). Zero restores the fitted look. Omit to preserve."),
                    "hairRoots": S.string("Fitted strand hair. Multiply the current palette at the roots by this sRGB #RRGGBB tint, white for unchanged. Omit to keep."),
                    "hairTips": S.string("Fitted strand hair. Multiply the current palette at the tips by this sRGB #RRGGBB tint, white for unchanged. Omit to keep."),
                    "hairChildren": S.integer("Iona strand portrait only. Added fibers per combed guide, from 0 to the strand budget in face.hairMaxChildren."),
                    "hairClump": S.number("Iona strand portrait only. Group ends together from 0 (open) to 1 (tight)."),
                    "hairFlyaways": S.number("Iona strand portrait only. Variation along the loose fibers from 0 to 1."),
                    "hairLuster": S.number("Iona strand portrait only. Relative finish from -1 (matte) to 1 (silky)."),
                    "lipTint": S.number("Fitted Iona lips. Relative pigment from -1 (pale) to 1 (rose). Zero restores the underlying color. Omit to preserve."),
                    "lipGloss": S.number("Fitted Iona lips. Relative gloss from -1 (matte) to 1 (glossy). Zero restores the original finish. Omit to preserve."),
                    "irisColor": S.vec3("Iona scene portrait with optical eyes only. Linear RGB components from 0 to 1. Preserves the iris texture, pupil and cornea. Omit to keep."),
                    "skinTone": S.number("Iona scene portrait only. Relative pigmentation from -1 (deeper) to 1 (lighter). Zero restores the fitted color. Omit to preserve."),
                    "cranialDepthMM": S.number("Iona scene portrait only. Bare head depth at the brow, 184–210 mm. Moves fitted hair with the skull. Review separately from procedural face edits."),
                    "heightMeters": S.number("Target height of the base mesh from 0.1 to 20 meters. Uniformly scales the body and its rig about the body origin."),
                    "face": S.object(properties: face),
                    "weights": .object(["type": .string("object"), "additionalProperties": S.number("Base weight within this shape key's range."),
                                        "description": .string("Shape key weights by exact name or UUID. For Iona, inspect state.face.sculpt for available regional names and ranges. Example {\"jawOpen\":0.25}.")])
                ], required: ["character"])),
            MCPToolSchema(name: "character_studio_apply",
                description: "Apply the last reviewed Character Studio edit as one undo step, only with approval and on the same unchanged project. No replacement settings are accepted.",
                inputSchema: S.object(properties: [
                    "checkpoint": S.string("The checkpoint from character_studio_review on this connection."),
                    "accept": S.boolean("Set true only after the person approves this specific edit.")
                ], required: ["checkpoint", "accept"]))
        ]
    }()

    struct StudioReview: Sendable {
        let checkpoint = UUID().uuidString
        let mark: SceneMark
        let hash: String
        let character: ObjectID?
        let command: DocumentCommand
        let lockChecks: [ObjectID]

        // Every proposal must use the same fingerprint as apply and scene_diff.
        init(scene: DocumentSnapshot, character: ObjectID?, command: DocumentCommand, lockChecks: [ObjectID] = []) {
            self.mark = SceneMark(scene)
            self.hash = scene.comparisonHash()
            self.character = character
            self.command = command
            self.lockChecks = lockChecks
        }
    }

    /// A study can be edited before fitting a body. Recognize the same controls as
    /// the native panel, even after the artist has renamed the portrait.
    private struct StudioHead {
        let object: SceneObject

        init?(_ item: SceneObject) {
            guard let data = item.kind.meshData,
                  !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty else { return nil }
            object = item
        }

        func identity(in scene: DocumentSnapshot) -> JSONValue {
            .object(["portrait": .string(object.name), "portraitID": .string(object.id.uuidString),
                     "locked": .bool(scene.effectiveLocked(objectID: object.id))])
        }

        static func shapes(_ keys: [ShapeKey]) -> JSONValue {
            .array(keys.map { key in
                .object(["name": .string(key.name), "id": .string(key.id.uuidString), "weight": .double(key.weight),
                         "minimum": .double(key.range.lowerBound), "maximum": .double(key.range.upperBound),
                         "muted": .bool(key.isMuted), "solo": .bool(key.isSolo)])
            })
        }

        static func photoFit(_ id: ObjectID, in scene: DocumentSnapshot) -> JSONValue? {
            // Inspection is useful even when an artist has customized or locked a
            // key and replacement is prohibited. Leave those keys in shapeKeys.
            guard let keys = try? StudioPhotoFit.validatedKeys(in: scene, person: id), !keys.isEmpty else { return nil }
            return .array(keys.map { key in
                let peak = key.vertexDeltas.values.reduce(0.0) { max($0, simd_length($1)) }
                return .object(["shape": .string(key.name), "id": .string(key.id.uuidString), "weight": .double(key.weight),
                                "vertices": .int(Int64(key.vertexDeltas.count)), "peakMM": .double(peak * 1000)])
            })
        }

        func state(in scene: DocumentSnapshot) -> JSONValue {
            var face = [String: JSONValue]()
            face["photoFit"] = Self.photoFit(object.id, in: scene)
            var result: [String: JSONValue] = [
                "portraitID": .string(object.id.uuidString), "face": .object(face),
                "shapeKeys": Self.shapes(object.kind.meshData?.shapeKeys ?? [])
            ]
            if let light = PortraitSkinLight(in: scene, portrait: object.id) {
                result["relightSkin"] = .bool(light.enabled)
                result["skinLightMode"] = .string(light.mode.rawValue)
            }
            return .object(result)
        }

        func inspect(in scene: DocumentSnapshot) -> JSONValue {
            var result = identity(in: scene).objectValue ?? [:]
            result["documentID"] = .string(scene.documentID.uuidString)
            result["revision"] = .int(Int64(clamping: scene.revision))
            result["readOnly"] = .bool(scene.isReadOnly)
            result["state"] = state(in: scene)
            return .object(result)
        }
    }

    /// A native body carries its armature, including when the face has no saved FigureShape.
    /// An accessory can share the armature but must never become the edit target.
    private struct StudioFigure {
        let body: SceneObject
        let bones: HumanBones
        let portraitID: ObjectID?

        init?(_ object: SceneObject, in scene: DocumentSnapshot) {
            guard let id = object.kind.meshData?.skinBinding?.skeletonID, let rig = scene.skeletons[id],
                  rig.carrier?.objectID == object.id, let human = try? HumanBones(rig) else { return nil }
            body = object
            bones = human
            // The visible head and the carrier are separate meshes. Never choose by display name.
            let heads = scene.objectOrder.filter { candidate in
                guard let child = scene.objects[candidate], child.parentID == object.id,
                      let data = child.kind.meshData, data.skinBinding?.skeletonID == id else { return false }
                return !StudioPortraitFoundation.studyControls(in: data.shapeKeys).isEmpty
            }
            portraitID = heads.count == 1 ? heads.first : nil
        }

        func identity(in scene: DocumentSnapshot) -> [String: JSONValue] {
            ["character": .string(body.name), "characterID": .string(body.id.uuidString),
             "skeleton": .string(bones.skeleton.name), "skeletonID": .string(bones.skeleton.id.uuidString),
             "locked": .bool(scene.effectiveLocked(objectID: body.id)), "hasFittedFace": .bool(body.figure != nil)]
        }

        /// Project every base vertex onto the character's own axes after placement. Transform
        /// joint origins by the rig carrier exactly once, since the bind pose includes initial placement.
        func measurements(in scene: DocumentSnapshot) throws -> JSONValue {
            let rig = bones.skeleton, placement = scene.rigPlace(of: rig) ?? matrix_identity_double4x4
            guard let data = body.kind.meshData, let mesh = scene.meshes[data.meshID], let skin = data.skinBinding,
                  let side = placement.transformDirection(bones.side).normalized(),
                  let up = placement.transformDirection(bones.up).normalized(),
                  let forward = placement.transformDirection(bones.forward).normalized() else {
                throw refused("This character needs a bound body mesh and a valid transform.")
            }
            let world = scene.worldMatrix(objectID: body.id), origin = world.transformPoint(.zero)
            let head = rig.joints.firstIndex { $0.id == bones.head }
            var bounds = BoundingBox3d.empty, headBounds = BoundingBox3d.empty, weighted = 0
            for (index, vertex) in mesh.vertices.enumerated() {
                if index.isMultiple(of: 4096) { try Task.checkCancellation() }
                let point = world.transformPoint(SIMD3(pgVec3d: vertex.position)) - origin
                let local = SIMD3(simd_dot(point, side), simd_dot(point, up), simd_dot(point, forward))
                guard local.isFinite else { throw refused("The body has a non-finite point.") }
                bounds = bounds.expanded(by: local)
                guard let pull = skin.vertexWeights[vertex.id],
                      let slot = pull.slots.max(by: { pull.share($0) < pull.share($1) }), pull.share(slot) > 0 else { continue }
                weighted += 1
                if Int(pull.joint(slot)) == head { headBounds = headBounds.expanded(by: local) }
            }
            guard bounds.isValid, bounds.extents.isFinite, bounds.extents.y > 0 else { throw refused("The body has no measurable height.") }
            let rest = rig.restWorldMatrices()
            func joint(_ id: JointID) throws -> SIMD3<Double> {
                guard let point = rest[id].map({ placement.transformPoint($0.transformPoint(.zero)) }), point.isFinite else {
                    throw refused("A required rest joint is missing or misplaced.")
                }
                return point
            }
            func limbs(_ part: HumanBones.Side) throws -> JSONValue {
                let hip = try joint(part.thigh), knee = try joint(part.shin), ankle = try joint(part.foot)
                let shoulder = try joint(part.upperArm), elbow = try joint(part.forearm), wrist = try joint(part.hand)
                return .object([
                    "hip": .from(hip), "knee": .from(knee), "ankle": .from(ankle),
                    "shoulder": .from(shoulder), "elbow": .from(elbow), "wrist": .from(wrist),
                    "legLength": .double(simd_distance(hip, knee) + simd_distance(knee, ankle)),
                    "armLength": .double(simd_distance(shoulder, elbow) + simd_distance(elbow, wrist))
                ])
            }
            let hips = try joint(bones.hips)
            var values: [String: JSONValue] = [
                "units": .string("meters"), "space": .string("Base mesh along body axes. Rest joints in world space."),
                "height": .double(bounds.extents.y), "span": .double(bounds.extents.x), "depth": .double(bounds.extents.z),
                "hipHeight": .double(simd_dot(hips - origin, up) - bounds.min.y),
                "shoulderWidth": .double(try simd_distance(joint(bones.left.upperArm), joint(bones.right.upperArm))),
                "hipWidth": .double(try simd_distance(joint(bones.left.thigh), joint(bones.right.thigh))),
                "hips": .from(hips), "chest": .from(try joint(bones.chest)), "head": .from(try joint(bones.head)),
                "left": try limbs(bones.left), "right": try limbs(bones.right),
                "vertices": .int(Int64(mesh.vertexCount)), "weightedVertices": .int(Int64(weighted)),
                "triangles": .int(Int64(mesh.cornerCount - 2 * mesh.faceCount))
            ]
            if headBounds.isValid { values["headWeightedSize"] = .from(headBounds.extents) }
            return .object(values)
        }

        func state(in scene: DocumentSnapshot) throws -> JSONValue {
            let keys = body.kind.meshData?.shapeKeys ?? []
            let controls = body.kind.meshData?.faceControls ?? []
            var face = MCPToolRegistry.faceState(on: body.id, in: scene)
            if let depth = StudioCranialDepth(in: scene, person: body.id) {
                let appearance = StudioPortraitAppearance(in: scene, person: body.id)
                let sculpt = StudioPortraitFoundation.controls(in: keys)
                face["sculpt"] = .array(sculpt.map { key in
                    .object(["name": .string(key.name), "region": .string(StudioPortraitFoundation.Region.of(key.name).rawValue),
                             "min": .double(key.range.lowerBound), "max": .double(key.range.upperBound),
                             "weight": .double(key.weight)])
                })
                face["age"] = .double(appearance.age)
                face["skinTone"] = .double(appearance.skinTone)
                if let style = appearance.strands {
                    face["hairChildren"] = .int(Int64(style.children))
                    face["hairMaxChildren"] = .int(Int64(style.maxChildren))
                    face["hairGuideCount"] = .int(Int64(style.guideCount))
                    face["hairClump"] = .double(style.clump)
                    face["hairFlyaways"] = .double(style.flyaways)
                    face["hairLuster"] = .double(style.luster)
                    if let tint = style.tint {
                        func text(_ rgb: SIMD3<UInt8>) -> JSONValue {
                            .string(String(format: "#%02X%02X%02X", Int(rgb.x), Int(rgb.y), Int(rgb.z)))
                        }
                        face["hairRoots"] = text(tint.roots)
                        face["hairTips"] = text(tint.tips)
                    }
                }
                if appearance.hasLipFinish {
                    face["lipTint"] = .double(appearance.lipTint)
                    face["lipGloss"] = .double(appearance.lipGloss)
                }
                if let iris = appearance.irisColor { face["irisColor"] = .from(iris) }
                face["cranialDepthMM"] = .double(depth.millimeters)
                face["photoFit"] = StudioHead.photoFit(body.id, in: scene)
            }
            if let portraitID { face["photoFit"] = StudioHead.photoFit(portraitID, in: scene) }
            face["sliders"] = .array(controls.map { slider in
                .object(["name": .string(slider.name), "x": .double(slider.value.x), "y": .double(slider.value.y)])
            })
            var result: [String: JSONValue] = [
                "measurements": try measurements(in: scene), "scale": .from(body.transform.scale), "face": .object(face),
                "shapeKeys": StudioHead.shapes(keys)
            ]
            if let portraitID {
                var sliders = [String: JSONValue]()
                if let form = PortraitProportions(in: scene, portrait: portraitID) {
                    sliders["shoulders"] = .double(form.shoulders)
                    sliders["chest"] = .double(form.chest)
                    sliders["waist"] = .double(form.waist)
                    sliders["hips"] = .double(form.hips)
                }
                if let look = PortraitComplexion(in: scene, portrait: portraitID) {
                    sliders["age"] = .double(look.age)
                    sliders["skinTone"] = .double(look.skinTone)
                }
                result["portraitID"] = .string(portraitID.uuidString)
                if let light = PortraitSkinLight(in: scene, portrait: portraitID) {
                    result["relightSkin"] = .bool(light.enabled)
                    result["skinLightMode"] = .string(light.mode.rawValue)
                }
                result["portrait"] = .object(sliders)
                if let hair = PortraitHair(in: scene, portrait: portraitID) {
                    result["groom"] = .object([
                        "hosts": .array(hair.hosts.map { .string($0.uuidString) }),
                        "clump": .double(hair.clump), "frizz": .double(hair.frizz),
                        "luster": .double(hair.luster), "children": .int(Int64(hair.children))
                    ])
                }
                if let take = scene.shownClip, PortraitActing.supports(in: scene, portrait: portraitID) {
                    result["performanceClipID"] = .string(take.id.uuidString)
                }
            }
            return .object(result)
        }

        func inspect(in scene: DocumentSnapshot) throws -> JSONValue {
            let rig = bones.skeleton
            var result = identity(in: scene)
            result["documentID"] = .string(scene.documentID.uuidString)
            result["revision"] = .int(Int64(clamping: scene.revision))
            result["readOnly"] = .bool(scene.isReadOnly)
            result["state"] = try state(in: scene)
            result["bones"] = .int(Int64(rig.joints.count))
            result["bodyDynamics"] = try MCPToolRegistry.studioJSON(rig.bodyDynamics ?? [])
            result["clips"] = .array(MotionCheck.clips(of: rig, in: scene).map { clip in
                .object(["name": .string(clip.name), "clipID": .string(clip.id.uuidString),
                         "firstFrame": .int(Int64(clip.startFrame)), "lastFrame": .int(Int64(clip.endFrame))])
            })
            let strands = scene.strandHair(on: body.id)
            let hosts = Set(result["state"]?["groom"]?["hosts"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            result["parts"] = .array(scene.objectOrder.compactMap { id -> JSONValue? in
                guard id != body.id, let item = scene.objects[id], item.kind.meshData?.skinBinding?.skeletonID == rig.id else { return nil }
                let kind: String
                if item.hair != nil || id == strands || hosts.contains(id.uuidString) { kind = "hair" }
                else if item.garment != nil { kind = "garment" }
                else if item.strap != nil { kind = "strap" }
                else if item.ruffle != nil { kind = "ruffle" }
                else { kind = "mesh" }
                return .object(["object": .string(item.name), "objectID": .string(id.uuidString), "kind": .string(kind)])
            })
            result["next"] = .string("Use character_studio_review to preview changes. Use render_frame or render_multiview_contact_sheet to see the current scene.")
            return .object(result)
        }
    }
}

extension MCPToolRegistry {
    func handleStudio(_ tool: String, _ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        let relighting = tool == "character_studio_review" && (args.keys.contains("relightSkin") || args.keys.contains("skinLightMode"))
        let args = relighting ? args : args.filter { !$0.value.isNull || (tool == "character_studio_preview" && $0.key == "portraitMaterials") }
        if let schema = Self.studioSchemas.first(where: { $0.name == tool })?.inputSchema,
           let problem = Self.mistyped(.object(args), schema, "arguments") {
            throw MCPToolError(code: "INVALID_TYPE", message: problem + " Nothing was changed.")
        }
        let scene = await host.readSnapshot()
        do {
            switch tool {
            case "character_studio_recipe":
                return try await StudioWork.run { try studioDraft(tool, args, maskSamples: args["maskSamples"]) }
            case "character_studio_open", "character_studio_save":
                return try await StudioWork.run { try studioDraft(tool, args) }
            case "character_studio_review_bake":
                return try await publishReview(StudioWork.run { try prepareBake(args, in: scene) })
            case "character_studio_shape":
                return try await StudioWork.run { try studioShape(args) }
            case "character_studio_keys":
                return try await StudioWork.run { try studioKeys(args) }
            case "character_studio_groom":
                return try await StudioWork.run { try studioGroom(args) }
            case "character_studio_fit":
                return try await StudioWork.run { try studioFit(args) }
            case "character_studio_preview":
                return try await StudioWork.run { try studioPreview(args) }
            case "character_studio_export":
                return try await StudioWork.run { try studioExport(args, in: scene) }
            case "character_studio_review_add":
                return try await publishReview(StudioWork.run { try prepareAddition(args, in: scene) })
            case "character_studio_inspect":
                if args["character"] == nil {
                    let items = scene.objectOrder.compactMap { scene.objects[$0] }
                    let list = items.compactMap { StudioFigure($0, in: scene) }
                    let portraits = items.compactMap(StudioHead.init)
                    return .json(.object(["characters": .array(list.map { .object($0.identity(in: scene)) }),
                                          "portraits": .array(portraits.map { $0.identity(in: scene) }),
                                          "readOnly": .bool(scene.isReadOnly)]))
                }
                let name = try requireString("character", in: args)
                if let head = try studioHead(name, in: scene) { return .json(head.inspect(in: scene)) }
                return .json(try studioFigure(name, in: scene).inspect(in: scene))
            case "character_studio_review":
                return try publishReview(reviewStudio(args, in: scene))
            case "character_studio_apply":
                return try await applyStudio(args, in: scene)
            default: throw MCPToolGuide.unknownTool(tool)
            }
        } catch let error as PolyCoreError {
            throw MCPToolError(code: "CHARACTER_REFUSED", message: error.localizedDescription + " Nothing was changed.")
        } catch let error as DecodingError {
            throw Self.invalidStudioField(error)
        } catch is CancellationError { throw ServedCall.stopped }
    }

    private static func invalidStudioField(_ error: DecodingError, prefix: [String] = []) -> MCPToolError {
        let path: [any CodingKey]
        switch error {
        case .typeMismatch(_, let context), .valueNotFound(_, let context), .dataCorrupted(let context):
            path = context.codingPath
        case .keyNotFound(let key, let context): path = context.codingPath + [key]
        @unknown default: path = []
        }
        let field = (prefix + path.map(\.stringValue)).joined(separator: ".")
        return refused(field.isEmpty ? "Check the Studio document format." : "Check the type and size of \(field).")
    }

    func portraitInspection(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> DocumentSnapshot {
        let lighting = args["portraitLighting"]
        let inspection = args["portraitMode"]
        let orbiting = ["portraitYaw", "portraitPitch", "portraitZoom"].contains { args[$0] != nil }
        guard args["portraitCharacter"] != nil || inspection != nil || lighting != nil || orbiting else { return scene }
        guard let character = args["portraitCharacter"]?.stringValue, inspection != nil || lighting != nil || orbiting else {
            throw Self.refused("Give portraitCharacter with an inspection, light or orbit setting.")
        }
        // Only these two preview paths support a standalone Head II.
        let traced = inspection?.stringValue == "traced"
        let preview = traced || inspection?.stringValue == "film"
        let subject: ObjectID
        let portraitID: ObjectID?
        if preview, let head = try studioHead(character, in: scene) {
            subject = head.object.id
            portraitID = subject
        } else {
            let figure = try studioFigure(character, in: scene)
            subject = figure.body.id
            portraitID = figure.portraitID
        }
        var copy = scene
        if preview {
            let engine: RenderEngineKind = traced ? .pathTracer : .raster
            let mode: ShadingMode = traced ? .pathTraced : .sceneLit
            guard try renderEngineKind(args, or: engine) == engine,
                  args["shadingMode"] == nil || args["shadingMode"]?.stringValue == mode.rawValue,
                  args["viewLight"] == nil, lighting == nil, args["portraitFinish"] == nil,
                  args["aovDir"] == nil, Self.tracingProperties.keys.allSatisfy({ args[$0] == nil }),
                  scene.compositeGraph?.isActive != true else {
                throw Self.refused(traced ?
                    "Traced uses the pathtracer with the scene lights. Omit tracing options, light overrides and the compositor." :
                    "Film uses sceneLit raster with the scene lights. Omit tracing options, light overrides and the compositor.")
            }
            if traced {
                guard args["size"] == nil, args["region"] == nil, args["samples"] == nil,
                      args["width"] == nil || args["width"]?.intValue == StudioPortraitFilm.width,
                      args["height"] == nil || args["height"]?.intValue == StudioPortraitFilm.height,
                      args["transparent"] == nil || args["transparent"]?.boolValue == false,
                      args["estimateOnly"] == nil || args["estimateOnly"]?.boolValue == false else {
                    throw Self.refused("Traced is a complete opaque 512 × 640 preview. Omit size, region, samples and estimates.")
                }
            }
            guard let view = args["camera"]?.stringValue, !view.isEmpty,
                  let take = args["clip"]?.stringValue, !take.isEmpty,
                  try resolveObject(view, in: scene).kind.cameraData != nil else {
                throw Self.refused("Give an explicit camera and clip for the portrait preview.")
            }
            _ = try resolveClip(take, in: scene)
            guard let head = portraitID else { throw Self.refused("Preview requires a Head II portrait.") }
            copy = try StudioPortraitFilm.preview(in: scene, portrait: head)
        } else if let inspection {
            guard let mode = inspection.stringValue, ["bare", "clay", "bareClay"].contains(mode) else {
                throw Self.refused("Choose traced, film, bare, clay or bareClay for portraitMode.")
            }
            copy = try StudioCranialDepth.inspection(in: scene, person: subject,
                                                     hideHair: mode != "clay", clay: mode != "bare")
        }
        if let lighting {
            guard let name = lighting.stringValue, let light = StudioPortraitLighting(rawValue: name),
                  args["viewLight"] == nil, let take = args["clip"]?.stringValue, !take.isEmpty,
                  inspection != nil || StudioCranialDepth(in: scene, person: subject) != nil else {
                throw Self.refused("Choose a fitted portrait, a clip and studio, sun or side lighting. Omit viewLight.")
            }
            let id = try resolveClip(take, in: scene).id
            copy = try light.preview(in: copy, clipID: id)
        }
        if orbiting {
            guard let view = args["camera"]?.stringValue, let take = args["clip"]?.stringValue, !take.isEmpty,
                  inspection != nil || lighting != nil || StudioCranialDepth(in: scene, person: subject) != nil ||
                  portraitID.flatMap({ PortraitProportions(in: scene, portrait: $0) }) != nil else {
                throw Self.refused("Give a fitted portrait, Front or Gaze front camera and explicit clip.")
            }
            func angle(_ name: String, or fallback: Double) throws -> Double {
                guard let value = args[name] else { return fallback }
                guard let n = value.doubleValue, n.isFinite else { throw Self.refused("Give a number for " + name + ".") }
                return n
            }
            let orbit = try StudioPortraitOrbit(yaw: angle("portraitYaw", or: 0), pitch: angle("portraitPitch", or: 0),
                                                zoom: angle("portraitZoom", or: 1))
            copy = try orbit.preview(in: copy, camera: resolveObject(view, in: scene).id, clipID: resolveClip(take, in: scene).id)
        }
        return copy
    }

    private func studioHead(_ name: String, in scene: DocumentSnapshot) throws -> StudioHead? {
        let word = name.lowercased()
        let heads = scene.objectOrder.compactMap { scene.objects[$0] }
            .filter { $0.id.uuidString.lowercased() == word || $0.name.lowercased() == word }
            .compactMap(StudioHead.init)
        guard let head = heads.first else { return nil }
        guard heads.count == 1, matchingBodies(name, in: scene).isEmpty else {
            throw Self.refused("That name is ambiguous. Use one portraitID from character_studio_inspect.")
        }
        return head
    }

    private func matchingBodies(_ name: String, in scene: DocumentSnapshot) -> [SceneObject] {
        let word = name.lowercased()
        return scene.objectOrder.compactMap { scene.objects[$0] }.filter { object in
            guard let id = object.kind.meshData?.skinBinding?.skeletonID, let rig = scene.skeletons[id],
                  rig.carrier?.objectID == object.id else { return false }
            return [object.id.uuidString, id.uuidString, object.name.lowercased(), rig.name.lowercased()].contains(word)
        }
    }

    private func studioFigure(_ name: String, in scene: DocumentSnapshot) throws -> StudioFigure {
        let matches = matchingBodies(name, in: scene)
        guard matches.count == 1, let body = matches.first, let figure = StudioFigure(body, in: scene) else {
            throw MCPToolError(code: "INVALID_CHARACTER", message: "‘\(name)’ must identify exactly one human body with its own armature.",
                               suggestedAction: "Call character_studio_inspect without arguments and use a characterID.")
        }
        return figure
    }

    private struct Proposal {
        let review: StudioReview
        let details: [String: JSONValue]
    }

    /// Keep both native edits in the same reviewed transaction. Each group is optional,
    /// including on projects where the other group has been customized beyond recognition.
    private func portraitChanges(_ patch: JSONValue, figure: StudioFigure, in scene: DocumentSnapshot,
                                 lockChecks: inout [ObjectID]) throws -> [DocumentCommand] {
        guard let head = figure.portraitID else {
            throw Self.refused("Choose a body with one fitted Head II portrait.")
        }
        guard let fields = patch.objectValue, !fields.isEmpty else {
            throw Self.refused("Give at least one portrait slider.")
        }
        var values = [String: Double]()
        for (name, value) in fields {
            guard Self.portraitFields["properties"]?[name] != nil,
                  let amount = value.doubleValue, (-1...1).contains(amount) else {
                throw Self.refused("Use an available portrait slider from -1 to 1. Check portrait.\(name).")
            }
            values[name] = amount
        }
        let shape = ["shoulders", "chest", "waist", "hips"].contains { values[$0] != nil }
        lockChecks = [head]
        for id in lockChecks where scene.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
        var edits = [DocumentCommand]()
        if shape {
            guard let saved = PortraitProportions(in: scene, portrait: head) else {
                throw Self.refused("Restore the fitted body and clothing before shaping this portrait.")
            }
            var form = saved
            if let value = values["shoulders"] { form.shoulders = value }
            if let value = values["chest"] { form.chest = value }
            if let value = values["waist"] { form.waist = value }
            if let value = values["hips"] { form.hips = value }
            if form != saved {
                edits.append(try form.command(in: scene, portrait: head))
            }
        }
        if values["age"] != nil || values["skinTone"] != nil {
            guard let saved = PortraitComplexion(in: scene, portrait: head) else {
                throw Self.refused("Restore the fitted portrait's independent skin controls first.")
            }
            var look = saved
            if let value = values["age"] { look.age = value }
            if let value = values["skinTone"] { look.skinTone = value }
            if look != saved { edits.append(try look.command(in: scene, portrait: head)) }
        }
        return edits
    }

    /// Style the bound grooms first. The take must be built from that exact
    /// appearance, with the same revision it will see inside the final batch.
    private func reviewGroom(_ patch: JSONValue, figure: StudioFigure, in scene: DocumentSnapshot) throws -> Proposal {
        guard let head = figure.portraitID, let saved = PortraitHair(in: scene, portrait: head),
              let fields = patch.objectValue, !fields.isEmpty,
              fields.keys.allSatisfy({ Self.groomFields["properties"]?[$0] != nil }) else {
            throw Self.refused("Choose a fitted Head II portrait and give clump, frizz, luster, children or breeze.")
        }
        let locks = [head] + saved.hosts
        for id in locks where scene.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
        var style = saved
        if let value = fields["clump"]?.doubleValue { style.clump = value }
        if let value = fields["frizz"]?.doubleValue { style.frizz = value }
        if let value = fields["luster"]?.doubleValue { style.luster = value }
        if let value = fields["children"]?.intValue { style.children = value }
        let breeze = fields["breeze"]?.doubleValue ?? 0
        var commands = [DocumentCommand]()
        var preview = scene
        func stage(_ command: DocumentCommand) throws {
            try Task.checkCancellation()
            preview = try DocumentReducer.apply(command: command, to: preview, selection: .init(),
                                                nextRevision: scene.revision).get().snapshot
            commands.append(command)
        }
        var details: [String: JSONValue] = ["groom": patch, "before": try figure.state(in: scene)]
        if style != saved { try stage(style.command(in: scene, portrait: head)) }
        if breeze != 0 {
            guard PortraitActing.supports(in: preview, portrait: head) else {
                throw Self.refused("Select this portrait's editable performance before adding a breeze.")
            }
            let made = try PortraitBreeze.command(in: preview, portrait: head, strength: breeze)
            try stage(made.command)
            guard preview.shownClip?.id == made.clip.id else { throw Self.refused("The breeze take must be selected.") }
            details["clipID"] = .string(made.clip.id.uuidString)
            details["clip"] = .string(made.clip.name)
        }
        guard let actor = preview.objects[figure.body.id], let changed = StudioFigure(actor, in: preview),
              changed.portraitID == head else { throw Self.refused("Keep the portrait attached to its body.") }
        let after = try changed.state(in: preview)
        guard after["groom"] != nil, after != details["before"] else {
            throw Self.refused("Change at least one hair setting or give a nonzero breeze.")
        }
        details["after"] = after
        let command = DocumentCommand.batch(commands: commands, label: "Style portrait hair")
        let review = StudioReview(scene: scene, character: figure.body.id,
                                  command: command, lockChecks: locks)
        return Proposal(review: review, details: details)
    }

    /// Both hosts preview the actual take. Store the command with its generated IDs
    /// so accepting a checkpoint selects exactly the clip the artist reviewed.
    private func reviewPerformance(_ patch: JSONValue, figure: StudioFigure, in scene: DocumentSnapshot) throws -> Proposal {
        guard let head = figure.portraitID, let fields = patch.objectValue, !fields.isEmpty,
              fields.keys.allSatisfy({ Self.performanceFields["properties"]?[$0] != nil }) else {
            throw Self.refused("Choose a fitted Head II portrait and give glance, blink, smile, breath or speech.")
        }
        guard !scene.effectiveLocked(objectID: head) else { throw PolyCoreError.objectLocked(head) }
        var acting = PortraitActing()
        // Both hosts validate the nested types. Keep value bounds and cue parsing
        // with the native command so Studio and scripts reject the same takes.
        acting.glance = fields["glance"]?.doubleValue ?? 0
        acting.blink = fields["blink"]?.doubleValue ?? 0
        acting.smile = fields["smile"]?.doubleValue ?? 0
        acting.breath = fields["breath"]?.doubleValue ?? 0
        acting.speech = fields["speech"]?.stringValue ?? ""
        let made = try acting.command(in: scene, portrait: head)
        let preview = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        // Breathing can add a linked shape on the carrier as well as the shirt.
        guard let actor = preview.objects[figure.body.id], let changed = StudioFigure(actor, in: preview),
              changed.portraitID == head, preview.shownClip?.id == made.clip.id else {
            throw Self.refused("The reviewed take must remain active on this fitted portrait.")
        }
        let review = StudioReview(scene: scene, character: figure.body.id,
                                  command: made.command, lockChecks: [head])
        return Proposal(review: review, details: [
            "before": try figure.state(in: scene), "after": try changed.state(in: preview),
            "performance": patch, "clipID": .string(made.clip.id.uuidString), "clip": .string(made.clip.name),
            "firstFrame": .int(Int64(made.clip.startFrame)), "lastFrame": .int(Int64(made.clip.endFrame))
        ])
    }

    private func reviewPhotos(_ args: [String: JSONValue], name: String, in scene: DocumentSnapshot) throws -> Proposal {
        guard args.count == 3, let front = args["frontPhoto"]?.stringValue, let side = args["profilePhoto"]?.stringValue else {
            throw Self.refused("Review frontPhoto and profilePhoto together, separately from other edits.")
        }
        func photo(_ name: String) throws -> CGImage {
            let items = scene.referencePictures.filter { $0.name == name || $0.id.uuidString.caseInsensitiveCompare(name) == .orderedSame }
            guard items.count == 1, let picture = items.first, let image = scene.images[picture.imageID], !image.isMissingOrCorrupt else {
                throw Self.refused("Use one existing reference picture name or ID per view.")
            }
            return try StudioPhotoFit.read(image.encodedBytes)
        }

        return try reviewPortrait(name, in: scene) { person in
            guard let data = scene.objects[person]?.kind.meshData else { throw Self.refused("Choose a portrait mesh.") }
            let fit = try StudioPhotoFit.fit(in: scene, person: person, front: photo(front), profile: photo(side))
            return StudioPhotoFit.command(fit, for: person, existing: data.shapeKeys)
        }
    }

    // Edit the visible head even when the caller selected its carrier. Iona's
    // photo controls live directly on its carrier.
    private func reviewPortrait(_ name: String, in scene: DocumentSnapshot,
                                edit: (ObjectID) throws -> DocumentCommand) throws -> Proposal {
        let person: ObjectID, character: ObjectID
        if let head = try studioHead(name, in: scene) {
            person = head.object.id
            character = person
        } else {
            let figure = try studioFigure(name, in: scene)
            character = figure.body.id
            person = figure.portraitID ?? character
        }
        for id in [character, person] where scene.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }
        let command = try edit(person)
        let preview = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        guard preview.objects[person] != scene.objects[person] || preview.materials != scene.materials else {
            throw Self.refused("The portrait already matches this edit.")
        }
        func state(_ snapshot: DocumentSnapshot) throws -> JSONValue {
            if let item = snapshot.objects[character] {
                if let head = StudioHead(item) { return head.state(in: snapshot) }
                if let body = StudioFigure(item, in: snapshot) { return try body.state(in: snapshot) }
            }
            throw Self.refused("The portrait is no longer available.")
        }
        let review = StudioReview(scene: scene, character: character,
                                  command: command, lockChecks: [person])
        return Proposal(review: review, details: ["before": try state(scene), "after": try state(preview)])
    }

    private func reviewStudio(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> Proposal {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        let name = try requireString("character", in: args)
        if args["relightSkin"] != nil || args["skinLightMode"] != nil {
            guard args.count == 2 else {
                throw Self.refused("Review one skin lighting setting with character alone.")
            }
            return try reviewPortrait(name, in: scene) { portrait in
                guard let item = scene.objects[portrait], StudioHead(item) != nil,
                      let light = PortraitSkinLight(in: scene, portrait: portrait) else {
                    throw Self.refused("Choose a Head II portrait with skinLightMode in its inspected state.")
                }
                if let value = args["skinLightMode"]?.stringValue, let mode = PortraitSkinLight.Mode(rawValue: value) {
                    return try light.command(in: scene, portrait: portrait, mode: mode)
                }
                guard let enabled = args["relightSkin"]?.boolValue else {
                    throw Self.refused("Choose source, even, detail or softLids, or give relightSkin a true or false value.")
                }
                return try light.command(in: scene, portrait: portrait, enabled: enabled)
            }
        }
        if args["frontPhoto"] != nil || args["profilePhoto"] != nil {
            return try reviewPhotos(args, name: name, in: scene)
        }
        let figure = try studioFigure(name, in: scene)
        let id = figure.body.id
        guard !scene.effectiveLocked(objectID: id) else { throw PolyCoreError.objectLocked(id) }
        guard let data = figure.body.kind.meshData else { throw Self.refused("Choose a bound body mesh.") }
        if let groom = args["groom"] {
            guard args.count == 2 else { throw Self.refused("Review portrait hair separately from other edits.") }
            return try reviewGroom(groom, figure: figure, in: scene)
        }
        if let performance = args["performance"] {
            guard args.count == 2 else { throw Self.refused("Review a portrait performance separately from other edits.") }
            return try reviewPerformance(performance, figure: figure, in: scene)
        }
        let lipFinish = args["lipTint"] != nil || args["lipGloss"] != nil
        let styling = ["hairRoots", "hairTips", "hairChildren", "hairClump", "hairFlyaways", "hairLuster"].contains { args[$0] != nil }
        let target = args["heightMeters"]?.doubleValue
        if let target, !(0.1...20).contains(target) { throw Self.refused("heightMeters goes from 0.1 to 20.") }
        var commands = [DocumentCommand](), lockChecks = [ObjectID]()
        if let patch = args["portrait"] {
            guard args.keys.allSatisfy({ ["character", "heightMeters", "portrait"].contains($0) }) else {
                throw Self.refused("Review portrait sliders with optional heightMeters. Edit facial shape keys on the portrait object separately.")
            }
            commands += try portraitChanges(patch, figure: figure, in: scene, lockChecks: &lockChecks)
        }
        if let face = args["face"]?.objectValue {
            guard face["character"] == nil else { throw Self.refused("Give character only at the top level.") }
            try Self.checkSettings(of: "character_face", in: face)
            guard scene.objectsUsingMesh(data.meshID).count == 1 else { throw Self.refused("Make the body mesh unique before shaping its face.") }
            commands += try Self.faceEdits(face, on: id, in: scene)
        }
        if let weights = args["weights"]?.objectValue {
            guard !weights.isEmpty else { throw Self.refused("Give at least one shape key weight.") }
            var used = Set<ShapeKeyID>()
            for (name, input) in weights.sorted(by: { $0.key < $1.key }) {
                let keys = data.shapeKeys.filter { $0.name == name || $0.id.uuidString == name.lowercased() }
                guard keys.count == 1, let key = keys.first, used.insert(key.id).inserted else {
                    throw Self.refused("‘\(name)’ must identify one shape key only once. Use its UUID from character_studio_inspect.")
                }
                guard let weight = input.doubleValue, key.range.contains(weight) else {
                    throw Self.refused("‘\(key.name)’ takes a number from \(key.range.lowerBound) to \(key.range.upperBound).")
                }
                if let reason = scene.portraitWeightRestriction(key.id, on: id) {
                    throw Self.refused(reason)
                }
                guard key.id != StudioPortraitAppearance.reliefID(id) else {
                    throw Self.refused("Set age directly to keep skin, hair and facial relief together.")
                }
                commands.append(.setShapeKeyWeight(objectID: id, shapeKeyID: key.id, weight: weight))
            }
        }
        if args["age"] != nil || args["skinTone"] != nil || args["irisColor"] != nil || styling || lipFinish {
            guard args["face"] == nil else { throw Self.refused("Review procedural face settings separately.") }
            var look = StudioPortraitAppearance(in: scene, person: id)
            if let input = args["age"] {
                guard let value = input.doubleValue else { throw Self.refused("Use a numeric age offset.") }
                look.age = value
            }
            if let input = args["skinTone"] {
                guard let value = input.doubleValue else { throw Self.refused("Use a numeric skinTone offset.") }
                look.skinTone = value
            }
            if lipFinish {
                guard look.hasLipFinish else {
                    throw Self.refused("Choose a portrait with a separate mapped lip material without driven color or roughness.")
                }
                if let input = args["lipTint"] {
                    guard let value = input.doubleValue else { throw Self.refused("Use a number for lipTint.") }
                    look.lipTint = value
                }
                if let input = args["lipGloss"] {
                    guard let value = input.doubleValue else { throw Self.refused("Use a number for lipGloss.") }
                    look.lipGloss = value
                }
            }
            if let input = args["irisColor"] {
                guard let rgb = input.vec3Value, input.arrayValue?.count == 3 else {
                    throw Self.refused("Use three numbers for irisColor.")
                }
                look.irisColor = rgb
            }
            if styling {
                guard var style = look.strands else { throw Self.refused("Choose a portrait with fitted strand hair.") }
                if let input = args["hairChildren"] {
                    guard let count = input.intValue else { throw Self.refused("Use a whole number for hairChildren.") }
                    style.children = count
                }
                if let input = args["hairClump"] {
                    guard let clump = input.doubleValue else { throw Self.refused("Use a number for hairClump.") }
                    style.clump = clump
                }
                if let input = args["hairFlyaways"] {
                    guard let amount = input.doubleValue else { throw Self.refused("Use a number for hairFlyaways.") }
                    style.flyaways = amount
                }
                if let input = args["hairLuster"] {
                    guard let shine = input.doubleValue else { throw Self.refused("Use a number for hairLuster.") }
                    style.luster = shine
                }
                if args["hairRoots"] != nil || args["hairTips"] != nil {
                    guard var tint = style.tint else { throw Self.refused("Restore the original hair maps before tinting this portrait.") }
                    func color(_ name: String, saved: SIMD3<UInt8>) throws -> SIMD3<UInt8> {
                        guard let input = args[name] else { return saved }
                        guard let value = input.stringValue, value.utf8.count == 7, value.hasPrefix("#"),
                              value.dropFirst().allSatisfy(\.isHexDigit),
                              let code = UInt32(value.dropFirst(), radix: 16) else {
                            throw Self.refused("Use #RRGGBB for \(name), for example #B28A70.")
                        }
                        return SIMD3(UInt8(code >> 16), UInt8((code >> 8) & 255), UInt8(code & 255))
                    }
                    tint.roots = try color("hairRoots", saved: tint.roots)
                    tint.tips = try color("hairTips", saved: tint.tips)
                    style.tint = tint
                }
                look.strands = style
            }
            commands.append(try look.edit(in: scene, person: id))
        }
        if let input = args["cranialDepthMM"] {
            guard args["face"] == nil, let value = input.doubleValue,
                  let depth = StudioCranialDepth(in: scene, person: id) else {
                throw Self.refused("Use an Iona portrait with its fitted hair and review procedural face changes separately.")
            }
            if value != depth.millimeters { commands.append(try depth.edit(in: scene, to: value)) }
        }
        guard target != nil || !commands.isEmpty else { throw Self.refused("Change groom, performance, portrait, heightMeters, cranialDepthMM, age, skinTone, irisColor, lip finish, hair, face or weights to review.") }

        // Use the same reducer as a commit, on a disposable snapshot. Resizing comes last because
        // shaping the face can change the crown. It leaves mesh, bind data and authored clips editable.
        let label = "Character Studio – \(figure.body.name)"
        let before = try figure.state(in: scene)
        var preview = scene
        func simulate(_ edits: [DocumentCommand]) throws -> StudioFigure {
            preview = try DocumentReducer.apply(command: .batch(commands: edits, label: label), to: preview, selection: .init()).get().snapshot
            guard let object = preview.objects[id], let changed = StudioFigure(object, in: preview) else { throw Self.refused("This edit would detach the rig.") }
            return changed
        }
        var after = before
        if !commands.isEmpty {
            let changed = try simulate(commands)
            after = try changed.state(in: preview)
        }
        if let target, let height = after["measurements"]?["height"]?.doubleValue, abs(height - target) > 1e-9 {
            var transform = figure.body.transform
            transform.scale *= target / height
            let scale = DocumentCommand.setTransform(objectID: id, transform: transform)
            commands.append(scale)
            let resized = try simulate([scale])
            after = try resized.state(in: preview)
        }
        if args["portrait"] != nil {
            lockChecks += scene.garments(on: id).filter { scene.objects[$0] != preview.objects[$0] }
        }
        guard before != after else { throw Self.refused("These settings already match the character.") }
        try Task.checkCancellation()
        let review = StudioReview(scene: scene, character: id,
                                  command: .batch(commands: commands, label: label), lockChecks: lockChecks)
        return Proposal(review: review, details: ["before": before, "after": after])
    }

    private func prepareAddition(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> Proposal {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard !scene.collectionChainLocked(scene.rootCollectionID) else { throw Self.refused("Unlock the destination collection.") }
        let portrait: SceneObject?
        if let source = args["portrait"]?.stringValue {
            let (head, _, _) = try resolveMeshObject(source, in: scene)
            guard !scene.effectiveLocked(objectID: head.id) else { throw PolyCoreError.objectLocked(head.id) }
            portrait = head
        } else {
            portrait = nil
        }
        var draft: StudioCharacter
        if let recipe = args["recipe"] {
            draft = try Self.readRecipe(recipe)
        } else if portrait != nil {
            draft = .portraitBody
        } else {
            throw Self.refused("Give a complete Studio recipe or a portrait mesh.")
        }
        let place: SIMD3<Double>
        let made: StudioCharacter.Result
        if let portrait {
            place = args["translation"]?.vec3Value ?? .zero
            if args["recipe"] == nil {
                made = try StudioCharacter.makePortraitBody(portrait.id, in: scene, at: place)
            } else {
                made = try draft.makeWithPortrait(portrait.id, in: scene, at: place)
            }
        } else {
            draft.name = draft.sceneName(in: scene)
            place = args["translation"]?.vec3Value ?? Self.figurePlace(in: scene, height: draft.height, turn: 0)
            made = try draft.make(in: scene, at: place)
        }
        guard let body = made.scene.objects[made.bodyID], let figure = StudioFigure(body, in: made.scene),
              !made.scene.effectiveLocked(objectID: body.id) else { throw Self.refused("Cannot insert an editable figure here.") }
        let review = StudioReview(scene: scene, character: body.id,
                                  command: made.command, lockChecks: portrait == nil ? [] : scene.objectOrder)
        var details: [String: JSONValue] = [
            "character": .string(body.name), "skeletonID": .string(made.skeletonID.uuidString),
            "translation": .from(place), "before": .null, "after": try figure.state(in: made.scene)
        ]
        if let portrait {
            details["portraitID"] = .string(portrait.id.uuidString)
            details["clipID"] = made.clipID.map { .string($0.uuidString) } ?? .null
            details["before"] = .object(["portrait": .string(portrait.name)])
        }
        return Proposal(review: review, details: details)
    }


    /// A generic rig can have no carrier. Locks apply to every mesh deformed
    /// by this skeleton, including clothes that share the character's rig.
    private func prepareBake(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> Proposal {
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        let rig = try resolveSkeleton(requireString("skeleton", in: args), in: scene)
        let joint = try resolveJoint(requireString("joint", in: args), in: rig)
        let clipName = try requireString("clip", in: args)
        guard !clipName.isEmpty else { throw Self.refused("Choose a source clip by name or UUID.") }
        let clip = try resolveClip(clipName, in: scene)
        guard let changes = args["controls"]?.objectValue else {
            throw Self.refused("Supply controls, or {} to use existing settings or native defaults.")
        }
        let carrier = rig.carrier?.objectID
        let bound = scene.objectOrder.filter { id in
            id == carrier || scene.objects[id]?.kind.meshData?.skinBinding?.skeletonID == rig.id
        }
        for id in bound where scene.effectiveLocked(objectID: id) { throw PolyCoreError.objectLocked(id) }

        let saved = rig.bodyDynamics?.first { $0.joint == joint.id }
        let previous = try Self.studioJSON(saved?.settings ?? DynamicBone())
        guard changes.allSatisfy({ previous[$0.key] != nil && !$0.value.isNull }) else {
            throw Self.refused("Use the listed dynamic bone settings. Omit a value to keep it.")
        }
        let merged = try Self.patched(previous, with: changes)
        let settings = try JSONDecoder().decode(DynamicBone.self, from: JSONEncoder().encode(merged))
        guard settings.valid, try Self.studioJSON(settings) == merged else {
            throw Self.refused("Check the ranges of the dynamic bone settings.")
        }
        let command = try DynamicMotion.bakeCommand(in: scene, rigID: rig.id, clipID: clip.id, joint: joint.id, settings: settings)
        let after = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        guard let id = after.renderSettings.activeClipID, scene.clips[id] == nil, let take = after.clips[id],
              after.clips[clip.id] == clip else { throw Self.refused("Could not verify a separate baked take.") }
        let review = StudioReview(scene: scene, character: carrier,
                                  command: command, lockChecks: bound)
        return Proposal(review: review, details: [
            "skeletonID": .string(rig.id.uuidString), "skeleton": .string(rig.name),
            "copyNote": scene.editableCopyNote(of: clip.id).map { .string($0) } ?? .null,
            "jointID": .string(joint.id.uuidString), "joint": .string(joint.name),
            "before": .object(["clipID": .string(clip.id.uuidString), "clip": .string(clip.name),
                               "controls": saved == nil ? .null : previous]),
            "after": .object(["clipID": .string(id.uuidString), "clip": .string(take.name),
                              "controls": try Self.studioJSON(settings),
                              "firstFrame": .int(Int64(take.startFrame)), "lastFrame": .int(Int64(take.endFrame))])
        ])
    }

    private func publishReview(_ proposal: Proposal) throws -> MCPToolCallResult {
        try Task.checkCancellation()
        let review = proposal.review
        studioReview.withLock { $0 = review }
        var fields = proposal.details
        fields["applied"] = .bool(false)
        fields["checkpoint"] = .string(review.checkpoint)
        fields["characterID"] = review.character.map { .string($0.uuidString) } ?? .null
        fields["documentID"] = .string(review.mark.project.uuidString)
        fields["revision"] = .int(Int64(clamping: review.mark.revision))
        fields["semanticHash"] = .string(review.hash)
        fields["undoLabel"] = .string(review.command.undoLabel)
        fields["next"] = .string("Show the proposed changes to the person. Only after approval, call character_studio_apply with this checkpoint and accept true.")
        return .json(.object(fields))
    }

    func runStudioCopyTool(_ name: String, arguments: [String: JSONValue]) async -> MCPToolCallResult {
        do {
            let relighting = name == "character_studio_edit" && (arguments.keys.contains("relightSkin") || arguments.keys.contains("skinLightMode"))
            let args = relighting ? arguments : arguments.filter { !$0.value.isNull }
            guard let schema = Self.studioCopySchemas.first(where: { $0.name == name })?.inputSchema,
                  args.keys.allSatisfy({ schema["properties"]?[$0] != nil }) else { throw Self.refused("Unknown Studio script setting.") }
            if let problem = Self.mistyped(.object(args), schema, "arguments") { throw Self.refused(problem) }
            let scene = await host.readSnapshot()
            let proposal: Proposal
            if name == "character_studio_bake" {
                proposal = try await StudioWork.run { try prepareBake(args, in: scene) }
            } else if name == "character_studio_add" {
                proposal = try await StudioWork.run { try prepareAddition(args, in: scene) }
            } else {
                proposal = try reviewStudio(args, in: scene)
            }
            try Task.checkCancellation()
            let command = proposal.review.command
            _ = try await applyRigging(command, from: scene, label: command.undoLabel)
            var fields = proposal.details
            fields["characterID"] = proposal.review.character.map { .string($0.uuidString) } ?? .null
            return .json(.object(fields))
        } catch let error as MCPToolError {
            return .error(code: error.code, message: error.message)
        } catch { return .error(code: "CHARACTER_REFUSED", message: error.localizedDescription) }
    }

    private func applyStudio(_ args: [String: JSONValue], in scene: DocumentSnapshot) async throws -> MCPToolCallResult {
        let checkpoint = try requireString("checkpoint", in: args)
        guard args["accept"]?.boolValue == true else {
            throw MCPToolError(code: "REVIEW_REQUIRED", message: "The reviewed change needs explicit acceptance. Nothing was changed.")
        }
        // Claim it once, even if two calls arrive together. Never accept a replacement target or edit at this point.
        let review = studioReview.withLock { pending -> StudioReview? in
            guard pending?.checkpoint == checkpoint else { return nil }
            defer { pending = nil }
            return pending
        }
        guard let review else {
            throw MCPToolError(code: "REVIEW_REQUIRED", message: "No matching pending checkpoint. Review the edit again on this connection.")
        }
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        for id in review.lockChecks + [review.character].compactMap({ $0 }) where scene.effectiveLocked(objectID: id) {
            throw PolyCoreError.objectLocked(id)
        }
        guard SceneMark(scene) == review.mark, scene.comparisonHash() == review.hash else {
            throw MCPToolError(code: "DOCUMENT_CHANGED", message: "The project changed after review. Inspect and review again. Nothing was applied.")
        }
        try Task.checkCancellation()
        let done = try await applyRigging(review.command, from: scene, label: review.command.undoLabel)
        return .json(.object([
            "applied": .bool(true), "characterID": review.character.map { .string($0.uuidString) } ?? .null,
            "documentID": .string(done.documentID.uuidString), "revision": .int(Int64(clamping: done.revision)),
            "semanticHash": .string(done.comparisonHash()), "previousHash": .string(review.hash),
            "undoLabel": .string(review.command.undoLabel),
            "next": .string("Inspect or capture the result. If this is still the last edit, scene_undo takes it back in one step.")
        ]))
    }
}

/// A Debug preview prepares several nested document reductions and can
/// exhaust the cooperative pool's small stacks. Only synchronous draft work
/// goes here. Preserve task-local context, cancellation and host isolation.
final class StudioWork: TaskExecutor {
    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        let thread = Thread { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
        thread.name = "MacPoly Studio draft"
        thread.stackSize = 8 << 20
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    static func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let task = Task(executorPreference: StudioWork()) {
            try Task.checkCancellation()
            return try work()
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

// MARK: - Editable Studio drafts

extension MCPToolRegistry {
    private static func recipeJSON(_ draft: StudioCharacter) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: draft.encoded())
    }

    private static func readRecipe(_ value: JSONValue?) throws -> StudioCharacter {
        guard let value, value.objectValue != nil else { throw refused("Give a complete Studio recipe.") }
        return try checkedRecipe(JSONEncoder().encode(value))
    }

    private static func checkedRecipe(_ data: Data) throws -> StudioCharacter {
        let draft = try StudioCharacter.read(data)
        // Codable ignores extra keys, including future nested fields. A round
        // trip must preserve the entire supplied draft before we allow edits.
        let supplied = try JSONDecoder().decode(JSONValue.self, from: data)
        guard try recipeJSON(draft) == supplied else {
            throw refused("This draft contains unknown or lossy settings. Use a recipe from this version of Studio.")
        }
        return draft
    }

    private static func patched(_ base: JSONValue, with changes: [String: JSONValue], depth: Int = 0) throws -> JSONValue {
        guard depth < 32 else { throw refused("Studio changes are nested too deeply.") }
        var fields = base.objectValue ?? [:]
        for (name, value) in changes {
            if value.isNull {
                guard fields.removeValue(forKey: name) != nil else { throw refused("No stored setting named \(name) to clear.") }
            } else if let nested = value.objectValue {
                fields[name] = try patched(fields[name] ?? .object([:]), with: nested, depth: depth + 1)
            } else {
                fields[name] = value
            }
        }
        return .object(fields)
    }

    private static func editing(_ draft: StudioCharacter, facePreset: String?, changes: [String: JSONValue]) throws -> StudioCharacter {
        guard changes["version"] == nil else { throw refused("Studio chooses the document version.") }
        if draft.hasGuideLocks && changes["grooming"] != nil {
            throw refused("Use character_studio_groom to edit a recipe with locked guides.")
        }
        var changes = changes
        var draft = draft
        if let study = changes.removeValue(forKey: "portraitStudy") {
            guard study.isNull || study.boolValue != nil else { throw refused("Use true, false or null for portraitStudy.") }
            draft.portraitStudy = study.boolValue
        }
        // Select the native recipe version before merging partial controls.
        // The named cut and its guide edits remain in the draft while hidden.
        if let strands = changes["strandHair"] {
            if strands.isNull {
                changes.removeValue(forKey: "strandHair")
                draft.strandHair = nil
            } else {
                guard strands.objectValue != nil else { throw refused("Use an object or null for strandHair.") }
                if draft.strandHair == nil { draft.strandHair = .init() }
            }
        }
        if draft.strandHair != nil && changes["grooming"] != nil {
            throw refused("Clear strandHair before changing the layered cut's guides.")
        }
        if let choice = changes.removeValue(forKey: "portraitMaterials") {
            guard choice.isNull || choice.boolValue != nil else { throw refused("Use true, false or null for portraitMaterials.") }
            draft.portraitMaterials = choice.boolValue
        }
        // Native patchers own defaults, linked sides and recipe versions.
        // Clear a removed section first so that swaps fit the document budget.
        let sections: [(String, (StudioCharacter, Data) throws -> StudioCharacter)] = [
            ("breastDynamics", { try $0.applyingBreastDynamicsPatch($1) }),
            ("lowerBodyDynamics", { try $0.applyingLowerBodyDynamicsPatch($1) }),
            ("upperBodyDynamics", { try $0.applyingUpperBodyDynamicsPatch($1) })
        ]
        let cleared = Set(StudioCharacter.DynamicsGroup.allCases.filter { changes[$0.rawValue]?.isNull == true })
        for clearing in [true, false] {
            for (key, apply) in sections where changes[key]?.isNull == clearing {
                guard let patch = changes.removeValue(forKey: key) else { continue }
                do {
                    draft = try apply(draft, JSONEncoder().encode(patch))
                } catch let error as DecodingError {
                    throw invalidStudioField(error, prefix: [key])
                }
            }
        }
        // Explicit sections outrank the preset, even if null or disabled.
        // The native patcher above already expanded each partial object.
        if let setting = changes.removeValue(forKey: "dynamicsPreset") {
            guard let id = setting.stringValue, let preset = StudioCharacter.DynamicsPreset(rawValue: id) else {
                throw refused("Use natural-v1 for dynamicsPreset.")
            }
            draft = try draft.applyingDynamicsPreset(preset, excluding: cleared)
        }
        // Optional sections are omitted from an untouched native recipe. Start
        // from Studio's own defaults when editing one of them for the first time.
        var fields = try recipeJSON(draft).objectValue ?? [:]
        if let facePreset {
            // Replace just FaceShape, as the Studio menu does. Keeping draft
            // intact also lets the cut comparison below see a changed collar.
            let face: FaceShape
            if facePreset == "natural" { face = FaceShape() }
            else if let preset = FaceShape.Preset(rawValue: facePreset) { face = preset.face }
            else { throw refused("Choose a supported Studio face preset.") }
            if let style = changes["face"]?["style"], style.stringValue != face.style.rawValue {
                throw refused("The requested face style conflicts with the selected preset.")
            }
            fields["face"] = try studioJSON(face)
        }
        func seed<T: Encodable>(_ key: String, _ value: T) throws {
            guard fields[key] == nil, changes[key]?.objectValue != nil else { return }
            fields[key] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
        }
        try seed("posture", draft.stance)
        // A plain standing pose omits its entire joint articulation. An edit
        // to one ankle or wrist still needs the other native defaults.
        if changes["posture"]?["offsets"]?.objectValue != nil,
           var pose = fields["posture"]?.objectValue, pose["offsets"] == nil {
            pose["offsets"] = try studioJSON(draft.stance.joints)
            fields["posture"] = .object(pose)
        }
        try seed("customization", draft.fittings)
        try seed("adjustments", draft.controls)
        try seed("tiers", draft.skirt)
        try seed("profileSculpt", draft.faceDepth)
        try seed("contours", ["left": draft[contour: true], "right": draft[contour: false]])
        let merged = try patched(.object(fields), with: changes)
        // A zero landmark is the sparse native spelling for "remove this override".
        var normalized = merged
        if var root = merged.objectValue, var face = root["face"]?.objectValue,
           let settings = face["settings"]?.objectValue {
            face["settings"] = .object(settings.filter {
                $0.value.doubleValue != 0 || FaceShape.Setting(rawValue: $0.key) == nil
            })
            root["face"] = .object(face)
            normalized = .object(root)
        }
        let data = try JSONEncoder().encode(normalized)
        guard data.count <= 256 * 1024 else { throw refused("This Studio document exceeds 256 KB.") }
        var value = try JSONDecoder().decode(StudioCharacter.self, from: data)
        guard try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)) ==
                JSONDecoder().decode(JSONValue.self, from: data) else { throw refused("Unknown or lossy Studio setting.") }

        // Match Studio's cut and clip invalidation before validating old
        // offsets against a changed garment, body, or motion.
        if value.fittings.outerwear != draft.fittings.outerwear { value.hemRoomMM = 0 }
        if draft.hasGarmentFit && !value.sameCut(as: draft) {
            var sameBase = draft
            sameBase.hemRoomMM = value.hemRoomMM
            if sameBase.sameCut(as: value) { value.motionFit = nil }
            else { value.clearGarmentFits() }
        } else if draft.motionFit?.clip != nil && !value.sameFitMotion(as: draft) {
            value.motionFit = nil
        }
        return try StudioCharacter.read(value.encoded())
    }

    private func studioDraft(_ tool: String, _ args: [String: JSONValue],
                             maskSamples: JSONValue? = nil) throws -> MCPToolCallResult {
        let draft: StudioCharacter
        switch tool {
        case "character_studio_open":
            let url = try studioLocation("inputPath", args, extension: "mpcharacter")
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard info.isRegularFile == true, let size = info.fileSize, size <= 256 * 1024 else {
                throw Self.refused("Choose a regular .mpcharacter document up to 256 KB.")
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            draft = try Self.checkedRecipe(handle.read(upToCount: 256 * 1024 + 1) ?? Data())
        case "character_studio_save":
            draft = try Self.readRecipe(args["recipe"])
            let url = try studioLocation("outputPath", args, extension: "mpcharacter")
            let data = try draft.encoded()
            try Task.checkCancellation()
            try data.write(to: url, options: .withoutOverwriting)
            return .json(.object(["outputPath": .string(url.path), "bytes": .int(Int64(data.count))]))
        case "character_studio_recipe":
            guard args["preset"] == nil || args["recipe"] == nil else { throw Self.refused("Choose either preset or recipe.") }
            let base: StudioCharacter
            if let recipe = args["recipe"] { base = try Self.readRecipe(recipe) }
            else { base = try StudioCharacter(Self.choice(StudioCharacter.Preset.self, args["preset"], "preset") ?? .mira) }
            if args["changes"] != nil || args["facePreset"] != nil {
                draft = try Self.editing(base, facePreset: args["facePreset"]?.stringValue, changes: args["changes"]?.objectValue ?? [:])
            } else { draft = base }
        default: throw MCPToolGuide.unknownTool(tool)
        }
        // Sparse recipes omit neutral sliders. Report supported controls for
        // this face style without materializing any new fields in the recipe.
        let sliders = Dictionary(uniqueKeysWithValues: draft.face.supportedSettings.map { setting in
            (setting.rawValue, JSONValue.double(draft.face[setting]))
        })
        var fields: [String: JSONValue] = [
            "recipe": try Self.recipeJSON(draft), "faceSettings": .object(sliders),
            "face": try Self.studioJSON(draft.baseFacePose),
            "leftEye": try Self.studioJSON(draft.baseEye(left: true)),
            "rightEye": try Self.studioJSON(draft.baseEye(left: false))
        ]
        if let request = maskSamples {
            guard let samples = request.arrayValue, (1...AnatomyMask.capacity).contains(samples.count) else {
                throw Self.refused("Provide 1 to \(AnatomyMask.capacity) mask sample locations.")
            }
            fields["maskSamples"] = .array(try samples.enumerated().map { index, sample in
                guard var point = sample.objectValue, let side = point["side"]?.stringValue,
                      side == "left" || side == "right", let x = point["x"]?.doubleValue, let y = point["y"]?.doubleValue,
                      point.keys.allSatisfy({ ["region", "side", "x", "y"].contains($0) }) else {
                    throw Self.refused("Give maskSamples[\(index)] side (left or right), x, y and optionally region.")
                }
                let left = side == "left"
                let influence: Double
                switch point["region"] ?? .string("chest") {
                case .string("chest"):
                    guard let chest = draft.breastDynamics else {
                        throw Self.refused("Chest samples require a body dynamics setup. Set changes.breastDynamics to an object first.")
                    }
                    influence = try chest.maskInfluence(left: left, x: x, y: y)
                case .string("glutes"), .string("thighs"):
                    guard let lower = draft.lowerBodyDynamics else {
                        throw Self.refused("Glute or thigh samples require a body dynamics setup. Set changes.lowerBodyDynamics to an object first.")
                    }
                    let profile = point["region"] == .string("glutes") ? lower.glutes : lower.thighs
                    influence = try profile.maskInfluence(left: left, x: x, y: y)
                case .string("abdomen"), .string("waist"), .string("upperArms"):
                    guard let upper = draft.upperBodyDynamics else {
                        throw Self.refused("Upper samples require a body dynamics setup. Set changes.upperBodyDynamics to an object first.")
                    }
                    let profile = switch point["region"] {
                    case .string("abdomen"): upper.abdomen
                    case .string("waist"): upper.waist
                    default: upper.upperArms
                    }
                    influence = try profile.maskInfluence(left: left, x: x, y: y)
                default:
                    throw Self.refused("Choose chest, glutes, thighs, abdomen, waist or upperArms for maskSamples[\(index)].region.")
                }
                point["influence"] = .double(influence)
                return .object(point)
            })
        }
        return .json(.object(fields))
    }

    private func studioLocation(_ key: String, _ args: [String: JSONValue], extension suffix: String) throws -> URL {
        let path = try requireString(key, in: args)
        let url = resolvePathURL(path).standardizedFileURL
        guard !path.utf8.contains(0), url.pathExtension.lowercased() == suffix else {
            throw Self.refused("Give a .\(suffix) location for \(key).")
        }
        return url
    }
}

// MARK: - Preview and verified delivery

extension MCPToolRegistry {
    private static func studioJSON<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    private func studioPreview(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        var draft = try Self.readRecipe(args["recipe"])
        let frame = args["frame"]?.intValue, capture = args["capture"]?.boolValue ?? true
        let view = args["view"]?.stringValue ?? "body"
        let figureEditor = view == "editFigure", faceEditor = view == "editPortrait" || view == "editProfile"
        let locked = figureEditor || faceEditor
        let editorAngle = view == "editProfile" ? -90.0 : 0
        let angle = args["azimuth"]?.doubleValue ?? editorAngle
        let side = args["size"]?.intValue ?? 384, zoom = args["zoom"]?.doubleValue ?? (faceEditor ? 1.45 : 1)
        let hideHair = args["hideHair"]?.boolValue ?? false
        let clay = args["clay"]?.boolValue ?? false
        guard !clay || faceEditor else { throw Self.refused("Clay is available in the face editors.") }
        guard locked || ["body", "portrait", "leftHand", "rightHand"].contains(view),
              (64...1024).contains(side), (0.5...3).contains(zoom), zoom == 1 || !view.hasSuffix("Hand") else {
            throw Self.refused("Check the camera view, size and zoom. Hand views use a fixed crop.")
        }
        guard !hideHair || faceEditor else { throw Self.refused("Hide hair only in editPortrait or editProfile.") }
        if locked {
            guard frame == nil, angle == editorAngle || (view == "editPortrait" && abs(angle) == 35) else {
                throw Self.refused("Editor views use the neutral stance and a locked angle. Omit frame and azimuth.")
            }
            // Match CharacterStudioSession.previewRecipe on a disposable copy.
            draft.posture = nil
        }
        var model = StudioCharacter.Preview()
        if let override = args["portraitMaterials"]?.boolValue { draft.portraitMaterials = override }
        let portraitMaterials = draft.portraitMaterials == true
        let source = try model.prepare(draft, animated: frame != nil)
        let scene = source.scene, sample = frame ?? 0
        guard let body = scene.objects[source.bodyID], let figure = StudioFigure(body, in: scene) else {
            throw Self.refused("This recipe has no measurable Studio body.")
        }
        let measurements = draft.bodyMeasurements(in: scene, bodyID: source.bodyID)
        let dimensions = measurements.metres
        var reply: [String: JSONValue] = [
            "name": .string(draft.name), "measurements": try figure.measurements(in: scene),
            "dimensions": .object(Dictionary(uniqueKeysWithValues: dimensions.map { ($0.key.rawValue, .double($0.value)) })),
            "frame": frame.map { .int(Int64($0)) } ?? .null,
            "view": .string(view), "azimuth": .double(angle), "zoom": .double(zoom)
        ]
        if let frame {
            guard let clip = source.clipID.flatMap({ scene.clips[$0] }), (0...clip.endFrame).contains(frame) else {
                throw Self.refused("Choose a playable frame. Preview frame zero to find lastFrame.")
            }
            let last = clip.endFrame
            reply["motion"] = .string(draft.motion.rawValue)
            reply["lastFrame"] = .int(Int64(last))
            reply["fps"] = .double(clip.preciseFPS)
            reply["face"] = try Self.studioJSON(draft.facePose(frame: frame, last: last))
            reply["leftEye"] = try Self.studioJSON(draft.eyeSample(left: true, frame: frame, last: last))
            reply["rightEye"] = try Self.studioJSON(draft.eyeSample(left: false, frame: frame, last: last))
        } else {
            reply["face"] = try Self.studioJSON(draft.baseFacePose)
            reply["leftEye"] = try Self.studioJSON(draft.baseEye(left: true))
            reply["rightEye"] = try Self.studioJSON(draft.baseEye(left: false))
        }
        if faceEditor { reply["hideHair"] = .bool(hideHair) }
        if portraitMaterials { reply["portraitMaterials"] = .bool(true) }
        guard capture else { return .json(.object(reply)) }
        let image: CGImage
        if view.hasSuffix("Hand") {
            let radians = angle.truncatingRemainder(dividingBy: 360) * .pi / 180
            let hand = try StudioSoftwarePreview.hand(source, frame: sample, left: view == "leftHand", angle: radians, side: side)
            image = hand.image
            reply["fingerPins"] = try Self.studioJSON(hand.pins)
        } else {
            // Use the editor's body crop and follow the posed head for a portrait.
            let h = draft.height, u = draft.head * h
            var middle = SIMD3<Double>(0, h * 0.51, 0), radius = SIMD3(0.36, 0.51, 0.18) * h
            if figureEditor {
                middle.y = h * (draft.legs + 0.42 * (1 - draft.head - 0.022 - draft.legs))
                radius = SIMD3(0.285, 0.285, 0.17) * h
            } else if faceEditor || view == "portrait" {
                middle.y = h - 0.67 * u
                let head = figure.bones.head, rig = figure.bones.skeleton
                let pose = AnimationEvaluator.evaluate(snapshot: scene, clipID: source.clipID, frame: sample)
                if let rest = rig.restWorldMatrices()[head],
                   let moved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, inOwnSpace: true).jointWorldMatrices[head] {
                    middle = (moved * rest.inverse).transformPoint(middle)
                }
                radius = SIMD3(0.68, 0.81, 0.4) * u
            }
            radius /= zoom
            let region = BoundingBox3d(min: middle - radius, max: middle + radius)
            // The editor projects from the same film as the image. The figure
            // and contour helpers render frame zero of a standing source only.
            let yaw = angle.remainder(dividingBy: 360)
            if frame == nil, figureEditor || view == "body", yaw == 0 {
                let front = try StudioSoftwarePreview.figure(source, measurements: measurements, region: region, side: side)
                image = front.image
                var widths = [String: JSONValue]()
                for (part, pair) in front.widths {
                    widths[part.rawValue] = try Self.studioJSON([pair.negative, pair.positive])
                }
                reply["widthPins"] = .object(widths)
            } else if frame == nil, faceEditor || view == "portrait", yaw == 0 || yaw == -90 || faceEditor {
                let candidates = model.contourVertices(profile: yaw == -90)
                let portrait = try StudioSoftwarePreview.portrait(source, candidates: candidates, region: region,
                                                                  side: side, azimuth: angle, hideHair: hideHair, clay: clay)
                image = portrait.image
                var marks = [String: JSONValue]()
                for (pin, mark) in portrait.marks {
                    let key: String
                    switch pin {
                    case .leftCheek: key = "leftCheek"
                    case .leftJaw: key = "leftJaw"
                    case .rightCheek: key = "rightCheek"
                    case .rightJaw: key = "rightJaw"
                    case .nose: key = "nose"
                    case .chin: key = "chin"
                    }
                    marks[key] = .object(["vertexID": .string(String(mark.vertexID)), "point": try Self.studioJSON(mark.point),
                                          "position": try Self.studioJSON(mark.position), "occluded": .bool(mark.occluded)])
                }
                reply["facePins"] = .object(marks)
            } else {
                image = try StudioSoftwarePreview.draw(scene, frame: sample, azimuth: angle, region: region, width: side, height: side)
            }
        }
        try Task.checkCancellation()
        let png = try MCPRenderEngine.encodePNG(cgImage: image)
        reply["size"] = .int(Int64(side))
        return .json(.object(reply), extraContent: [.image(base64Data: png.base64EncodedString(), mimeType: "image/png")])
    }

    private func studioExport(_ args: [String: JSONValue], in scene: DocumentSnapshot) throws -> MCPToolCallResult {
        guard (args["recipe"] != nil) != (args["character"] != nil) else { throw Self.refused("Choose one recipe or one scene character.") }
        guard (args["outputPath"] == nil) == (args["acceptReview"] == nil) else {
            throw Self.refused("Review the export first. Give outputPath and acceptReview together only after approval.")
        }
        let destination = try args["outputPath"].map { _ in try studioLocation("outputPath", args, extension: "glb") }
        let source: DocumentSnapshot, id: ObjectID, identity: Data
        if let recipe = args["recipe"] {
            let draft = try Self.readRecipe(recipe)
            let made = try draft.make()
            source = made.scene
            id = made.bodyID
            identity = try draft.encoded()
        } else {
            source = scene
            id = try studioFigure(requireString("character", in: args), in: scene).body.id
            identity = Data("\(scene.documentID.uuidString)/\(scene.semanticHash())/\(id.uuidString)".utf8)
        }
        let result = try StudioDelivery.export(source, bodyID: id)
        // Bind acceptance to the reviewed input and loss report, independent
        // of the fresh rig IDs allocated each time a draft is generated.
        let review = SHA256.hash(data: identity + Data([0]) + Data(result.report.utf8)).hexText
        var fields: [String: JSONValue] = [
            "report": .string(result.report), "reviewID": .string(review), "written": .bool(false),
            "bytes": .int(Int64(result.data.count))
        ]
        if let destination {
            guard args["acceptReview"]?.stringValue == review else {
                throw Self.refused("The character or delivery report differs from the approved review. Review the export again.")
            }
            try Task.checkCancellation()
            try result.data.write(to: destination, options: .withoutOverwriting)
            fields["outputPath"] = .string(destination.path)
            fields["written"] = .bool(true)
        }
        return .json(.object(fields))
    }
}

// MARK: - Native draft controls

extension MCPToolRegistry {
    private func studioShape(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        typealias Feature = StudioCharacter.BodyFeature
        let base = try Self.readRecipe(args["recipe"])
        var draft = base
        func names(_ key: String) throws -> Set<Feature> {
            let list = args[key]?.arrayValue ?? []
            let values = Set(list.compactMap { $0.stringValue.flatMap(Feature.init(rawValue:)) })
            guard values.count == list.count else { throw Self.refused("Use each valid control once in \(key).") }
            return values
        }
        let locked = try names("locked"), reset = try names("reset")
        for feature in reset.subtracting(locked) { draft[shape: feature] = feature.neutral }
        for (key, item) in args["values"]?.objectValue ?? [:] {
            guard let feature = Feature(rawValue: key), !locked.contains(feature), !reset.contains(feature),
                  let value = item.doubleValue, feature.range.contains(value) else {
                throw Self.refused("Check the name, limits, lock and reset for \(key).")
            }
            draft[shape: feature] = value
        }
        if !draft.sameCut(as: base) { draft.clearGarmentFits() }
        let controls: [String: JSONValue] = Dictionary(uniqueKeysWithValues: Feature.allCases.map { feature in
            let range = feature.range
            return (feature.rawValue, .object([
                "value": .double(draft[shape: feature]), "neutral": .double(feature.neutral),
                "min": .double(range.lowerBound), "max": .double(range.upperBound),
                "locked": .bool(locked.contains(feature))
            ]))
        })
        return .json(.object(["recipe": try Self.recipeJSON(draft), "controls": .object(controls)]))
    }

    private static func cue<T: Codable>(_ sample: T, patch: [String: JSONValue]) throws -> T {
        let fields = try patched(studioJSON(sample), with: patch)
        let data = try JSONEncoder().encode(fields)
        let value = try JSONDecoder().decode(T.self, from: data)
        guard try studioJSON(value) == JSONDecoder().decode(JSONValue.self, from: data) else {
            throw refused("Unknown or unsupported cue setting.")
        }
        return value
    }

    private func studioKeys(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        let base = try Self.readRecipe(args["recipe"])
        var draft = base
        let track = try requireString("track", in: args)
        let action = args["action"]?.stringValue ?? "list", side = args["side"]?.stringValue
        let region = StudioCharacter.PoseRegion(rawValue: track)
        let paired = track == "eye" || track == "hand", left = side == "left"
        let writing = ["add", "replace"].contains(action)
        guard paired || track == "face" || region != nil,
              paired ? left || side == "right" : side == nil,
              ["list", "add", "replace", "delete", "clear"].contains(action),
              args["frame"] != nil || ["list", "clear"].contains(action),
              action != "clear" || args["frame"] == nil,
              action == "replace" || args["fromFrame"] == nil, writing || args["cue"] == nil else {
            throw Self.refused("Check track, side, action, cue and frame settings.")
        }
        var model = StudioCharacter.Preview()
        let source = try model.prepare(draft, animated: true)
        let frame = args["frame"]?.intValue ?? 0, from = args["fromFrame"]?.intValue ?? frame
        guard let last = source.clipID.flatMap({ source.scene.clips[$0]?.endFrame }),
              (0...last).contains(frame), (0...last).contains(from) else {
            throw Self.refused("Choose a playable frame.")
        }
        var patch = args["cue"]?.objectValue ?? [:]
        var reply: [String: JSONValue] = ["lastFrame": .int(Int64(last)), "track": .string(track),
                                          "motion": .string(draft.motion.rawValue), "frame": .int(Int64(frame))]
        if let side { reply["side"] = .string(side) }
        func edit<Cue: Codable & Sendable>(_ original: Cue) throws -> StudioCharacter.MotionEdit<Cue>? {
            switch action {
            case "add": return .add(try Self.cue(original, patch: patch))
            case "replace": return .replace(frame: from, with: try Self.cue(original, patch: patch))
            case "delete": return .delete
            case "clear": return .clear
            default: return nil
            }
        }
        switch track {
        case "face":
            if action == "clear" {
                for key in draft.faceKeys(last: last).reversed() { try draft.editFace(.delete, frame: key.frame, last: last) }
            } else if action == "delete" { try draft.editFace(.delete, frame: frame, last: last) }
            else if writing {
                let value = try Self.cue(draft.facePose(frame: from, last: last), patch: patch)
                if from != frame { try draft.editFace(.delete, frame: from, last: last) }
                try draft.editFace(action == "replace" && from == frame ? .replace(value) : .add(value), frame: frame, last: last)
            }
            reply["keys"] = try Self.studioJSON(draft.faceKeys(last: last))
            reply["sample"] = try Self.studioJSON(draft.facePose(frame: frame, last: last))
            reply["limit"] = .int(Int64(StudioCharacter.maxFaceKeys))
        case "eye":
            if let change = try edit(draft.eyeSample(left: left, frame: from, last: last)) {
                try draft.editEye(change, left: left, frame: frame, last: last)
            }
            reply["keys"] = try Self.studioJSON(draft.eyeKeys(left: left, last: last))
            reply["sample"] = try Self.studioJSON(draft.eyeSample(left: left, frame: frame, last: last))
            reply["limit"] = .int(Int64(StudioCharacter.maxEyeKeys))
        case "hand":
            var hand = draft.handKeys(left: left, last: last).first { $0.frame == from }?.cue ?? .init(nil)
            if let requested = patch.removeValue(forKey: "gesture") {
                // Match chooseKeyGesture, including selecting the same preset
                // again. Apply only the finger overrides supplied on this call.
                let gesture: HandPose.Ready?
                if requested.isNull || requested.stringValue == "source" {
                    gesture = nil
                } else {
                    guard let name = requested.stringValue, let preset = HandPose.Ready(rawValue: name), preset != .hip else {
                        throw Self.refused("Choose source or a supported hand gesture.")
                    }
                    gesture = preset
                }
                hand = .init(gesture, only: hand.only)
            }
            if let change = try edit(hand) {
                try draft.editHand(change, left: left, frame: frame, last: last)
            }
            reply["keys"] = try Self.studioJSON(draft.handKeys(left: left, last: last))
            reply["limit"] = .int(Int64(StudioCharacter.maxHandKeys))
            reply["gestures"] = .array([.string("source")] + HandPose.Ready.allCases.filter { $0 != .hip }.map { .string($0.rawValue) })
            reply["digits"] = .array(HandModel.Finger.allCases.map { digit in
                let axes: [JSONValue] = (0..<4).map { axis in
                    let range = StudioCharacter.Fingers.limits(digit, axis: axis)
                    return .object(["min": .double(range.lowerBound), "max": .double(range.upperBound)])
                }
                return .object(["name": .string(digit.bone), "only": .int(Int64(digit.rawValue)), "degrees": .array(axes)])
            })
        default:
            guard let region else { throw Self.refused("Unknown pose region.") }
            if let change = try edit(draft.poseOffset(region, frame: from, last: last)) {
                try draft.editPose(change, region: region, frame: frame, last: last)
            }
            reply["keys"] = try Self.studioJSON(draft.poseKeys(region, last: last))
            reply["sample"] = try Self.studioJSON(draft.poseOffset(region, frame: frame, last: last))
            reply["limit"] = .int(Int64(StudioCharacter.maxPoseKeys))
            reply["axes"] = .object(Dictionary(uniqueKeysWithValues: region.axes.map { axis in
                let limits = region.limits(axis)
                return (axis.rawValue, .object(["units": .string(axis.isLength ? "centimeters" : "degrees"),
                                                "min": .double(limits.lowerBound), "max": .double(limits.upperBound)]))
            }))
        }
        if base.motionFit?.clip != nil && !draft.sameFitMotion(as: base) { draft.motionFit = nil }
        reply["recipe"] = try Self.recipeJSON(draft)
        return .json(.object(reply))
    }
}

extension MCPToolRegistry {
    private func studioGroom(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        typealias Side = StudioCharacter.Groom.Side
        var draft = try Self.readRecipe(args["recipe"])
        guard draft.strandHair == nil else {
            throw Self.refused("Edit windblown strands with character_studio_recipe or clear strandHair to comb layered hair.")
        }
        guard draft.wearsHair, let cut = draft.layers else {
            throw Self.refused("Choose layered hair before editing its guides.")
        }
        var model = StudioCharacter.Preview()
        let layers = try model.prepare(draft, animated: false).fittedLayers
        var result: [String: JSONValue] = [
            "cut": .string(cut.rawValue), "recipe": try Self.recipeJSON(draft),
            "layers": .array(layers.map { layer in
                .object(["name": .string(layer.name), "kind": .string(layer.kind.rawValue),
                         "mirrored": .bool(layer.isMirrored), "count": .int(Int64(layer.guides.count))])
            })
        ]
        guard let name = args["layer"]?.stringValue else {
            guard args.count == 1 else { throw Self.refused("Name one hair layer to inspect or edit.") }
            return .json(.object(result))
        }
        guard let layer = layers.first(where: { $0.name == name }) else { throw Self.refused("Use a layer from this cut.") }
        let paired = layer.kind == .locks && layer.isMirrored
        let sideName = args["side"]?.stringValue ?? "linked"
        guard let side = Side.allCases.first(where: { $0.rawValue.lowercased() == sideName }),
              side == .linked || paired else { throw Self.refused("Only mirrored locks have separate left and right handles.") }
        let reset = args["reset"]?.boolValue == true
        let mirror = args["mirror"]?.boolValue == true
        let clear = args["clearComb"]?.boolValue == true
        let stroke = args["lengthDelta"] != nil || args["sweep"] != nil
        let handles = args["tip"] != nil || args["bend"] != nil
        let lock = args["locked"]?.boolValue
        if args["locked"] != nil {
            guard lock != nil, Set(args.keys).isSubset(of: ["recipe", "layer", "guides", "locked"]) else {
                throw Self.refused("Lock or unlock guide numbers on both sides in a separate call.")
            }
        }
        let numbers = args["numbers"]?.objectValue ?? [:]
        let list = args["guides"]?.arrayValue ?? []
        let indices = Set(list.compactMap(\.intValue))
        guard indices.count == list.count, indices.allSatisfy(layer.guides.indices.contains),
              (handles || clear || stroke || lock != nil) == !indices.isEmpty,
              args["guides"] == nil || !indices.isEmpty,
              !reset || (!handles && !clear && !stroke && numbers.isEmpty),
              !clear || !stroke, !mirror || (paired && (clear || stroke)),
              !(clear || stroke) || (layer.kind == .locks && (side != .linked) == paired) else {
            throw Self.refused("Check the guide list, side and stroke. Use a separate call to reset a layer.")
        }
        var groom = draft[groom: name]
        if let lock {
            groom.setLocked(lock, guides: indices)
        } else if (reset && groom.lockedGuides != nil) || indices.contains(where: groom.isLocked) {
            throw Self.refused("Unlock the protected guides before editing them or resetting their layer.")
        } else if reset {
            groom = StudioCharacter.Groom()
        }
        for (key, value) in numbers {
            guard let setting = layer.settings.first(where: { $0.key == key }) else {
                throw Self.refused("This layer has no control named \(key).")
            }
            if value.isNull { groom.numbers[key] = nil; continue }
            guard let number = value.doubleValue, setting.range.contains(number),
                  !setting.isWhole || number.rounded() == number else { throw Self.refused("Check the range and type of \(key).") }
            groom.numbers[key] = number
        }
        for index in indices {
            if let tip = args["tip"]?.vec3Value { groom[guide: index, side: side, bend: false] = tip }
            if let bend = args["bend"]?.vec3Value {
                guard layer.guides[index].count > 2 else { throw Self.refused("Guide \(index) has no bend handle.") }
                groom[guide: index, side: side, bend: true] = bend
            }
        }
        if stroke || clear {
            let sweep = args["sweep"]?.vec3Value ?? .zero, delta = args["lengthDelta"]?.doubleValue ?? 0
            guard simd_abs(sweep).max() <= 1, (-1...1).contains(delta) else {
                throw Self.refused("Use a sweep and length change between -1 and 1.")
            }
            groom.comb(indices, side: side, mirror: mirror, sweep: sweep, length: delta, reset: clear)
        }
        draft[groom: name] = groom
        result["recipe"] = try Self.recipeJSON(draft)
        result["layer"] = .string(name)
        result["side"] = .string(sideName)
        result["settings"] = .object(Dictionary(uniqueKeysWithValues: layer.settings.map { setting in
            let base = setting.get(layer)
            return (setting.key, .object([
                "value": .double(groom.numbers[setting.key] ?? base), "default": .double(base),
                "min": .double(setting.range.lowerBound), "max": .double(setting.range.upperBound),
                "whole": .bool(setting.isWhole)
            ]))
        }))
        let lines = groom.lines(in: layer, side: side)
        result["guides"] = .array(lines.indices.map { i in
            .object(["index": .int(Int64(i)), "points": .array(lines[i].map { .from($0) }),
                     "tip": .from(groom[guide: i, side: side, bend: false]),
                     "bend": .from(groom[guide: i, side: side, bend: true]),
                     "locked": .bool(groom.isLocked(i)),
                     "combed": .bool(groom.combed(i, side: side)), "length": .double(groom.lengthScale(i, side: side))])
        })
        return .json(.object(result))
    }
}

// MARK: - Clothing review on disposable drafts

extension MCPToolRegistry {
    private static func distance(_ value: Double) -> JSONValue {
        value.isFinite ? .double(value) : .null
    }

    private static func clothingReport(_ piece: StudioCharacter.PoseClothing.Piece) -> JSONValue {
        func surface(_ sample: StudioCharacter.PoseClothing.Surface) -> JSONValue {
            .object(["crossed": .int(Int64(sample.crossed)), "pairs": .int(Int64(sample.pairs)),
                     "inside": .int(Int64(sample.inside)), "near": .int(Int64(sample.near)),
                     "lengthMM": .double(sample.lengthMM), "minimumMM": distance(sample.minimumMM)])
        }
        var regions = [String: JSONValue]()
        for (region, area) in piece.regions {
            regions[region.rawValue] = .object(["count": .int(Int64(area.count)), "point": .from(area.point)])
        }
        return .object(["name": .string(piece.name), "kind": .string(piece.kind.rawValue),
                        "fabric": surface(piece.fabric), "trim": surface(piece.trim), "regions": .object(regions)])
    }

    private static func clearanceReport(_ value: StudioCharacter.Clearance) -> JSONValue {
        func frame(_ row: StudioCharacter.Clearance.Frame) -> JSONValue {
            .object(["frame": .int(Int64(row.number)), "inside": .int(Int64(row.inside)), "tight": .int(Int64(row.tight)),
                     "trimInside": .int(Int64(row.trimInside)), "minimumMM": distance(row.minimum),
                     "trimMinimumMM": distance(row.trimMinimum), "training": .bool(row.usedForFit)])
        }
        var regions = [String: JSONValue]()
        for region in StudioCharacter.Clearance.Region.allCases {
            func contact(_ trim: Bool) -> JSONValue {
                guard let c = value.lowest(region, trim: trim) else { return .null }
                return .object(["frame": .int(Int64(c.frame)), "point": .from(c.point), "gapMM": distance(c.gap)])
            }
            regions[region.rawValue] = .object(["fabric": contact(false), "trim": contact(true)])
        }
        return .object([
            "ease": .double(value.ease), "frames": .int(Int64(value.frames)), "samples": .int(Int64(value.samples)),
            "inside": .int(Int64(value.inside)), "tight": .int(Int64(value.tight)), "minimumMM": distance(value.minimum),
            "trimSamples": .int(Int64(value.trimSamples)), "trimInside": .int(Int64(value.trimInside)), "trimMinimumMM": distance(value.trimMinimum),
            "betweenFrames": .int(Int64(value.betweenFrames)), "betweenInside": .int(Int64(value.betweenInside)),
            "betweenTrimInside": .int(Int64(value.betweenTrimInside)), "worstFrame": .int(Int64(value.worstFrame)),
            "worstIsPose": .bool(value.worstIsPose), "regions": .object(regions),
            "standing": value.standing.map(frame) ?? .null, "bind": value.bind.map(frame) ?? .null,
            "timeline": .array(value.timeline.map(frame))
        ])
    }

    private static func wearReport(_ row: StudioCharacter.WearReview.Frame) -> JSONValue {
        func sample(_ value: StudioCharacter.WearReview.Sample) -> JSONValue {
            .object(["fabric": .int(Int64(value.fabric)), "trim": .int(Int64(value.trim)),
                     "near": .int(Int64(value.near)), "arm": .int(Int64(value.arm)),
                     "exposed": .int(Int64(value.exposed)), "lengthMM": .double(value.lengthMM),
                     "focus": value.focus.map { .from($0) } ?? .null, "angle": .int(Int64(value.angle))])
        }
        return .object(["frame": .int(Int64(row.number)), "before": sample(row.before),
                        "after": sample(row.after), "worse": .bool(row.worse)])
    }

    private func studioFit(_ args: [String: JSONValue]) throws -> MCPToolCallResult {
        let base = try Self.readRecipe(args["recipe"])
        let action = args["action"]?.stringValue ?? "pose"
        let allowed: [String: Set<String>] = [
            "pose": ["frame", "garment", "region", "budgetMM", "coverage"],
            "measure": ["allFrames"], "ease": [], "motion": ["limitMM"], "refine": [],
            "wear": ["limitMM", "allFrames"], "arm": ["side", "lift", "bend"], "hem": ["frame", "hemRoomMM"],
            "reset": ["garment"], "strength": ["garment", "amount"]
        ]
        guard let fields = allowed[action], Set(args.keys).subtracting(["recipe", "action"]).isSubset(of: fields) else {
            throw Self.refused("Check the fit action and its settings.")
        }
        let kind = try Self.choice(Garment.Kind.self, args["garment"], "garment")
        if let kind {
            let worn: Bool
            switch kind {
            case .shirt: worn = base.fittings.outerwear == .shirt || base.fittings.outerwear == .blouse
            case .jacket: worn = base.fittings.outerwear == .jacket
            case .boots: worn = base.fittings.boots
            case .gloves: worn = base.fittings.gloves
            default: worn = false
            }
            guard worn else { throw Self.refused("Choose a garment worn by this figure.") }
        }
        let frame = args["frame"]?.intValue ?? 0, limit = args["limitMM"]?.doubleValue ?? 14
        let all = args["allFrames"]?.boolValue ?? false
        var candidate = base, model = StudioCharacter.Preview()
        var result: [String: JSONValue] = ["action": .string(action), "proposal": .null]
        switch action {
        case "pose":
            let coverage = args["coverage"]?.stringValue ?? "frame"
            let area = try Self.choice(StudioCharacter.Clearance.Region.self, args["region"], "region")
            guard ["frame", "keys", "sample", "all"].contains(coverage),
                  kind != nil || (area == nil && args["budgetMM"] == nil && coverage == "frame") else {
                throw Self.refused("Choose a garment for a local trial or range comparison.")
            }
            let check = try model.clothing(base, frame: frame, adjusting: kind, region: area,
                                           budgetMM: args["budgetMM"]?.doubleValue ?? 6)
            result["frame"] = .int(Int64(frame))
            result["pieces"] = .array(check.pieces.map(Self.clothingReport))
            result["trial"] = check.trial.map(Self.clothingReport) ?? .null
            result["moved"] = .int(Int64(check.moved))
            result["maximumMM"] = .double(check.maximumMM)
            if let kind {
                guard check.pieces.contains(where: { $0.kind == kind }) else { throw Self.refused("Choose a garment worn by this figure.") }
                if let fit = check.replacement { candidate[fit: kind] = fit }
                if coverage != "frame" {
                    var clean = base
                    clean.clearGarmentFits()
                    let source = try model.prepare(clean, animated: true)
                    guard let last = source.clipID.flatMap({ source.scene.clips[$0]?.endFrame }) else { throw Self.refused("Choose a clip.") }
                    let range = try StudioClothingRange(model: model, recipe: base, kind: kind, trial: check.replacement)
                    let scope: StudioClothingRange.Coverage = coverage == "all" ? .all : coverage == "keys" ? .keys : .sampled
                    let frames = scope.frames(in: base, anchor: frame, last: last)
                    result["lastFrame"] = .int(Int64(last))
                    result["coverage"] = .string(coverage)
                    result["rows"] = .array(try frames.map { index in
                        try Task.checkCancellation()
                        let row = try range.measure(index)
                        return .object(["frame": .int(Int64(index)), "before": Self.clothingReport(row.source),
                                        "after": row.adjusted.map(Self.clothingReport) ?? .null])
                    })
                }
            }
        case "measure":
            result["current"] = Self.clearanceReport(try base.measureFit(allFrames: all))
        case "ease":
            let review = try base.reviewFit()
            result["trials"] = .int(Int64(review.trials))
            result["before"] = Self.clearanceReport(review.current)
            result["after"] = review.proposal.map(Self.clearanceReport) ?? .null
            if let value = review.proposal {
                candidate.fittings.ease = value.ease
                candidate.clearGarmentFits()
            }
        case "motion", "refine":
            guard base.motionFit == nil || args["limitMM"] == nil else { throw Self.refused("Reset the existing fit before changing the limit.") }
            let review = try action == "motion" ? base.reviewMotion(limitMM: limit) : base.refineMotion()
            result["before"] = Self.clearanceReport(review.before)
            result["after"] = Self.clearanceReport(review.after)
            result["moved"] = .int(Int64(review.moved))
            result["largestMM"] = .double(review.largestMM)
            result["averageMM"] = .double(review.averageMM)
            if let fit = review.fit { candidate.motionFit = fit }
        case "wear", "arm":
            let review: StudioCharacter.WearReview
            if action == "wear" {
                review = try base.reviewWear(model: model, limitMM: limit, allFrames: all)
                if let fit = review.fit { candidate.motionFit = fit }
            } else {
                let side = try requireString("side", in: args)
                guard side == "left" || side == "right" else { throw Self.refused("Choose left or right.") }
                var offset = StudioCharacter.ArmAdjustment()
                offset.left = side == "left"
                offset.lift = args["lift"]?.doubleValue ?? 0
                offset.bend = args["bend"]?.doubleValue ?? 0
                let source = try model.prepare(base, animated: true)
                guard let last = source.clipID.flatMap({ source.scene.clips[$0]?.endFrame }) else { throw Self.refused("Choose a clip.") }
                review = try base.reviewArm(model: model, adjustment: offset, last: last)
                candidate = try base.adjustingArm(offset, last: last)
            }
            result["rows"] = .array(review.rows.map(Self.wearReport))
            result["training"] = .array(review.training.map { .int(Int64($0)) })
            result["lastFrame"] = .int(Int64(review.last))
            result["moved"] = .int(Int64(review.moved))
            result["maximumMM"] = .double(review.maximumMM)
            result["trimMM"] = .double(review.trimMM)
            result["warnings"] = .array(review.warnings.map { .int(Int64($0.number)) })
        case "hem":
            guard let amount = args["hemRoomMM"]?.intValue, StudioCharacter.hemRange.contains(amount) else {
                throw Self.refused("Choose a hem opening from 0 to 6 mm.")
            }
            let source = try model.prepare(base, animated: true)
            let pair = try base.compareHem(in: source, model: model, frame: frame, original: base.hemRoomMM, adjusted: amount)
            result["comparison"] = Self.wearReport(pair)
            candidate.hemRoomMM = amount
        case "reset", "strength":
            guard let kind, var fit = base[fit: kind] else { throw Self.refused("Choose a garment with an existing fit.") }
            if action == "reset" { candidate[fit: kind] = nil }
            else {
                guard let amount = args["amount"]?.doubleValue, (0...1).contains(amount) else { throw Self.refused("Use an amount from 0 to 1.") }
                fit.amount = amount
                candidate[fit: kind] = fit
            }
        default: throw Self.refused("Unknown fit action.")
        }
        try Task.checkCancellation()
        if candidate != base {
            result["proposal"] = try Self.recipeJSON(StudioCharacter.read(candidate.encoded()))
            result["next"] = .string("Compare the draft and proposal with character_studio_preview. Keep the proposed recipe only after review.")
        }
        return .json(.object(result))
    }
}
