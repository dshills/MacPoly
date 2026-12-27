import Foundation
import PolyCore
import simd

/// One change to the layers of drawn hair, as scripts and agents send it. What is left out stays as it is.
public struct HairLayerEdit: Decodable, Sendable {
    /// The layer to change. A name that no layer has makes a new one.
    public var name: String
    public var rename: String?
    /// The layer that a new one starts as.
    public var like: String?
    public var remove = false
    public var kind: HairLayer.Kind?
    public var guides: [[SIMD3<Double>]]?
    /// Guides as lines over a picture, in pixels. `HairTrace` lays them on the head.
    public var traced: [[[Double]]]?
    public var isMirrored: Bool?, hasRibbon: Bool?
    public var seed: Int?
    /// Values of `HairLayerSetting` by key.
    public var numbers: [String: Double] = [:]

    public init(_ name: String) { self.name = name }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(_ name: String) { stringValue = name }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    static let keys = ["name", "rename", "like", "remove", "kind", "guides", "traced", "mirrored", "ribbon", "seed"] + HairLayerSetting.all.map(\.key)

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        if let extra = c.allKeys.map(\.stringValue).filter({ !Self.keys.contains($0) }).min() {
            throw AutomationError("A layer of hair has no setting '\(extra.prefix(64))'. It has \(Self.keys.joined(separator: ", ")).")
        }
        func value<T: Decodable>(_ type: T.Type, _ key: String) throws -> T? { try c.decodeIfPresent(type, forKey: Key(key)) }
        name = try c.decode(String.self, forKey: Key("name"))
        (rename, like, remove) = (try value(String.self, "rename"), try value(String.self, "like"), try value(Bool.self, "remove") ?? false)
        (isMirrored, hasRibbon) = (try value(Bool.self, "mirrored"), try value(Bool.self, "ribbon"))
        seed = try value(Int.self, "seed")
        if let text = try value(String.self, "kind") {
            guard let found = HairLayer.Kind(rawValue: text.lowercased()) else {
                throw AutomationError("The kind of a layer is \(HairLayer.Kind.allCases.map(\.rawValue).joined(separator: " or ")).")
            }
            kind = found
        }
        if let lines = try value([[[Double]]].self, "guides") {
            guides = try lines.map { try $0.map { point in
                guard point.count == 3 else { throw AutomationError("Each point of a guide has three numbers.") }
                return SIMD3(point[0], point[1], point[2])
            } }
        }
        traced = try value([[[Double]]].self, "traced")
        for setting in HairLayerSetting.all { if let number = try value(Double.self, setting.key) { numbers[setting.key] = number } }
    }
}

public extension HairLayer {
    /// The layer as scripts and agents read it, with the names that an edit takes.
    var report: [String: Any] {
        var all: [String: Any] = ["name": name, "kind": kind.rawValue, "mirrored": isMirrored, "ribbon": hasRibbon, "seed": Int(clamping: seed),
                                  "guides": guides.map { $0.map { [$0.x, $0.y, $0.z].map { ($0 * 1000).rounded() / 1000 } } }]
        for setting in settings { all[setting.key] = setting.isWhole ? Int(setting.get(self)) : setting.get(self) }
        return all
    }
}

