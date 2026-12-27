import Foundation

/// A stored value as a tree, so that two values of one type can be compared field by field.
indirect enum ValueTree: Codable, Hashable, Sendable {
    case null, flag(Bool), whole(Int64), large(UInt64), number(Double), text(String), list([ValueTree]), fields([String: ValueTree])

    init<T: Encodable>(_ value: T) throws {
        self = try JSONDecoder().decode(ValueTree.self, from: JSONEncoder().encode(value))
        // Standard settings of a light are not stored. Spelled out, two lights can be compared setting by setting.
        if value is LightData, case .fields(var all) = self, all["shaping"] == nil {
            all["shaping"] = try ValueTree(LightShaping.standard)
            self = .fields(all)
        }
    }

    func value<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: JSONEncoder().encode(self)) }

    init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let item = try? value.decode(Bool.self) { self = .flag(item) }
        else if let item = try? value.decode(Int64.self) { self = .whole(item) }
        else if let item = try? value.decode(UInt64.self) { self = .large(item) }
        else if let item = try? value.decode(Double.self) { self = .number(item) }
        else if let item = try? value.decode(String.self) { self = .text(item) }
        else if let item = try? value.decode([ValueTree].self) { self = .list(item) }
        else { self = .fields(try value.decode([String: ValueTree].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .null: try value.encodeNil()
        case .flag(let item): try value.encode(item)
        case .whole(let item): try value.encode(item)
        case .large(let item): try value.encode(item)
        case .number(let item): try value.encode(item)
        case .text(let item): try value.encode(item)
        case .list(let item): try value.encode(item)
        case .fields(let item): try value.encode(item)
        }
    }

    private var isNumber: Bool {
        switch self {
        case .whole, .large, .number: true
        default: false
        }
    }

    /// The name of the case, when this is a coded enum such as `{"spot": {…}}`.
    private var onlyKey: String? {
        guard case .fields(let all) = self, all.count == 1 else { return nil }
        return all.keys.first
    }

    /// Lists such as an offset change number by number. A color changes as a whole.
    private static func byNumber(_ name: String, _ lists: [[ValueTree]]) -> Bool {
        guard !name.lowercased().contains("color"), !name.hasSuffix("Factor"), let count = lists.first?.count else { return false }
        return lists.allSatisfy { $0.count == count && $0.allSatisfy(\.isNumber) }
    }

    /// What changed from `old` to `new`, made to this value as well. Nil when there is no such field here, such as the cone of a lamp without one.
    func taking(from old: ValueTree, to new: ValueTree, name: String = "") -> ValueTree? {
        if old == new { return self }
        switch (old, new, self) {
        case (.fields(let a), .fields(let b), .fields(var mine)):
            if let was = old.onlyKey, let now = new.onlyKey {
                if was != now { return new }
                // The same enum with another case has no such field.
                if let here = onlyKey, here != was { return nil }
            }
            for key in Set(a.keys).union(b.keys) where a[key] != b[key] {
                guard let next = b[key] else { mine[key] = nil; continue }
                if let before = a[key], let here = mine[key] {
                    guard let changed = here.taking(from: before, to: next, name: key) else { return nil }
                    mine[key] = changed
                } else { mine[key] = next }
            }
            return .fields(mine)
        case (.list(let a), .list(let b), .list(let mine)) where Self.byNumber(name, [a, b, mine]):
            return .list(mine.indices.map { a[$0] == b[$0] ? mine[$0] : b[$0] })
        default: return new
        }
    }

    /// The paths of all fields that differ, such as `kind.spot.outerConeDegrees`.
    func differences(from other: ValueTree, path: String = "", name: String = "", into found: inout Set<String>, cases: inout Set<String>) {
        if self == other { return }
        func inside(_ key: String) -> String { path.isEmpty ? key : path + "." + key }
        switch (self, other) {
        case (.fields(let a), .fields(let b)):
            if let mine = onlyKey, let theirs = other.onlyKey, mine != theirs { cases.insert(path); return }
            for key in Set(a.keys).union(b.keys) {
                if let mine = a[key], let theirs = b[key] { mine.differences(from: theirs, path: inside(key), name: key, into: &found, cases: &cases) }
                else { found.insert(inside(key)) }
            }
        case (.list(let a), .list(let b)) where Self.byNumber(name, [a, b]):
            for index in a.indices where a[index] != b[index] { found.insert(inside("\(index)")) }
        default: found.insert(path)
        }
    }

    /// This value with one field from another. Nil when there is no such field here.
    func copying(_ path: ArraySlice<String>, from source: ValueTree) -> ValueTree? {
        guard let key = path.first else { return source }
        switch (self, source) {
        case (.fields(var mine), .fields(let theirs)):
            if let a = onlyKey, let b = source.onlyKey, a != b { return nil }
            if let here = mine[key], let there = theirs[key] {
                guard let next = here.copying(path.dropFirst(), from: there) else { return nil }
                mine[key] = next
            } else { mine[key] = theirs[key] }
            return .fields(mine)
        case (.list(var mine), .list(let theirs)):
            guard let index = Int(key), mine.indices.contains(index), theirs.indices.contains(index),
                  let next = mine[index].copying(path.dropFirst(), from: theirs[index]) else { return nil }
            mine[index] = next
            return .list(mine)
        default: return source
        }
    }

    func mentions(_ id: UUID) -> Bool {
        switch self {
        case .text(let text): text.count == 36 && UUID(uuidString: text) == id
        case .list(let all): all.contains { $0.mentions(id) }
        case .fields(let all): all.values.contains { $0.mentions(id) }
        default: false
        }
    }
}

