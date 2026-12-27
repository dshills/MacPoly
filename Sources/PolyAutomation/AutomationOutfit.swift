import Foundation
import PolyCore
import simd

/// Changes to what a character wears, as a tool or a script asks for them.
public struct OutfitRequest: Sendable {
    public var outfit: Outfit?
    public var pieces = [Garment.Kind](), takeOff = [Garment.Kind]()
    public var looseness: Double?, length: Double?, sleeves: Double?
    public var color: SIMD3<Double>?, trim: SIMD3<Double>?
    public var bootShape: Garment.BootShape?
    public var shirtShape: Garment.ShirtShape?
    /// Everything that is worn and not named comes off.
    public var replaces = false

    public init() {}

    fileprivate var hasSettings: Bool {
        looseness != nil || length != nil || sleeves != nil || color != nil || trim != nil || bootShape != nil || shirtShape != nil
    }

    /// What the character wears afterward.
    public func wardrobe(from worn: [Garment]) throws -> [Garment] {
        if let both = pieces.first(where: takeOff.contains) { throw PolyCoreError.invalidOperation("“\(both.rawValue)” is to be put on and taken off. Name it once.") }
        guard outfit != nil || !pieces.isEmpty || !takeOff.isEmpty || !worn.isEmpty else {
            throw PolyCoreError.invalidOperation("Name an outfit (\(Outfit.allCases.map(\.rawValue).joined(separator: ", "))) or pieces (\(Garment.Kind.allCases.map(\.rawValue).joined(separator: ", "))).")
        }
        if replaces, outfit == nil, pieces.isEmpty { throw PolyCoreError.invalidOperation("Name the pieces that replace the old ones, or use takeOff.") }
        var all = Dictionary(worn.map { ($0.kind, $0) }) { a, _ in a }
        let old = all
        if replaces { all = [:] }
        for piece in outfit?.pieces ?? [] { all[piece.kind] = piece }
        for kind in pieces where all[kind] == nil { all[kind] = old[kind] ?? Garment(kind) }
        for kind in takeOff { all[kind] = nil }
        guard hasSettings else { return Garment.Kind.allCases.compactMap { all[$0] } }
        let changed = pieces.isEmpty ? Set(all.keys) : Set(pieces)
        if shirtShape != nil, !changed.contains(.shirt) { throw PolyCoreError.invalidOperation("shirtShape changes shirts. Add shirt to pieces.") }
        if bootShape != nil, !changed.contains(.boots) { throw PolyCoreError.invalidOperation("bootShape changes boots. Add boots to pieces.") }
        return Garment.Kind.allCases.compactMap { kind in
            guard var piece = all[kind] else { return nil }
            guard changed.contains(kind) else { return piece }
            piece.looseness = looseness ?? piece.looseness
            piece.length = length ?? piece.length
            if kind == .shirt || kind == .jacket || kind == .gloves { piece.sleeves = sleeves ?? piece.sleeves }
            if kind == .shirt, let shirtShape { piece.shirtShape = shirtShape }
            if kind == .boots, let bootShape { piece.bootShape = bootShape }
            piece.color = color ?? piece.color
            piece.trim = trim ?? piece.trim
            return piece
        }
    }

    public static func kinds(_ names: [String]?) throws -> [Garment.Kind] {
        try (names ?? []).map { name in
            guard let kind = Garment.Kind(rawValue: name.lowercased()) else { throw PolyCoreError.invalidOperation("“\(name)” is not a piece of clothing here. Use \(Garment.Kind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            return kind
        }
    }
}

/// The script command for clothes.
enum AutomationOutfit {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices = .init()) throws -> AutomationAuthoring.Outcome {
        guard let rig = a.skeletonID, scene.skeletons[rig] != nil else { throw AutomationError("\(a.op): 'skeletonID' must name an existing armature.") }
        guard let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): no mesh follows this armature, so there is nobody to dress.") }
        func color(_ values: [Double]?, _ field: String) throws -> SIMD3<Double>? {
            guard let values else { return nil }
            guard values.count == 4 else { throw AutomationError("\(a.op): '\(field)' needs four numbers from 0 to 1.") }
            return [values[0], values[1], values[2]]
        }
        do {
            var request = OutfitRequest()
            if let name = a.outfit {
                guard let outfit = Outfit(rawValue: name) else { throw AutomationError("\(a.op): 'outfit' must be one of \(Outfit.allCases.map(\.rawValue).joined(separator: ", ")).") }
                request.outfit = outfit
            }
            request.pieces = try OutfitRequest.kinds(a.pieces)
            request.takeOff = try OutfitRequest.kinds(a.takeOff)
            (request.looseness, request.length, request.sleeves, request.replaces) = (a.looseness, a.length, a.sleeves, a.replace ?? false)
            if let name = a.shirtShape {
                guard let shape = Garment.ShirtShape(rawValue: name) else { throw AutomationError("\(a.op): use plain or blouse for 'shirtShape'.") }
                request.shirtShape = shape
            }
            if let name = a.bootShape {
                guard let shape = Garment.BootShape(rawValue: name) else { throw AutomationError("\(a.op): 'bootShape' must be one of \(Garment.BootShape.allCases.map(\.rawValue).joined(separator: ", ")).") }
                request.bootShape = shape
            }
            request.color = try color(a.color, "color")
            request.trim = try color(a.trim, "trim")
            // Only the rig by itself means Fit Again. An explicit empty list or
            // replace: false is still a wardrobe update, not a request to recut.
            let refit = a.outfit == nil && a.pieces == nil && a.takeOff == nil && a.replace == nil && a.triangles == nil && !request.hasSettings
            let made = try scene.dressCommand(request.wardrobe(from: scene.wardrobe(on: wearer)), on: wearer, triangles: a.triangles, refit: refit)
            let pieces: [[String: Any]] = made.pieces.map { ["piece": $0.kind.rawValue, "id": $0.id.uuidString, "triangles": $0.triangles] }
            // Braids that lie on other clothes swing in another way.
            let command = try scene.objects[wearer]?.kind.meshData?.skinBinding.flatMap { try services.swingHair?(made.command, $0.skeletonID, scene) } ?? made.command
            return .init(output: ["pieces": pieces, "triangles": made.pieces.reduce(0) { $0 + $1.triangles }], command: command)
        } catch let error as AutomationError { throw error } catch { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
