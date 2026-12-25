import PolyCore

/// Names the light settings that a USD file from MacPoly leaves out.
enum LightExportLoss {
    static func items(_ snapshot: DocumentSnapshot, ids: Set<ObjectID>) -> [ExchangeLossItem] {
        let lights = ids.compactMap { id in snapshot.objects[id].flatMap { object in object.kind.lightData.map { (object.name, $0.shaping) } } }
        func item(_ message: String, where isLost: (LightShaping) -> Bool) -> ExchangeLossItem? {
            let names = lights.filter { isLost($0.1) }.map(\.0).sorted()
            return names.isEmpty ? nil : ExchangeLossItem(code: .lighting, message: message, affectedEntities: names)
        }
        return [
            item("USD export leaves out which objects a light falls on. These lights will light everything.") { $0.reach != .everything },
            item("USD export leaves out lamp files and pictures in lights. These lights will shine evenly.") { $0.pattern != nil },
            item("USD export leaves out light groups.") { $0.group != nil }
        ].compactMap { $0 }
    }
}
