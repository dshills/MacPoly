import Foundation
import PolyCore


extension ScriptingAPI.Variant {
    /// A modeling tool as scripts see it, with the settings it reads.
    init(_ tool: MeshTool) {
        name = tool.rawValue
        // Scripts name the parts instead of selecting them.
        summary = tool.summary.replacingOccurrences(of: "the selected ", with: "the ").replacingOccurrences(of: "selected ", with: "")
        works = switch tool.domains {
        case [.vertex]: "vertex"
        case [.edge]: "edge"
        case [.face]: "face"
        default: "any"
        }
        settings = tool.parameters.map { ScriptingAPI.Field($0) }
    }
}

extension ScriptingAPI.Field {
    init(_ parameter: MeshToolParameter) {
        name = parameter.id
        required = false
        switch parameter.kind {
        case .length, .degrees, .fraction: type = "number"
        case .count: type = "integer"
        case .flag: type = "flag"
        case .choice(let names):
            type = "choice"
            values = names.map { $0.lowercased() }
        }
    }
}