public extension HairStyle {
    /// The same hair with changed, new or removed layers. Nothing is guessed: what does not fit is said in words.
    func applying(_ edits: [HairLayerEdit]) throws -> HairStyle {
        guard !edits.isEmpty else { return self }
        func refuse(_ words: String) -> PolyCoreError { .invalidOperation(words) }
        guard var layers else {
            throw refuse("Only drawn hair has layers. Choose \(LayeredCut.allCases.map(\.toolName).joined(separator: ", ")) as the style first.")
        }
        for edit in edits {
            func place(_ name: String) -> Int? { layers.firstIndex { $0.name.lowercased() == name.lowercased() } }
            let known = layers.map(\.name).joined(separator: ", ")
            if edit.remove {
                guard let at = place(edit.name) else { throw refuse("No layer is called \(edit.name). There are \(known).") }
                layers.remove(at: at)
                continue
            }
            var layer: HairLayer
            let at = place(edit.name)
            if let at {
                guard edit.like == nil else { throw refuse("There is already a layer called \(edit.name). Leave out like to change it.") }
                layer = layers[at]
            } else if let like = edit.like {
                guard let from = place(like) else { throw refuse("No layer is called \(like). There are \(known).") }
                layer = layers[from]
                (layer.id, layer.name) = (UUID(), edit.name)
            } else {
                guard let guides = edit.guides else { throw refuse("No layer is called \(edit.name). There are \(known). To make a new one, give it guides, or say with like which layer it starts as.") }
                layer = HairLayer(edit.name, kind: edit.kind ?? .locks, guides: guides)
            }
            if let kind = edit.kind { layer.kind = kind }
            for (key, number) in edit.numbers.sorted(by: { $0.key < $1.key }) {
                guard let setting = HairLayerSetting.all.first(where: { $0.key == key }) else { continue }
                guard setting.kinds.contains(layer.kind) else { throw refuse("\(layer.name): \(key) belongs to \(setting.kinds.map { $0.rawValue }.joined(separator: " or ")) and changes nothing here.") }
                try setting.set(number, on: &layer)
            }
            if let guides = edit.guides { layer.guides = guides }
            if let isMirrored = edit.isMirrored { layer.isMirrored = isMirrored }
            if let hasRibbon = edit.hasRibbon { layer.hasRibbon = hasRibbon }
            if let seed = edit.seed {
                guard seed >= 0 else { throw refuse("\(layer.name): seed must be 0 or more.") }
                layer.seed = UInt64(seed)
            }
            if let rename = edit.rename { layer.name = rename }
            if let at { layers[at] = layer } else { layers.append(layer) }
        }
        var next = self
        next.layers = layers
        if let problem = next.problem { throw refuse(problem) }
        return next
    }
}

public extension DocumentSnapshot {
    /// Drawn hair to start from, with guides laid around this figure's head. Color and seed of the hair it had stay.
    func drawnStyle(_ cut: LayeredCut, on wearer: ObjectID, from old: HairStyle? = nil) throws -> HairStyle {
        var style = HairStyle(.long, color: old?.color ?? hairColor(of: wearer) ?? HairStyle().color, seed: old?.seed ?? 1)
        (style.swing, style.ribbonColor) = (old?.swing ?? HairSwing(), old?.ribbonColor)
        style.overEyes = old?.layers == nil ? HairStyle.usualOverEyes : old?.overEyes ?? HairStyle.usualOverEyes
        style.tones = old?.layers == nil ? HairStyle.usualTones : old?.tones ?? HairStyle.usualTones
        (style.drawn, style.layers) = (cut, cut.layers(on: try hairHead(of: wearer)))
        return style
    }

    /// Gives a figure drawn hair, or exchanges the hair it has, in one undo step.
    func drawnHairCommand(_ cut: LayeredCut, on wearer: ObjectID, replacing old: ObjectID? = nil, objectID: ObjectID = ObjectID()) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int, newBones: NewHairBones) {
        try hairCommand(drawnStyle(cut, on: wearer, from: old.flatMap { objects[$0]?.hair }), on: wearer, replacing: old, objectID: objectID)
    }

    /// Changes, adds or removes layers of drawn hair, in one undo step.
    func hairLayerCommand(_ hair: ObjectID, _ edits: [HairLayerEdit]) throws -> (command: DocumentCommand, objectID: ObjectID, triangles: Int, newBones: NewHairBones) {
        guard let style = objects[hair]?.hair, let wearer = wearer(ofHair: hair) else { throw PolyCoreError.invalidOperation("Choose hair that a character wears.") }
        return try hairCommand(style.applying(edits), on: wearer, replacing: hair)
    }
}
