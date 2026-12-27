import Foundation
@_spi(Automation) import PolyCore
import simd

/// The script command for hairstyles.
enum AutomationHair {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices = .init()) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id else { throw AutomationError("\(a.op): 'id' is missing.") }
        guard let rig = a.skeletonID, scene.skeletons[rig] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): no mesh follows this armature, so there is no head to put hair on.") }
        let old = scene.objects[id]
        if let old, old.hair == nil || old.kind.meshData?.skinBinding?.skeletonID != rig { throw AutomationError("\(a.op): 'id' must be new, or name hair of this armature that has settings.") }
        func choice<T: RawRepresentable & CaseIterable>(_ type: T.Type, _ text: String?, _ field: String) throws -> T? where T.RawValue == String {
            guard let text else { return nil }
            guard let found = T(rawValue: text) else { throw AutomationError("\(a.op): '\(field)' must be one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return found
        }
        func reply(_ style: HairStyle, _ triangles: Int) -> [String: Any] {
            var all: [String: Any] = ["id": id.uuidString, "triangles": triangles]
            if let layers = style.layers {
                let swing = style.swing ?? HairSwing()
                (all["layers"], all["swing"], all["stiffness"], all["overEyes"]) = (layers.map(\.report), swing.swing, swing.stiffness, style.overEyes)
                (all["shineHeight"], all["shineStrength"], all["darkness"]) = (style.tones.shineHeight, style.tones.shineStrength, style.tones.darkness)
            }
            return all
        }
        let plain: [Double?] = [a.length, a.volume, a.parting, a.curl, a.mess, a.density], drawn = a.style.flatMap(LayeredCut.init(toolName:))
        // Without anything to change, drawn hair is only listed.
        if let style = old?.hair, style.layers != nil, a.style == nil, a.finish == nil, a.seed == nil, a.color == nil, a.layers == nil, a.picture == nil, a.swing == nil, a.stiffness == nil, a.overEyes == nil, a.shineHeight == nil, a.shineStrength == nil, a.darkness == nil, a.ribbonColor == nil, plain.allSatisfy({ $0 == nil }),
           let mesh = old?.kind.meshData.flatMap({ scene.meshes[$0.meshID] }) { return .init(output: reply(style, mesh.cornerCount - 2 * mesh.faceCount)) }
        if let text = a.style, drawn == nil, HairStyle.Cut(rawValue: text) == nil { throw AutomationError("\(a.op): 'style' must be one of \(HairStyle.styleNames.joined(separator: ", ")).") }
        var style = HairStyle.changing(old?.hair, to: drawn == nil ? try choice(HairStyle.Cut.self, a.style, "style") : nil)
        if let finish = try choice(HairStyle.Finish.self, a.finish, "finish") { style.finish = finish }
        for (field, value) in [(\HairStyle.length, a.length), (\.volume, a.volume), (\.part, a.parting), (\.curl, a.curl), (\.mess, a.mess), (\.density, a.density)] { if let value { style[keyPath: field] = value } }
        if let seed = a.seed {
            guard seed >= 0 else { throw AutomationError("\(a.op): 'seed' must be 0 or more.") }
            style.seed = UInt64(seed)
        }
        if let color = a.color {
            guard color.count == 4 else { throw AutomationError("\(a.op): 'color' needs four numbers from 0 to 1.") }
            style.color = [color[0], color[1], color[2]]
        } else if old == nil, let own = scene.hairColor(of: wearer) { style.color = own }
        do {
            if let drawn { style = try scene.drawnStyle(drawn, on: wearer, from: style) }
            if style.layers != nil, plain.contains(where: { $0 != nil }) || drawn != nil && a.finish.map({ $0 != "locks" }) == true { throw PolyCoreError.invalidOperation(HairStyle.layersDecide) }
            style = try style.applying(HairLayerEdit.laid(a.layers ?? [], from: a.picture, on: { try scene.hairHead(of: wearer) })).swinging(a.swing, a.stiffness).covering(a.overEyes).toned(shineHeight: a.shineHeight, shineStrength: a.shineStrength, darkness: a.darkness)
            if let color = a.ribbonColor {
                guard color.count == 4 else { throw AutomationError("\(a.op): 'ribbonColor' needs four numbers from 0 to 1.") }
                style = try style.tied(with: [color[0], color[1], color[2]])
            }
            let made = try scene.hairCommand(style, on: wearer, replacing: old == nil ? nil : id, objectID: id)
            var output = reply(style, made.triangles)
            output["newBones"] = made.newBones.count
            return .init(output: output, command: try services.swingHair?(made.command, rig, scene) ?? made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}

public extension HairStyle {
    /// Every style that scripts and agents can name.
    static var styleNames: [String] { Cut.allCases.map(\.rawValue) + LayeredCut.allCases.map(\.toolName) }
    static let layersDecide = "Drawn hair is made of locks and has no length, volume, part, curl, mess or density of its own. Change its layers instead."

    /// The same drawn hair with another swing.
    func swinging(_ swing: Double?, _ stiffness: Double?) throws -> HairStyle {
        guard swing != nil || stiffness != nil else { return self }
        guard layers != nil else { throw PolyCoreError.invalidOperation("Only drawn hair swings. Choose \(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) as the style.") }
        var next = self, now = self.swing ?? HairSwing()
        (now.swing, now.stiffness) = (swing ?? now.swing, stiffness ?? now.stiffness)
        next.swing = now
        if let problem = next.problem { throw PolyCoreError.invalidOperation(problem) }
        return next
    }

    /// The same drawn hair with ribbons of another color.
    func tied(with color: SIMD3<Double>) throws -> HairStyle {
        guard layers != nil else { throw PolyCoreError.invalidOperation("Only drawn hair has ribbons with a color. Choose \(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) as the style.") }
        var next = self
        next.ribbonColor = color
        if let problem = next.problem { throw PolyCoreError.invalidOperation(problem) }
        return next
    }

    /// Another cut brings its own curl, mess and part. Length, volume, color and finish stay.
    static func changing(_ old: HairStyle?, to cut: Cut?) -> HairStyle {
        guard let old else { return HairStyle(cut ?? .short) }
        if let cut, old.layers != nil { return HairStyle(cut, color: old.color, seed: old.seed) }
        guard let cut, cut != old.cut else { return old }
        return HairStyle(cut, finish: old.finish, length: old.length, volume: old.volume, color: old.color, density: old.density, seed: old.seed)
    }
}

public extension DocumentSnapshot {
    /// The color of the painted scalp of a ready character, or else the one that the palette names Hair.
    func hairColor(of wearer: ObjectID) -> SIMD3<Double>? {
        paintedHair(of: wearer).map { [$0.baseColorFactor.x, $0.baseColorFactor.y, $0.baseColorFactor.z] } ?? paletteColor(named: "Hair")
    }
}
