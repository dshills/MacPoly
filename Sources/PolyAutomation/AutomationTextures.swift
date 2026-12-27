import Foundation
import PolyCore

/// Commands that give several objects one material with shared images. The drawing itself belongs to a service of the client.
enum AutomationTextures {
    static let fields: [String: Set<String>] = [
        "textures.combine": ["ids", "name", "settings"],
        "textures.bake": ["pairs", "maps", "name", "settings"],
        "textures.bakeLight": ["ids", "name", "settings"],
        "textures.bakePointLight": ["ids", "settings"],
        "textures.removeLight": ["ids"]
    ]

    struct Pair: Decodable {
        let low: ObjectID
        let high: [ObjectID]
    }

    private static func light(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome? {
        guard a.op == "textures.bakeLight" || a.op == "textures.bakePointLight" || a.op == "textures.removeLight" else { return nil }
        guard let ids = a.ids, !ids.isEmpty, Set(ids).count == ids.count else { throw AutomationError("\(a.op): 'ids' must list mesh objects once each.") }
        var outcome = AutomationAuthoring.Outcome()
        if a.op == "textures.removeLight" {
            guard let remove = services.removeLight else { throw AutomationError("textures.removeLight: this client cannot do that.") }
            outcome.command = try remove(ids, scene)
            return outcome
        }
        if a.op == "textures.bakePointLight" {
            guard let bake = services.bakePointLight else { throw AutomationError("textures.bakePointLight: this client cannot trace light.") }
            var settings = AutomationSettings(a.settings, context: a.op), light = LightBakeSettings()
            light.samples = try settings.integer("samples", light.samples, in: LightBakeSettings.sampleCounts)
            light.bounces = try settings.integer("bounces", light.bounces, in: LightBakeSettings.bounceCounts)
            try settings.finish()
            let result = try bake(ids, light, scene)
            outcome.command = result.command
            outcome.output = ["ids": result.objectIDs.map(\.uuidString), "points": result.points, "notes": result.notes]
            return outcome
        }
        guard let bake = services.bakeLight else { throw AutomationError("textures.bakeLight: this client cannot trace light.") }
        var settings = AutomationSettings(a.settings, context: a.op), light = LightBakeSettings()
        if a.name != nil { light.name = try AutomationRegistry.name(a.name) }
        light.size = try settings.integer("size", light.size, in: LightBakeSettings.sizes)
        light.samples = try settings.integer("samples", light.samples, in: LightBakeSettings.sampleCounts)
        light.bounces = try settings.integer("bounces", light.bounces, in: LightBakeSettings.bounceCounts)
        light.padding = try settings.integer("padding", light.padding, in: TextureSetSettings.paddings)
        light.smooths = try settings.flag("smooth", light.smooths)
        try settings.finish()
        let result = try bake(ids, light, scene)
        outcome.command = result.command
        outcome.output = ["imageID": result.imageID.uuidString, "materialIDs": result.materialIDs.map(\.uuidString), "width": result.width, "height": result.height, "notes": result.notes]
        return outcome
    }

    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome? {
        if let outcome = try light(a, scene: scene, services: services) { return outcome }
        var settings = AutomationSettings(a.settings, context: a.op)
        let result: TextureSetResult
        switch a.op {
        case "textures.combine":
            guard let ids = a.ids, !ids.isEmpty, Set(ids).count == ids.count else { throw AutomationError("textures.combine: 'ids' must list mesh objects once each.") }
            guard let combine = services.combineTextures else { throw AutomationError("textures.combine: this client cannot draw textures.") }
            var set = TextureSetSettings()
            if a.name != nil { set.name = try AutomationRegistry.name(a.name) }
            set.size = try settings.integer("size", set.size, in: TextureSetSettings.sizes)
            set.padding = try settings.integer("padding", set.padding, in: TextureSetSettings.paddings)
            set.detail = try settings.choice("detail", set.detail)
            set.rotation = try settings.choice("rotation", set.rotation)
            set.sharesPlaces = try settings.flag("sharePlaces", set.sharesPlaces)
            set.keepsMaps = try settings.flag("keepMaps", set.keepsMaps)
            set.trims = try settings.flag("trim", set.trims)
            set.splits = try settings.flag("cut", set.splits)
            try settings.finish()
            result = try combine(ids, set, scene)
        case "textures.bake":
            guard let pairs = a.pairs, !pairs.isEmpty else { throw AutomationError("textures.bake: 'pairs' must list {low, high} with object IDs.") }
            guard let bake = services.bakeTextures else { throw AutomationError("textures.bake: this client cannot draw textures.") }
            var detail = DetailBakeSettings()
            if a.name != nil { detail.name = try AutomationRegistry.name(a.name) }
            if let names = a.maps {
                let maps = names.compactMap(DetailMap.init)
                guard !maps.isEmpty, maps.count == names.count else {
                    throw AutomationError("textures.bake: 'maps' accepts \(DetailMap.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                detail.maps = Set(maps)
            }
            detail.size = try settings.integer("size", detail.size, in: TextureSetSettings.sizes)
            detail.padding = try settings.integer("padding", detail.padding, in: TextureSetSettings.paddings)
            detail.distance = try settings.optionalNumber("distance", in: 1e-5...1e4)
            detail.occlusionSamples = try settings.integer("occlusionSamples", detail.occlusionSamples, in: DetailBakeSettings.sampleCounts)
            detail.packs = try settings.flag("pack", pairs.count > 1)
            detail.trims = try settings.flag("trim", detail.trims)
            detail.splits = try settings.flag("cut", detail.splits)
            try settings.finish()
            result = try bake(pairs.map { DetailPair(low: $0.low, high: $0.high) }, detail, scene)
        default: return nil
        }
        var outcome = AutomationAuthoring.Outcome()
        outcome.command = result.command
        outcome.output = ["materialID": result.materialID.uuidString, "images": result.images.mapValues(\.uuidString), "notes": result.notes,
                          "sets": result.sets.map { ["materialID": $0.materialID.uuidString, "name": $0.name, "images": $0.images.mapValues(\.uuidString),
                                                     "ids": $0.objectIDs.map(\.uuidString), "width": $0.width, "height": $0.height] as [String: Any] }]
        if !result.overlapping.isEmpty { outcome.output["overlapping"] = result.overlapping.map(\.uuidString) }
        return outcome
    }
}
