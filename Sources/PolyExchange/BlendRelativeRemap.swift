import Foundation

/// Audit of the exact Blender paths changed in a verified destination copy.
/// Relative paths use literal POSIX components, not URL escape sequences.
public struct BlendPathEdit: Codable, Equatable, Sendable {
    public let resource: String
    public let before: String
    public let after: String
}

struct BlendRelativeRemap {
    let root: ExchangeRoot
    let source: URL
    let destination: URL
    let edits: [Entry]

    struct Entry {
        let range: Range<Int>
        let target: URL
        let path: BlendPathEdit
    }

    init(archive: BlendArchive, source: URL, destination: URL, authorizedRoot: URL) throws {
        let root = try ExchangeRoot(authorizedRoot)
        self.root = root
        self.source = source
        self.destination = destination
        try Self.checkDirectory(source, under: root, supplied: authorizedRoot)
        try Self.checkDirectory(destination, under: root, supplied: authorizedRoot)
        let fields = try Self.references(in: archive)
        var result = [Entry]()
        for (range, id, name) in fields {
            let target = try Self.resolve(name, from: source, in: root)
            let path = try Self.relativePath(to: target, from: destination)
            try BlendLimits.check(path.utf8.count < range.count,
                                  "Remapped path for \(id) exceeds the Blender field. Choose a closer folder.")
            let change = BlendPathEdit(resource: id, before: name, after: path)
            result.append(.init(range: range, target: target, path: change))
        }
        self.edits = result
    }

    /// Both filenames are chosen by the user. Disallow directory aliases inside
    /// their root, even for copies with no external references.
    static func checkDirectory(_ file: URL, under root: ExchangeRoot, supplied: URL) throws {
        let parent = file.deletingLastPathComponent().standardizedFileURL
        let prefix = supplied.standardizedFileURL.pathComponents
        let components = parent.pathComponents
        try BlendLimits.check(file.isFileURL && components.starts(with: prefix) && components.count <= 128 &&
                              !file.pathComponents.contains("..") && !file.pathComponents.contains("."),
                              "Choose a common project folder containing the source and destination.")
        let suffix = components.dropFirst(prefix.count)
        let actual = try ExchangeRoot(parent)
        try BlendLimits.check(actual.root.pathComponents == root.root.pathComponents + suffix,
                              "Use a real project folder without intervening symbolic links.")
    }

    static func referenceToken(_ stored: String) throws -> String {
        guard stored.hasPrefix("//"), !stored.hasPrefix("///") else {
            throw ExchangeError.invalidInput("Use Blender-relative // image and library links before moving the copy.")
        }
        let path = String(stored.dropFirst(2))
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let names = parts.drop { $0 == ".." || $0 == "." }
        guard !names.isEmpty, parts.count <= 128, names.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
              !path.contains("<"), !path.contains(">") else {
            throw ExchangeError.invalidInput("Use ordinary single-file links without patterns or intervening traversal.")
        }
        // ExchangeRoot accepts URI references. A '%' in Blender is a literal
        // filename character. Never decode it into a separator or traversal.
        return path.replacingOccurrences(of:"%",with:"%25")
    }

    static func resolve(_ stored: String, from file: URL, in root: ExchangeRoot) throws -> URL {
        let token = try referenceToken(stored)
        do { return try root.resolve(token, relativeTo:file) }
        catch { throw ExchangeError.invalidInput("Missing or unsafe Blender reference \(stored). Choose regular files inside the authorized directory.") }
    }

    static func relativePath(to target: URL, from destination: URL) throws -> String {
        let from = destination.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let to = target.pathComponents
        var shared = 0
        while shared < from.count && shared < to.count - 1 && from[shared] == to[shared] { shared += 1 }
        let parts = Array(repeating: "..", count: from.count-shared) + to.dropFirst(shared)
        try BlendLimits.check(!parts.isEmpty && parts.count <= 128, "The destination is too far from a linked file.")
        return "//" + parts.joined(separator:"/")
    }

