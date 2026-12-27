import Foundation
import PolyCore

/// Engines match animations by the names of bones, so every bone keeps its exact name in a file and other nodes give way.
struct BoneNames {
    /// Every bone name that the file will hold.
    private(set) var taken = Set<String>()
    /// Skeletons that share a bone name with an earlier one.
    private(set) var repeated = Set<SkeletonID>()
    private(set) var notes = [String]()

    /// `rigs` in the order in which the file holds them.
    init(_ snapshot: DocumentSnapshot, rigs: [SkeletonID]) {
        var seen = Set<SkeletonID>()
        for rig in rigs where seen.insert(rig).inserted {
            guard let skeleton = snapshot.skeletons[rig] else { continue }
            let own = Set(skeleton.joints.map { Self.clean($0.name) })
            let shared = own.intersection(taken)
            if let example = shared.min() {
                repeated.insert(rig)
                notes.append("“\(skeleton.name)” has bone names that an earlier skeleton in this file has too, such as “\(example)”. Both keep them. Some engines number equal names, so export each character to its own file if its animations are matched by name.")
            }
            let twice = Dictionary(grouping: skeleton.joints) { Self.clean($0.name) }.filter { $0.value.count > 1 && !$0.key.isEmpty }.keys.sorted()
            if !twice.isEmpty { notes.append("“\(skeleton.name)” has more than one bone called \(twice.prefix(5).map { "“\($0)”" }.joined(separator: ", ")). Give each its own name, or animations cannot tell them apart.") }
            if !skeleton.hiddenBones.isEmpty { notes.append("“\(skeleton.name)” has hidden bone groups. All bones are exported, the hidden ones too.") }
            taken.formUnion(own)
        }
        taken.remove("")
    }

    private static func clean(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Says which object got another name. Call it for each name that an object wanted and got.
    mutating func gave(_ wanted: String, _ got: String) {
        let name = Self.clean(wanted)
        guard !name.isEmpty, got != name else { return }
        // A name allocated to an earlier object can displace a later one too.
        let reason = taken.contains(name) ? "a bone has that name" : "its original name is already in use"
        notes.append("The object “\(name)” is called “\(got)” in the file, because \(reason).")
    }
}