/// Fields that are not the same on everything that is selected.
public struct MixedFields: Equatable, Sendable {
    private var paths: Set<String> = []
    /// Values of another type, such as a spot light beside a sun. What only one type has is not mixed with the other.
    private var cases: Set<String> = []
    public init() {}

    /// Whether the field, a part of it, or something it belongs to differs.
    public func contains(_ path: String) -> Bool {
        paths.contains { $0 == path || $0.hasPrefix(path + ".") || path.hasPrefix($0 + ".") } || cases.contains { $0 == path || $0.hasPrefix(path + ".") }
    }

    /// Whether the values are of different types, such as a spot light beside a sun.
    public func differsInType(_ path: String) -> Bool { cases.contains(path) }

    mutating func insert(_ path: String) { paths.insert(path) }

    mutating func compare<T: Encodable & Equatable>(_ one: T, _ other: T) {
        if one == other { return }
        guard let a = try? ValueTree(one), let b = try? ValueTree(other) else { return }
        a.differences(from: b, into: &paths, cases: &cases)
    }
}

/// A group of settings of the active object that others have too.
public enum SharedPart: Hashable, Sendable {
    /// Of a light or a camera.
    case settings
    /// Fields of its kind, and `enabled`.
    case modifier(ModifierID)
    /// Fields of the material in a slot, and `slot` for the material itself.
    case material(slot: Int)
}

/// One edit on the active object, made to everything that is selected.
public struct SharedEdit: Sendable {
    public let command: DocumentCommand
    /// The objects that change, the active one first.
    public let objects: [ObjectID]
    /// Selected objects that stay as they are: locked, of another kind, or without this field.
    public let skipped: [ObjectID]
}

extension ModifierSpec {
    /// Modifiers of one type have the same settings.
    var type: String {
        // These share one case of the enum, and each is a type of its own.
        if case .surface(let operation) = kind { return "surface \(operation.name)" }
        return (try? ValueTree(kind)).flatMap { if case .fields(let all) = $0 { all.keys.first } else { nil } } ?? kind.defaultName
    }
}

private extension ModifierKind {
    var followed: FollowSettings? {
        if case .follow(let settings)? = shaping { return settings }
        return nil
    }

    /// Where Follow took hold belongs to each object, so it is no difference between two of them.
    var withoutFit: ModifierKind {
        guard var settings = followed else { return self }
        settings.fit = []
        return .shape(.follow(settings))
    }

    /// Keeps the fit that an object had, or takes a new one there when it follows something else now.
    func fitted(for host: ObjectID, had old: ModifierKind, again: Bool = false, in scene: DocumentSnapshot) -> ModifierKind {
        guard var settings = followed else { return self }
        let before = old.followed
        if !again, let before, before.target == settings.target { settings.fit = before.fit } else {
            settings.fit = settings.target.map { FollowSettings.fitted(to: $0, host: host, in: scene).fit } ?? []
        }
        return .shape(.follow(settings))
    }
}

