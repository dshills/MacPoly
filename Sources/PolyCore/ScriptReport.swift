import Foundation

/// What a run did, in words for the person who started it.
public enum ScriptReport {
    /// "Added 4 objects and 1 material. Changed 2 objects."
    public static func changes(from old: DocumentSnapshot, to new: DocumentSnapshot) -> String {
        var added = [String](), changed = [String](), removed = [String]()
        func count<ID: Hashable, Value: Equatable>(_ word: String, _ old: [ID: Value], _ new: [ID: Value],
                                                   isSame: (Value, Value) -> Bool = { $0 == $1 }) {
            func note(_ list: inout [String], _ total: Int) {
                if total > 0 { list.append("\(total) \(word)\(total == 1 ? "" : "s")") }
            }
            note(&added, new.keys.count { old[$0] == nil })
            note(&removed, old.keys.count { new[$0] == nil })
            note(&changed, new.count { id, value in old[id].map { !isSame($0, value) } ?? false })
        }
        count("object", old.objects, new.objects) { before, after in
            guard before == after else { return false }
            guard let mesh = after.kind.meshData?.meshID else { return true }
            return old.meshes[mesh] == new.meshes[mesh]
        }
        count("material", old.materials, new.materials)
        let parts = [("Added", added), ("Changed", changed), ("Removed", removed)]
            .filter { !$0.1.isEmpty }.map { "\($0) \($1.joined(separator: " and "))." }
        return parts.isEmpty ? "Finished. Nothing in the project changed." : parts.joined(separator: " ")
    }

    /// The line of `file` that an error message points at. Python names the
    /// cause last. The others name it first, but compilers can put warnings before it.
    public static func line(in output: String, file: String) -> Int? {
        let name = NSRegularExpression.escapedPattern(for: file)
        // MacPoly's own library has a script.py, too, and it is often where an error comes up.
        let python = file.hasSuffix(".py")
        let place = #"(?:^|[/\s])\#(name):(\d{1,7})"#
        for pattern in python ? [#"File "(?![^"\n]*/Python/macpoly/)(?:[^"\n]*/)?\#(name)", line (\d{1,7})"#] : [place + #":\d+: (?:fatal )?error"#, place] {
            guard let search = try? NSRegularExpression(pattern: pattern, options: .anchorsMatchLines) else { return nil }
            let matches = search.matches(in: output, range: NSRange(output.startIndex..., in: output))
            if let match = python ? matches.last : matches.first, let range = Range(match.range(at: 1), in: output) { return Int(output[range]) }
        }
        return nil
    }
}
