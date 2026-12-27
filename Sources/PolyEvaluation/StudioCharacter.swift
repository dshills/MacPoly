import Foundation
import PolyCore
import simd

/// Authoring settings, independent of generated resource IDs and the host scene.
/// Lengths are meters, colors are linear RGB, and left/right are the wearer's.
public struct StudioCharacter: Codable, Equatable, Sendable {
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case mira = "Mira", theo = "Theo", aya = "Aya", kai = "Kai"
        public var id: String { rawValue }
    }

    public enum Outfit: String, Codable, CaseIterable, Sendable {
        case fitted, shorts, layered, pleated
    }

    public static let motions: [HumanMove] = [.idle, .wave, .walk, .nod, .cheer, .dance, .point, .shakeHead, .run, .jump]
    public static let heights = 1.3...2.25, widths = 0.62...1.5
    public var headRange: ClosedRange<Double> { 0.10...max(0.10, min(0.25, 0.78 - legs)) }
    public var legRange: ClosedRange<Double> { 0.36...max(0.36, min(0.59, 0.78 - head)) }
    public private(set) var version = 1
    public var name = "Mira"
    public var height = 1.72, head = 0.148, legs = 0.523, width = 0.82
    public var tone = 0.0
    public var detail = CharacterBody.Detail.medium
    public var hand = HandModel.Look.ordinary
    public var face = FaceShape.Preset.atelier.face
    public var skin = SIMD3(0.74, 0.38, 0.23), eyes = SIMD3(0.034, 0.24, 0.22)
    public var hair = SIMD3(0.165, 0.045, 0.022), top = SIMD3(0.024, 0.275, 0.265)
    public var bottom = SIMD3(0.046, 0.062, 0.104), shoes = SIMD3(0.105, 0.058, 0.042)
    public var roughness = 0.52, scatter = 0.09
    public var wearsHair = true
    public var layers: LayeredCut? = .layered
    public var cut = HairStyle.Cut.swept
    public var length = 1.0, volume = 1.0, curl = 0.18, part = 0.0
    public var fringe = 0.18, swing = 0.0, stiffness = 0.35
    public var smile = 0.18, brows = 0.0, blink = 0.0, jaw = 0.0, gaze = 0.0
    public var teeth = false
    public var outfit = Outfit.fitted
    public var hem = 0.52, flare = 0.48, drape = 0.64
    public var motion = HumanMove.idle
    public var speed = 1.0
    public var autoBlink = true
    public var posture: Posture?
    public var motionFit: MotionFit?
    public var stance: Posture {
        get { posture ?? Posture() }
        set { posture = newValue }
    }
    private var adjustments: Adjustments?
    public var controls: Adjustments {
        get { adjustments ?? Adjustments() }
        set { adjustments = newValue == Adjustments() ? nil : newValue }
    }

    /// Face pads add a common amount and a signed one-sided contribution.
    /// UI values always refer to the wearer's left and right.
    public enum Pair: Sendable, Hashable { case smile, eyelid, squint }
    public subscript(_ pair: Pair, left left: Bool) -> Double {
        get {
            let common: Double, side: Double
            switch pair {
            case .smile: (common, side) = (smile, fittings.asymmetricSmile)
            case .eyelid: (common, side) = (blink, fittings.wink)
            case .squint: (common, side) = (fittings.squint, controls.squintSide)
            }
            return min(1, common + max(0, left ? side : -side))
        }
        set {
            let a = left ? newValue : self[pair, left: true]
            let b = left ? self[pair, left: false] : newValue
            switch pair {
            case .smile: smile = min(a, b); fittings.asymmetricSmile = a - b
            case .eyelid: blink = min(a, b); fittings.wink = a - b
            case .squint: fittings.squint = min(a, b); controls.squintSide = a - b
            }
        }
    }
    private var grooming: [String: [String: Groom]]?
    private var tiers: Skirt?
    public var skirt: Skirt {
        get { tiers ?? Skirt() }
        set { tiers = newValue == Skirt() ? nil : newValue }
    }

    /// Each cut keeps its own named edits. The identifiers of individual
    /// generated meshes, layers and bones are never part of the recipe.
    public subscript(groom name: String) -> Groom {
        get { layers.flatMap { grooming?[$0.rawValue]?[name] } ?? Groom() }
        set {
            guard let key = layers?.rawValue else { return }
            var saved = grooming ?? [:], edits = saved[key] ?? [:]
            edits[name] = newValue == Groom() ? nil : newValue
            saved[key] = edits.isEmpty ? nil : edits
            grooming = saved.isEmpty ? nil : saved
        }
    }

    private var customization: Fittings?
    public var fittings: Fittings {
        get { customization ?? Fittings() }
        set { customization = newValue == Fittings() ? nil : newValue }
    }

    public init(_ preset: Preset = .mira) {
        name = preset.rawValue
        switch preset {
        case .mira:
            face[.eyeWidth] = -0.30
            face[.eyeHeight] = -0.04
            face[.iris] = 0.06
        case .theo:
            face = FaceShape(.natural, [.jaw: 0.35, .cheeks: -0.18, .noseSize: 0.22])
            height = 1.84; head = 0.135; legs = 0.50; width = 1.04
            layers = nil; cut = .short
            skin = [0.42, 0.19, 0.108]; hair = [0.036, 0.017, 0.012]; eyes = [0.24, 0.118, 0.028]
            top = [0.18, 0.25, 0.40]; bottom = [0.065, 0.056, 0.045]
        case .aya:
            face = FaceShape.Preset.gentle.face
            height = 1.62; width = 0.77; head = 0.177
            layers = .highPonytail; outfit = .layered
            hair = [0.032, 0.024, 0.056]; skin = [0.88, 0.55, 0.40]
            eyes = [0.18, 0.34, 0.55]; top = [0.55, 0.12, 0.086]; bottom = [0.16, 0.05, 0.08]
        case .kai:
            face = FaceShape(.natural, [.jaw: -0.21, .faceWidth: -0.15, .eyeTilt: 0.28])
            height = 1.69; head = 0.14; legs = 0.495; width = 0.94
            layers = nil; cut = .curly; curl = 0.74; outfit = .shorts
            skin = [0.29, 0.109, 0.065]; hair = [0.027, 0.014, 0.009]
            eyes = [0.18, 0.076, 0.034]; top = [0.76, 0.32, 0.052]
        }
    }

    public var body: CharacterBody {
        var body = CharacterBody(.realistic, height: height, head: head, legs: legs, width: width,
                                 detail: detail, face: face, hand: hand,
                                 colors: [.skin: skin, .eyes: eyes, .hair: hair, .top: top, .bottom: bottom, .shoes: shoes])
        body.bareLegs = outfit != .fitted
        body.muscleTone = tone
        return body
    }

    public func validate() throws {
        guard version == 1 else { throw PolyCoreError.invalidOperation("Unsupported Studio document version \(version).") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 80,
              name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw PolyCoreError.invalidOperation("Give the character a name of 1 to 80 characters.")
        }
        if let problem = body.problem { throw PolyCoreError.invalidOperation(problem) }
        _ = try posture?.pose()
        if let problem = skirt.fitted(to: body).problem { throw PolyCoreError.invalidOperation(problem) }
        for (cut, edits) in grooming ?? [:] {
            guard let style = LayeredCut(rawValue: cut), edits.count <= HairStyle.mostLayers,
                  edits.allSatisfy({ !$0.key.isEmpty && $0.key.count <= HairLayer.longestName && $0.value.valid }) else {
                throw PolyCoreError.invalidOperation("Check the hair layers and their guide settings.")
            }
            var template = HairStyle(.long)
            template.drawn = style
            template.layers = style.validationLayers
            _ = try grooming(template, edits: edits)
        }
        let unit = [roughness, scatter, curl, fringe, swing, stiffness, smile, blink, jaw, hem, flare, drape]
        guard motionFit?.valid != false, motionFit == nil || fittings.outerwear != .none,
              controls.valid, fittings.valid, Self.heights.contains(height), Self.widths.contains(width), headRange.contains(head), legRange.contains(legs),
              FaceShape.Setting.allCases.allSatisfy({ face[$0] == 0 || face.supportedSettings.contains($0) }),
              unit.allSatisfy({ (0...1).contains($0) }), [part, brows, gaze].allSatisfy({ (-1...1).contains($0) }),
              (0.3...3).contains(length), (0.3...2.5).contains(volume), (0.5...1.5).contains(speed),
              [.medium, .high].contains(detail), Self.motions.contains(motion) else {
            throw PolyCoreError.invalidOperation("The Studio document has unsupported settings.")
        }
    }

    public func encoded() throws -> Data {
        try validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("This Studio document exceeds 256 KB.") }
        return data
    }

    public static func read(_ data: Data) throws -> Self {
        guard data.count <= 256 * 1024 else { throw PolyCoreError.invalidOperation("This Studio document exceeds 256 KB.") }
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate()
        // Check the actual generated cut before an open replaces the
        // current draft and its undo history. make() validates the offsets.
        if value.motionFit != nil { _ = try value.make(animated: false) }
        return value
    }

    public struct Result: Sendable {
        public let scene: DocumentSnapshot
        public let bodyID: ObjectID
        public let skeletonID: SkeletonID
        public let clipID: ClipID?
        public let command: DocumentCommand
    }

    public func sceneName(in scene: DocumentSnapshot) -> String {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let taken = Set(scene.objects.values.map(\.name))
        let counted = NumberedName.counted(label, among: taken)
        guard counted.count > 80, label.count <= 80 else { return counted }
        let names = Set(taken.map { $0.lowercased() })
        var number = 2
        while true {
            let suffix = " \(number)"
            let candidate = String(label.prefix(80 - suffix.count)) + suffix
            if !names.contains(candidate.lowercased()) { return candidate }
            number += 1
        }
    }

    /// The same graph powers the draft, the one-step insertion and delivery. A static
    /// preview omits clip solving. Delivery includes idle plus the selected performance.
    public func make(in base: DocumentSnapshot = .makeEmpty(), at place: SIMD3<Double> = .zero,
                     animated: Bool = true) throws -> Result {
        try validate()
        try Task.checkCancellation()
        let id = ObjectID(), label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = try NewFigure.add(body, name: label, objectID: id, at: place, blinks: autoBlink,
                                     moves: .init(moves: []), hair: nil, to: base)
        var scene = base
        func apply(_ command: @autoclosure () throws -> DocumentCommand) throws {
            try Task.checkCancellation()
            scene = try DocumentReducer.apply(command: command(), to: scene, selection: .init(),
                                               nextRevision: base.revision).get().snapshot
        }
        try apply(made.command)
        if scene.objects[id]?.figure == nil { try apply(.setFigure(objectID: id, FigureShape(body))) }
        if let meshID = scene.objects[id]?.kind.meshData?.meshID, let original = scene.meshes[meshID] {
            var shaped = try torso(original)
            if controls.resizesLimbs {
                guard var rig = scene.skeletons[made.skeletonID], let skin = scene.objects[id]?.kind.meshData?.skinBinding else {
                    throw PolyCoreError.invalidOperation("The Studio figure is missing its skin or skeleton.")
                }
                var keys = scene.objects[id]?.kind.meshData?.shapeKeys ?? []
                shaped = try resizeLimbs(shaped, skin: skin, keys: &keys, rig: &rig, at: place)
                scene.skeletons[rig.id] = rig
                if tone > 0 { try apply(.setShapeKeys(objectID: id, keys: keys, label: "Fit bend corrections")) }
            }
            if shaped !== original {
                try apply(.replaceMesh(meshID: meshID, newMesh: shaped, label: "Shape body"))
            }
        }
        let layersToFit = garments
        if !layersToFit.isEmpty { try apply(scene.dressCommand(layersToFit, on: id).command) }
        if let motionFit { try apply(fitAdjustment(motionFit, scene: scene, body: id)) }
        if outfit == .layered {
            try apply(scene.ruffleCommand(skirt.fitted(to: body), on: id).command)
        }
        if outfit == .pleated {
            try apply(scene.studioGarmentCommand(for: id, length: hem, flare: flare, drape: drape, color: bottom))
        }
        if teeth { try apply(scene.studioDentitionCommand(for: id)) }
        if wearsHair {
            try Task.checkCancellation()
            var style: HairStyle
            if let layers {
                style = try scene.drawnStyle(layers, on: id)
                if let edits = grooming?[layers.rawValue] {
                    style = try grooming(style, edits: edits)
                }
                style.overEyes = fringe
                style.tones = fittings.tones
                style.swing = HairSwing(swing: swing, stiffness: stiffness)
            } else {
                style = HairStyle(cut, length: length, volume: volume, part: part, curl: curl, color: hair)
            }
            try apply(scene.hairCommand(style, on: id).command)
        }
        guard let data = scene.objects[id]?.kind.meshData, let rig = scene.skeletons[made.skeletonID] else {
            throw PolyCoreError.invalidOperation("The Studio figure is missing its skin or skeleton.")
        }
        // Sparse actions inherit any unkeyed joint from the standing rig.
        // Use the same neutral base as Preview and key custom joints only in Picture Pose.
        scene.skeletons[rig.id] = try posedRig(rig, in: scene, usePosture: !animated)
        try apply(expression(on: id, data: data))
        for case let slot? in data.materialSlots {
            guard var material = scene.materials[slot], material.name == "\(label) \(CharacterBody.Part.skin.title)" else { continue }
            material.roughnessFactor = roughness
            material.subsurfaceFactor = scatter
            material.subsurfaceColor = skin
            try apply(.updateMaterial(material: material))
        }
        var clipID: ClipID?
        if animated {
            let moves = motion == .idle ? [motion] : [motion, .idle]
            let clips = try scene.humanMovesCommand(.init(moves: moves, style: controls.style, speed: speed), skeletonID: rig.id, name: label)
            try apply(clips.command)
            clipID = clips.moves.first?.clipID
            if let posture {
                let pose = try scene.picturePoseCommand(posture.pose(), skeletonID: rig.id, height: height, name: label)
                try apply(pose.command)
            }
            scene = try HairMotion.onNewFigure(rig.id, in: scene)
        }
        scene = try posingHands(scene, rig: rig.id)
        scene.renderSettings.activeClipID = base.clips.isEmpty ? clipID : base.renderSettings.activeClipID
        let command = DocumentCommand.batch(commands: [
            .requireRevision(documentID: base.documentID, revision: base.revision),
            base.change(to: scene, label: "Add \(label)"), .selectObjects(ids: [id])
        ], label: "Add \(label)")
        return Result(scene: scene, bodyID: id, skeletonID: rig.id, clipID: clipID, command: command)
    }

    private func expression(on id: ObjectID, data: MeshObjectData) -> DocumentCommand {
        var controls = data.faceControls
        let values = ["Smile": SIMD2(fittings.asymmetricSmile, smile), "Open Mouth": [0, -jaw], "Blink": [fittings.wink, blink],
                      "Brows": [0, brows], "Look": [gaze, fittings.lookUp], "Squint": [self.controls.squintSide, fittings.squint]]
        for i in controls.indices {
            if let value = values[controls[i].name] { controls[i].value = value }
        }
        return .setFaceControls(objectID: id, controls: controls, label: "Expression")
    }

    /// A preview owns at most one standing character and one performance. Both
    /// are immutable bases, so changing a slider cannot accumulate deformation.
    public struct Preview: Sendable {
        public struct FrameSource: Sendable {
            public let scene: DocumentSnapshot
            public let bodyID: ObjectID
            public let skeletonID: SkeletonID
            public var clipID: ClipID? { scene.renderSettings.activeClipID }
        }
        private var geometry: StudioCharacter?
        private var standing: FrameSource?
        private var performance: (HumanMove, HumanMove.Style, Double, DocumentSnapshot)?
        public init() {}

        public mutating func prepare(_ recipe: StudioCharacter, animated: Bool) throws -> FrameSource {
            try recipe.validate()
            try Task.checkCancellation()
            var key = recipe
            key.name = "Studio"
            key.motion = .idle; key.speed = 1
            key.posture = nil
            key.smile = 0; key.brows = 0; key.blink = 0; key.jaw = 0; key.gaze = 0
            key.fittings.asymmetricSmile = 0; key.fittings.wink = 0; key.fittings.lookUp = 0
            key.fittings.squint = 0
            key.fittings.leftHand = nil; key.fittings.rightHand = nil
            key.controls.left = .init(); key.controls.right = .init()
            key.controls.squintSide = 0; key.controls.style = .natural
            key.skin = .zero; key.eyes = .zero; key.roughness = 0; key.scatter = 0
            if recipe.fittings.outerwear == .none { key.top = .zero }
            if !recipe.fittings.gloves && !recipe.fittings.boots { key.shoes = .zero }
            if recipe.outfit == .fitted || recipe.outfit == .shorts { key.bottom = .zero }
            if geometry != key || standing == nil {
                var original = recipe
                original.name = key.name
                original.posture = nil
                original.fittings.leftHand = nil
                original.fittings.rightHand = nil
                let made = try original.make(animated: false)
                try Task.checkCancellation()
                standing = FrameSource(scene: made.scene, bodyID: made.bodyID, skeletonID: made.skeletonID)
                performance = nil
                geometry = key
            }
            guard let standing, let object = standing.scene.objects[standing.bodyID], let data = object.kind.meshData else {
                throw PolyCoreError.invalidOperation("Missing preview body.")
            }
            var scene = standing.scene
            if animated {
                if let (move, style, speed, cached) = performance,
                   move == recipe.motion, style == recipe.controls.style, speed == recipe.speed {
                    scene = cached
                } else {
                    let clips = try scene.humanMovesCommand(.init(moves: [recipe.motion], style: recipe.controls.style, speed: recipe.speed),
                                                            skeletonID: standing.skeletonID, name: object.name)
                    scene = try DocumentReducer.apply(command: clips.command, to: scene, selection: .init()).get().snapshot
                    scene = try HairMotion.onNewFigure(standing.skeletonID, in: scene)
                    scene.renderSettings.activeClipID = clips.moves.first?.clipID
                    performance = (recipe.motion, recipe.controls.style, recipe.speed, scene)
                }
            }
            if !animated, recipe.posture != nil, let rig = scene.skeletons[standing.skeletonID] {
                scene.skeletons[rig.id] = try recipe.posedRig(rig, in: scene)
            }
            let colors = recipe.body.colors
            var commands = [recipe.expression(on: standing.bodyID, data: data)]
            for case let id? in data.materialSlots {
                guard var material = scene.materials[id], material.colorLink == nil,
                      let part = CharacterBody.Part.allCases.first(where: { material.name == "\(object.name) \($0.title)" }),
                      let tint = colors[part] else { continue }
                material.baseColorFactor = SIMD4(tint, 1)
                if part == .skin {
                    material.roughnessFactor = recipe.roughness
                    material.subsurfaceFactor = recipe.scatter
                    material.subsurfaceColor = recipe.skin
                }
                if material != scene.materials[id] { commands.append(.updateMaterial(material: material)) }
            }
            try Task.checkCancellation()
            let change = DocumentCommand.batch(commands: commands, label: "Preview Studio appearance")
            scene = try DocumentReducer.apply(command: change, to: scene, selection: .init()).get().snapshot
            scene = try recipe.posingHands(scene, rig: standing.skeletonID)
            return FrameSource(scene: scene, bodyID: standing.bodyID, skeletonID: standing.skeletonID)
        }
    }
}