public extension MeshObjectData {
    /// Which one it is among those of its type: the second bevel of one object belongs to the second bevel of another.
    func counterpart(of modifier: ModifierSpec, in source: MeshObjectData) -> ModifierSpec? {
        let type = modifier.type
        guard let place = source.modifiers.filter({ $0.type == type }).firstIndex(where: { $0.id == modifier.id }) else { return nil }
        let mine = modifiers.filter { $0.type == type }
        return mine.indices.contains(place) ? mine[place] : nil
    }
}

public extension DocumentSnapshot {
    /// Carries what an edit of one object changes over to the others. Fields that the edit leaves alone keep their own value on each.
    /// Edits that make no sense on several objects are returned as they are. `selected` starts with the active object.
    func sharing(_ command: DocumentCommand, with selected: [ObjectID]) throws -> SharedEdit {
        var more: [DocumentCommand] = [], changed: [ObjectID] = [], skipped: [ObjectID] = []
        func others(than active: ObjectID) -> [ObjectID] {
            var seen: Set = [active]
            return selected.filter { seen.insert($0).inserted && objects[$0] != nil }
        }
        func each(_ active: ObjectID, _ edit: (ObjectID, SceneObject) throws -> DocumentCommand?) rethrows {
            changed = [active]
            // Someone may change another object than the ones selected.
            guard selected.contains(active) else { return }
            for id in others(than: active) {
                guard let object = objects[id], !effectiveLocked(objectID: id), let command = try edit(id, object) else { skipped.append(id); continue }
                more.append(command)
                changed.append(id)
            }
        }
        /// The same change on another value of the type.
        func carry<T: Codable>(_ old: ValueTree, _ new: ValueTree, _ mine: T, owner: ObjectID) throws -> T? {
            guard let tree = try ValueTree(mine).taking(from: old, to: new), !tree.mentions(owner.rawValue) else { return nil }
            return try tree.value(T.self)
        }

        switch command {
        case .updateLight(let id, let light):
            guard case .light(let before)? = objects[id]?.kind else { break }
            // What a light falls on and its pattern go over whole. Half of one lamp file and half of another is no lamp.
            let reach = light.shaping.reach == before.shaping.reach ? nil : light.shaping.reach
            let newPattern = light.shaping.pattern != before.shaping.pattern
            var rest = light
            rest.shaping.reach = before.shaping.reach
            rest.shaping.pattern = before.shaping.pattern
            let old = try ValueTree(before), new = try ValueTree(rest)
            try each(id) { other, object in
                guard case .light(let mine) = object.kind, var next = try carry(old, new, mine, owner: other) else { return nil }
                if let reach { next.shaping.reach = reach }
                if newPattern { next.shaping.pattern = light.shaping.pattern }
                return .updateLight(objectID: other, light: next)
            }
        case .updateCamera(let id, let camera):
            guard let before = objects[id]?.kind.cameraData else { break }
            let old = try ValueTree(before), new = try ValueTree(camera)
            try each(id) { other, object in
                guard let mine = object.kind.cameraData, let next = try carry(old, new, mine, owner: other) else { return nil }
                return .updateCamera(objectID: other, camera: next)
            }
        case .updateModifier(let id, let modifier):
            guard let source = objects[id]?.kind.meshData, let before = source.modifiers.first(where: { $0.id == modifier.id }) else { break }
            // An area is a group, a bone or a place of one object.
            var change = modifier
            change.reach = before.reach
            guard change != before else { changed = [id]; break }
            let old = try ValueTree(before), new = try ValueTree(change), again = before.kind.followed?.fit != change.kind.followed?.fit
            try each(id) { other, object in
                guard let mine = object.kind.meshData?.counterpart(of: before, in: source),
                      var next = try carry(old, new, mine, owner: other) else { return nil }
                next.kind = next.kind.fitted(for: other, had: mine.kind, again: again, in: self)
                return .updateModifier(objectID: other, modifier: next)
            }
        case .addModifier(let id, let modifier, _):
            let new = try ValueTree(modifier)
            each(id) { other, object in
                guard object.kind.meshData != nil, !new.mentions(other.rawValue) else { return nil }
                // Visibility travels with the modifier. Its reach belongs to the source object.
                let kind = modifier.kind.fitted(for: other, had: modifier.kind, again: true, in: self)
                let copy = ModifierSpec(name: modifier.name, enabled: modifier.enabled, kind: kind, hiddenIn: modifier.hiddenIn)
                return .addModifier(objectID: other, modifier: copy)
            }
        case .removeModifier(let id, let modifierID):
            guard let source = objects[id]?.kind.meshData, let before = source.modifiers.first(where: { $0.id == modifierID }) else { break }
            each(id) { other, object in
                object.kind.meshData?.counterpart(of: before, in: source).map { .removeModifier(objectID: other, modifierID: $0.id) }
            }
        case .assignMaterial(let id, let slot, let material):
            each(id) { other, object in
                // A slot that the shape does not use would change nothing.
                guard let mine = object.kind.meshData, slot < max(1, mine.materialSlots.count) else { return nil }
                return .assignMaterial(objectID: other, slotIndex: slot, materialID: material)
            }
        case .updateMaterial(let material):
            guard let before = materials[material.id], let active = selected.first(where: { objects[$0]?.kind.meshData?.materialSlots.contains(material.id) == true }),
                  let slot = objects[active]?.kind.meshData?.materialSlots.firstIndex(of: material.id) else { break }
            let old = try ValueTree(before), new = try ValueTree(material)
            var done: Set = [material.id]
            changed = [active]
            for id in others(than: active) {
                guard let slots = objects[id]?.kind.meshData?.materialSlots, slots.indices.contains(slot), let own = slots[slot],
                      let mine = materials[own], !effectiveLocked(objectID: id) else { skipped.append(id); continue }
                if done.insert(own).inserted {
                    guard let next = try carry(old, new, mine, owner: id) else { skipped.append(id); continue }
                    more.append(.updateMaterial(material: next))
                }
                changed.append(id)
            }
        default: break
        }
        guard !more.isEmpty else { return SharedEdit(command: command, objects: changed, skipped: skipped) }
        return SharedEdit(command: .batch(commands: [command] + more, label: "\(command.undoLabel) (\(changed.count) Objects)"), objects: changed, skipped: skipped)
    }

