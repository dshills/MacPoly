import Foundation

extension DocumentSnapshot {
    /// Keeps smoke, fire and fog valid after a library merge, and says what stayed behind.
    mutating func pruneLibraryVolumes(source: DocumentSnapshot, before: DocumentSnapshot, namespace: LibraryNamespace) -> [String] {
        guard usesVolumes else { return [] }
        var notes = [String]()
        // Bakes that were here first stay. New ones come along while the project has room for them.
        var bytes = 0, left = [String]()
        let held = Set(before.volumeBakes.keys)
        for id in volumeBakes.keys.sorted(by: { held.contains($0) == held.contains($1) ? $0 < $1 : held.contains($0) }) {
            guard objects[id]?.volume?.holdsCells == true else { volumeBakes[id] = nil; continue }
            let size = volumeBakes[id]!.byteCount
            guard bytes + size <= VolumeBake.maximumBytes else {
                left.append(objects[id]!.name)
                volumeBakes[id] = nil
                continue
            }
            bytes += size
        }
        if !left.isEmpty {
            notes.append("The baked smoke of \(left.sorted().quotedList) stays in the library, because this project would hold more than 1 GB of it. Bake it here with less detail.")
        }
        // The names of missing emitters may only be known to the shot or to the library.
        var names = before
        for (id, object) in source.objects where names.objects[namespace.map(id)] == nil { names.objects[namespace.map(id)] = object }
        pruneVolumes(before: names)
        let own = Set(source.objects.keys.map(namespace.map))
        let missing = objects.values.filter { $0.volume?.sourceIDs.contains { objects[$0] == nil } == true && own.contains($0.id) }.map(\.name)
        if !missing.isEmpty { notes.append("An emitter or obstacle of \(missing.sorted().quotedList) is missing. Its settings name it.") }
        return notes
    }
}