    /// Rewrite only qualified, local, single-record resource fields. Look for
    /// additional // tokens outside those fields and known output defaults so
    /// a cache, sequence, script string or other unknown link cannot go stale.
    private static func references(in archive: BlendArchive) throws -> [(Range<Int>,String,String)] {
        var result = [(Range<Int>,String,String)]()
        let marker = Data("//".utf8)
        for block in archive.blocks {
            let type = archive.layouts[block.schema].name
            if block.code == "DNA1" || block.code == "TEST" && block.schema == 0 { continue }
            var allowed = [Range<Int>]()
            if type == "Image" || type == "Library" || block.code == "IM" || block.code == "LI" {
                let image = type == "Image"
                try BlendLimits.check(result.count < 4096 && block.count == 1 &&
                    (image && block.code == "IM" || type == "Library" && block.code == "LI"),
                    "Unsupported Blender image or library block.")
                let record = try archive.record(block)
                let id = try record.nested("id")
                let resource = try id.string("name")
                try BlendLimits.check(try id.pointer("lib") == 0 && id.pointer("override_library") == 0 &&
                    record.pointer("packedfile") == 0 && resource.hasPrefix(block.code),
                    "Packed, linked or overridden image and library records require a sibling copy.")
                if image {
                    try BlendLimits.check(try record.short("source") == 1 && record.nested("packedfiles").pointer("first") == 0 &&
                        record.nested("autosave_packedfiles").pointer("first") == 0 && record.nested("views").pointer("first") == 0,
                        "Only unpacked, single-file images can be remapped.")
                } else {
                    try BlendLimits.check(try record.pointer("archive_parent_library") == 0,
                                          "Nested Blender libraries require a sibling copy.")
                }
                let start = try record.field("name",size:1024)
                let path = try record.string("name")
                try BlendLimits.check(image || path.lowercased().hasSuffix(".blend"), "Expected a Blender library filename.")
                allowed.append(start..<(start+1024))
                result.append((start..<(start+1024),resource,path))
            } else if type == "Scene" && block.code == "SC" && block.count == 1 {
                // Blender leaves these bare output-directory defaults unchanged.
                let render = try archive.record(block).nested("r")
                for field in [try render.field("pic",size:1024), try render.nested("bake").field("filepath",size:1024)]
                    where archive.data[field+2] == 0 {
                    allowed.append(field..<(field+2))
                }
            }
            if block.length < 2 { continue }
            let end = block.start+block.length
            var pos = block.start
            while let match = archive.data.range(of:marker, in:pos..<end) {
                guard let range = allowed.first(where: { $0.contains(match.lowerBound) && match.upperBound <= $0.upperBound }) else {
                    throw ExchangeError.unsupportedFeature("Unclassified // reference in Blender \(type). Use a sibling copy or remap in Blender.")
                }
                pos = range.upperBound
            }
        }
        return result
    }

    func apply(to data: inout Data, excluding controls: Set<Int>) throws {
        for edit in edits {
            try BlendLimits.check(!edit.range.contains(where: controls.contains), "Overlapping link and control fields.")
            var bytes = Data(edit.path.after.utf8)
            bytes.append(Data(count:edit.range.count-bytes.count))
            data.replaceSubrange(edit.range, with:bytes)
        }
    }

    func verify(_ copy: BlendArchive) throws {
        let fields = try Self.references(in: copy)
        try BlendLimits.check(fields.count == edits.count)
        for ((range,id,name), edit) in zip(fields,edits) {
            try BlendLimits.check(range == edit.range && id == edit.path.resource && name == edit.path.after &&
                (try Self.resolve(name,from:destination,in:root)).path == edit.target.path &&
                (try Self.resolve(edit.path.before,from:source,in:root)).path == edit.target.path,
                "Blender relative link verification failed for \(id).")
        }
    }
}