    /// Which fields differ. `ids` starts with the active object.
    func mixed(_ part: SharedPart, in ids: [ObjectID]) -> MixedFields {
        guard let active = ids.first else { return MixedFields() }
        switch part {
        case .settings: return mixedSettings(of: active, in: ids)
        case .modifier(let id):
            guard let own = objects[active]?.kind.meshData?.modifiers.first(where: { $0.id == id }) else { return MixedFields() }
            return mixedModifier(own, of: active, in: ids).mixed
        case .material(let slot):
            var (differs, mixed) = mixedMaterial(slot: slot, of: active, in: ids)
            if differs { mixed.insert("slot") }
            return mixed
        }
    }

    /// Gives the others the value that the active object has in one field. `ids` starts with the active object. Nil when nobody changes.
    func matching(_ path: String, of part: SharedPart, with ids: [ObjectID]) throws -> SharedEdit? {
        guard let active = ids.first, let source = objects[active] else { return nil }
        let steps = path.split(separator: ".").map(String.init)[...]
        var edits: [DocumentCommand] = [], changed: [ObjectID] = [], skipped: [ObjectID] = [], done = Set<MaterialID>()
        /// The value with the field, or nil when it has no such field or would point at its own object.
        func filled<T: Codable & Equatable>(_ mine: T, from theirs: T, owner: ObjectID) throws -> T? {
            guard let tree = try ValueTree(mine).copying(steps, from: ValueTree(theirs)), !tree.mentions(owner.rawValue) else { return nil }
            return try tree.value(T.self)
        }
        for id in ids.dropFirst() {
            guard let object = objects[id], !effectiveLocked(objectID: id) else { skipped.append(id); continue }
            var edit: DocumentCommand?
            switch (part, source.kind, object.kind) {
            case (.settings, .light(let theirs), .light(let mine)):
                edit = try filled(mine, from: theirs, owner: id).flatMap { $0 == mine ? nil : .updateLight(objectID: id, light: $0) }
            case (.settings, .camera(let theirs), .camera(let mine)):
                edit = try filled(mine, from: theirs, owner: id).flatMap { $0 == mine ? nil : .updateCamera(objectID: id, camera: $0) }
            case (.modifier(let modifier), .mesh(let theirs), .mesh(let mine)):
                guard let own = theirs.modifiers.first(where: { $0.id == modifier }), let other = mine.counterpart(of: own, in: theirs) else { break }
                var next = other
                if path == "enabled" { next.enabled = own.enabled } else if path == "hiddenIn" { next.hiddenIn = own.hiddenIn }
                else if let kind = try filled(other.kind, from: own.kind, owner: id) { next.kind = kind.fitted(for: id, had: other.kind, in: self) }
                edit = next == other ? nil : .updateModifier(objectID: id, modifier: next)
            case (.material(let slot), .mesh(let theirs), .mesh(let mine)):
                let own = theirs.materialSlots.indices.contains(slot) ? theirs.materialSlots[slot] : nil
                let other = mine.materialSlots.indices.contains(slot) ? mine.materialSlots[slot] : nil
                if path == "slot" {
                    if own != other, slot < max(1, mine.materialSlots.count) { edit = .assignMaterial(objectID: id, slotIndex: slot, materialID: own) }
                } else if let own, let other, own != other, let a = materials[own], let b = materials[other], done.insert(other).inserted {
                    edit = try filled(b, from: a, owner: id).flatMap { $0 == b ? nil : .updateMaterial(material: $0) }
                }
            default: break
            }
            if let edit { edits.append(edit); changed.append(id) } else { skipped.append(id) }
        }
        guard !edits.isEmpty else { return nil }
        return SharedEdit(command: .batch(commands: edits, label: "Match \(source.name)"), objects: changed, skipped: skipped)
    }

