import Foundation

extension DocumentSnapshot {
    /// Refuses a deletion while a driver on something that stays still reads a deleted resource. Names who reads what, and the way out.
    func checkDriversStillRead(deleting gone: Set<AnimatedPath.Owner>, with links: [LostObjectLink] = []) throws {
        func stays(_ driver: PropertyDriver) -> Bool {
            !gone.contains(driver.target.typedOwner) && links.removing(driver.target) == nil
        }
        for driver in propertyAnimation?.drivers ?? [] where stays(driver) {
            guard let link = driver.variables.values.lazy.compactMap(links.removing).first else { continue }
            throw PolyCoreError.invalidOperation("‘\(ownerName(driver.target.typedOwner))’ reads a setting of ‘\(link.name)’ on ‘\(link.ownerName)’ in a driver, and that goes with ‘\(link.targetName)’. "
                + "Remove that driver first, then delete ‘\(link.targetName)’.")
        }
        var read: AnimatedPath?, readers = [AnimatedPath.Owner](), drivers = 0, settings = Set<AnimatedPath>()
        for driver in propertyAnimation?.drivers ?? [] where stays(driver) {
            let inputs = driver.variables.sorted { $0.key < $1.key }.map(\.value).filter {
                gone.contains($0.typedOwner) && (read == nil || read?.typedOwner == $0.typedOwner)
            }
            guard let first = inputs.first else { continue }
            if read == nil { read = first }
            drivers += 1
            settings.formUnion(inputs.filter { $0.typedOwner == first.typedOwner })
            if !readers.contains(driver.target.typedOwner) { readers.append(driver.target.typedOwner) }
        }
        guard let read, let reader = readers.first else { return }
        let object = "‘\(ownerName(read.typedOwner))’"
        let who = "‘\(ownerName(reader))’" + (readers.count > 1 ? " and \(readers.count - 1) more read" : " reads")
        let what = settings.count == 1 ? settingLabel(read) : "settings"
        throw PolyCoreError.invalidOperation("\(who) \(what) of \(object) in \(drivers == 1 ? "a driver" : "drivers"). "
            + "Remove \(drivers == 1 ? "that driver" : "those drivers") first, then delete \(object).")
    }

    private func ownerName(_ owner: AnimatedPath.Owner) -> String {
        switch owner {
        case .object(let id): objects[id]?.name ?? "the object"
        case .skeleton(let id): skeletons[id]?.name ?? "the armature"
        case .material(let id): materials[id]?.name ?? "the material"
        }
    }

    /// The name the app shows. A key that is an ID, or belongs to a node input with a name, never appears.
    private func settingLabel(_ path: AnimatedPath) -> String {
        if path.channel == .geometryInput, let key = path.key?.split(separator: "/", maxSplits: 1).map(String.init), let id = key.first,
           let graph = objects[ObjectID(rawValue: path.owner)]?.kind.meshData?.geometryGraph, graph.id.rawValue == path.element,
           let input = graph.inputs.first(where: { $0.id == id }) {
            return ([input.name] + key.dropFirst()).joined(separator: " ")
        }
        if let key = path.key, UUID(uuidString: key) != nil { return path.channel.displayName }
        return curveLabel(.property(path))
    }
}
