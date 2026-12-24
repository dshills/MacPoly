import Foundation

extension DocumentSnapshot {
    /// Refuses a deletion while a driver on something that stays still reads one of the objects. Names who reads what, and the way out.
    func checkDriversStillRead(deleting gone: Set<ObjectID>, with links: [LostObjectLink] = []) throws {
        func stays(_ driver: PropertyDriver) -> Bool {
            !gone.contains(ObjectID(rawValue: driver.target.owner)) && links.removing(driver.target) == nil
        }
        for driver in propertyAnimation?.drivers ?? [] where stays(driver) {
            guard let link = driver.variables.values.lazy.compactMap(links.removing).first else { continue }
            throw PolyCoreError.invalidOperation("‘\(ownerName(driver.target.owner))’ reads a setting of ‘\(link.name)’ on ‘\(link.ownerName)’ in a driver, and that goes with ‘\(link.targetName)’. "
                + "Remove that driver first, then delete ‘\(link.targetName)’.")
        }
        var read: AnimatedPath?, readers = [UUID](), drivers = 0, settings = Set<AnimatedPath>()
        for driver in propertyAnimation?.drivers ?? [] where stays(driver) {
            let inputs = driver.variables.sorted { $0.key < $1.key }.map(\.value).filter {
                gone.contains(ObjectID(rawValue: $0.owner)) && (read == nil || read?.owner == $0.owner)
            }
            guard let first = inputs.first else { continue }
            if read == nil { read = first }
            drivers += 1
            settings.formUnion(inputs.filter { $0.owner == first.owner })
            if !readers.contains(driver.target.owner) { readers.append(driver.target.owner) }
        }
        guard let read, let reader = readers.first else { return }
        let object = "‘\(objects[ObjectID(rawValue: read.owner)]?.name ?? "the object")’"
        let who = "‘\(ownerName(reader))’" + (readers.count > 1 ? " and \(readers.count - 1) more read" : " reads")
        let what = settings.count == 1 ? settingLabel(read) : "settings"
        throw PolyCoreError.invalidOperation("\(who) \(what) of \(object) in \(drivers == 1 ? "a driver" : "drivers"). "
            + "Remove \(drivers == 1 ? "that driver" : "those drivers") first, then delete \(object).")
    }

    private func ownerName(_ owner: UUID) -> String {
        objects[ObjectID(rawValue: owner)]?.name ?? skeletons[SkeletonID(rawValue: owner)]?.name
            ?? materials[MaterialID(rawValue: owner)]?.name ?? "Another item"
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