    /// Selected objects that share the kind of settings the active one has: lights with a light, meshes with a mesh.
    func alike(_ active: ObjectID, in selected: [ObjectID]) -> [ObjectID] {
        func kind(_ id: ObjectID) -> Int? {
            switch objects[id]?.kind {
            case .mesh: 0
            case .light: 1
            case .camera: 2
            case .empty: 3
            case nil: nil
            }
        }
        guard let own = kind(active) else { return [] }
        return [active] + selected.filter { $0 != active && kind($0) == own && !effectiveLocked(objectID: $0) }
    }

    /// Which light or camera settings differ between the active object and the others.
    func mixedSettings(of active: ObjectID, in selected: [ObjectID]) -> MixedFields {
        var mixed = MixedFields()
        for id in alike(active, in: selected).dropFirst() {
            switch (objects[active]?.kind, objects[id]?.kind) {
            case (.light(let a), .light(let b)): mixed.compare(a, b)
            case (.camera(let a), .camera(let b)): mixed.compare(a, b)
            default: break
            }
        }
        return mixed
    }

    /// Which settings of a modifier differ on the objects that also have it, and how many of them have it.
    func mixedModifier(_ modifier: ModifierSpec, of active: ObjectID, in selected: [ObjectID]) -> (mixed: MixedFields, count: Int) {
        var mixed = MixedFields(), count = 1
        guard let source = objects[active]?.kind.meshData else { return (mixed, count) }
        for id in alike(active, in: selected).dropFirst() {
            guard let mine = objects[id]?.kind.meshData?.counterpart(of: modifier, in: source) else { continue }
            count += 1
            mixed.compare(modifier.kind.withoutFit, mine.kind.withoutFit)
            if modifier.hiddenIn != mine.hiddenIn { mixed.insert("hiddenIn") }
            if modifier.enabled != mine.enabled { mixed.compare(["enabled": modifier.enabled], ["enabled": mine.enabled]) }
        }
        return (mixed, count)
    }

    /// Which settings of the material in a slot differ from the materials that the other objects have there.
    func mixedMaterial(slot: Int, of active: ObjectID, in selected: [ObjectID]) -> (assignment: Bool, settings: MixedFields) {
        var mixed = MixedFields(), differs = false
        func material(_ id: ObjectID) -> MaterialID? {
            guard let slots = objects[id]?.kind.meshData?.materialSlots, slots.indices.contains(slot) else { return nil }
            return slots[slot]
        }
        let own = material(active)
        var seen = Set([own])
        for id in alike(active, in: selected).dropFirst() {
            let other = material(id)
            if other != own { differs = true }
            guard seen.insert(other).inserted, let a = own.flatMap({ materials[$0] }), let b = other.flatMap({ materials[$0] }) else { continue }
            mixed.compare(a, b)
        }
        return (differs, mixed)
    }
}
