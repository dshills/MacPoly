import Foundation
import simd
import PolyCore

// MARK: - Recursive Sendable JSON Value

public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? container.decode(Double.self) {
            self = .double(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONValue].self) {
            self = .array(arr)
        } else if let obj = try? container.decode([String: JSONValue].self) {
            self = .object(obj)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case .bool(let b):
            try container.encode(b)
        case .int(let i):
            try container.encode(i)
        case .double(let d):
            if d.isFinite {
                try container.encode(d)
            } else {
                try container.encodeNil()
            }
        case .string(let s):
            try container.encode(s)
        case .array(let arr):
            try container.encode(arr)
        case .object(let obj):
            try container.encode(obj)
        }
    }

    // MARK: - Ergonomic Accessors

    public var isNull: Bool {
        if case .null = self { return true }
        return false
    }

    public var boolValue: Bool? {
        if case .bool(let b) = self { return b }
        return nil
    }

    public var intValue: Int? {
        switch self {
        case .int(let i): return Int(exactly: i)
        case .double(let d): return Int(exactly: d)
        default: return nil
        }
    }

    public var uint64Value: UInt64? {
        switch self {
        case .int(let i): return i >= 0 ? UInt64(i) : nil
        case .double(let d): return UInt64(exactly: d)
        case .string(let s): return UInt64(s)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case .double(let d): return d.isFinite ? d : nil
        case .int(let i): return Double(i)
        default: return nil
        }
    }

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var arrayValue: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self {
            return o[key]
        }
        return nil
    }

    public var vec3Value: SIMD3<Double>? {
        if let arr = arrayValue, arr.count == 3,
           let x = arr[0].doubleValue,
           let y = arr[1].doubleValue,
           let z = arr[2].doubleValue {
            return SIMD3<Double>(x, y, z)
        }
        if let obj = objectValue,
           let x = obj["x"]?.doubleValue,
           let y = obj["y"]?.doubleValue,
           let z = obj["z"]?.doubleValue {
            return SIMD3<Double>(x, y, z)
        }
        return nil
    }

    public var vec4Value: SIMD4<Double>? {
        if let arr = arrayValue {
            if arr.count == 4,
               let x = arr[0].doubleValue,
               let y = arr[1].doubleValue,
               let z = arr[2].doubleValue,
               let w = arr[3].doubleValue {
                return SIMD4<Double>(x, y, z, w)
            }
            if arr.count == 3,
               let x = arr[0].doubleValue,
               let y = arr[1].doubleValue,
               let z = arr[2].doubleValue {
                return SIMD4<Double>(x, y, z, 1.0)
            }
        }
        return nil
    }

    public static func from(_ v: SIMD3<Double>) -> JSONValue {
        .array([.double(v.x), .double(v.y), .double(v.z)])
    }

    public static func from(_ v: SIMD4<Double>) -> JSONValue {
        .array([.double(v.x), .double(v.y), .double(v.z), .double(v.w)])
    }

    public static func from(_ b: BoundingBox3d) -> JSONValue {
        if !b.isValid {
            return .object(["valid": .bool(false)])
        }
        return .object([
            "valid": .bool(true),
            "min": .from(b.min),
            "max": .from(b.max),
            "center": .from(b.center),
            "extents": .from(b.extents)
        ])
    }

    public static func from(_ d: DiagnosticItem) -> JSONValue {
        var dict: [String: JSONValue] = [
            "code": .string(d.code),
            "severity": .string(d.severity.rawValue),
            "message": .string(d.message)
        ]
        if let entity = d.targetEntity { dict["targetEntity"] = .string(entity) }
        if let action = d.suggestedAction { dict["suggestedAction"] = .string(action) }
        if let raw = d.rawDetails { dict["rawDetails"] = .string(raw) }
        return .object(dict)
    }

    public func toPrettyJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public func toCompactJSONString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}

// MARK: - JSON-RPC 2.0 Types

public enum JSONRPCID: Sendable, Hashable, Codable {
    case int(Int64)
    case string(String)
    case null

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let i = try? c.decode(Int64.self) {
            self = .int(i)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "JSON-RPC id must be string, integer, or null")
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .int(let i): try c.encode(i)
        case .string(let s): try c.encode(s)
        case .null: try c.encodeNil()
        }
    }
}

public enum JSONRPCErrorCode {
    public static let parseError: Int = -32700
    public static let invalidRequest: Int = -32600
    public static let methodNotFound: Int = -32601
    public static let invalidParams: Int = -32602
    public static let internalError: Int = -32603
}

public struct JSONRPCRequest: Sendable, Codable {
    public let jsonrpc: String
    public let id: JSONRPCID?
    public let method: String
    public let params: JSONValue?
}

public struct JSONRPCErrorObject: Sendable, Codable {
    public let code: Int
    public let message: String
    public let data: JSONValue?

    public init(code: Int, message: String, data: JSONValue? = nil) {
        self.code = code
        self.message = message
        self.data = data
    }
}

public struct JSONRPCResponse: Sendable, Codable {
    public let jsonrpc: String
    public let id: JSONRPCID
    public let result: JSONValue?
    public let error: JSONRPCErrorObject?

    public init(id: JSONRPCID, result: JSONValue) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = result
        self.error = nil
    }

    public init(id: JSONRPCID, error: JSONRPCErrorObject) {
        self.jsonrpc = "2.0"
        self.id = id
        self.result = nil
        self.error = error
    }
}

// MARK: - MCP Tool & Content Types

public enum MCPContent: Sendable, Equatable {
    case text(String)
    case image(base64Data: String, mimeType: String)

    public var jsonValue: JSONValue {
        switch self {
        case .text(let text):
            return .object([
                "type": .string("text"),
                "text": .string(text)
            ])
        case .image(let data, let mimeType):
            return .object([
                "type": .string("image"),
                "data": .string(data),
                "mimeType": .string(mimeType)
            ])
        }
    }
}

public struct MCPToolCallResult: Sendable {
    public let content: [MCPContent]
    public let isError: Bool

    public init(content: [MCPContent], isError: Bool = false) {
        self.content = content
        self.isError = isError
    }

    public static func json(_ value: JSONValue, extraContent: [MCPContent] = []) -> MCPToolCallResult {
        var blocks: [MCPContent] = [.text(value.toCompactJSONString())]
        blocks.append(contentsOf: extraContent)
        return MCPToolCallResult(content: blocks, isError: false)
    }

    /// Joins the notes of an answer that is an object. Any other answer stays as it is.
    func adding(note: String) -> MCPToolCallResult {
        guard case .text(let text)? = content.first, let data = text.data(using: .utf8),
              case .object(var answer)? = try? JSONDecoder().decode(JSONValue.self, from: data) else { return self }
        var notes: [JSONValue] = []
        if case .array(let known)? = answer["notes"] { notes = known } else if answer["notes"] != nil { return self }
        answer["notes"] = .array(notes + [.string(note)])
        return MCPToolCallResult(content: [.text(JSONValue.object(answer).toCompactJSONString())] + content.dropFirst(), isError: isError)
    }

    public static func error(
        code: String,
        message: String,
        suggestedAction: String? = nil,
        diagnostics: [DiagnosticItem] = []
    ) -> MCPToolCallResult {
        var payload: [String: JSONValue] = [
            "error": .bool(true),
            "code": .string(code),
            "message": .string(message)
        ]
        if let suggestedAction {
            payload["suggestedAction"] = .string(suggestedAction)
        }
        if !diagnostics.isEmpty {
            payload["diagnostics"] = .array(diagnostics.map(JSONValue.from))
        }
        return MCPToolCallResult(
            content: [.text(JSONValue.object(payload).toPrettyJSONString())],
            isError: true
        )
    }

    public var jsonValue: JSONValue {
        .object([
            "content": .array(content.map(\.jsonValue)),
            "isError": .bool(isError)
        ])
    }
}

public struct MCPToolError: Error, Sendable {
    public let code: String
    public let message: String
    public let suggestedAction: String?
    public let diagnostics: [DiagnosticItem]

    public init(
        code: String = "TOOL_ERROR",
        message: String,
        suggestedAction: String? = nil,
        diagnostics: [DiagnosticItem] = []
    ) {
        self.code = code
        self.message = message
        self.suggestedAction = suggestedAction
        self.diagnostics = diagnostics
    }
}

public struct MCPToolSchema: Sendable {
    public let name: String
    public let description: String
    public let inputSchema: JSONValue

    public init(name: String, description: String, inputSchema: JSONValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }

    public var jsonValue: JSONValue { listing(includeTitle: true) }

    func listing(includeTitle: Bool) -> JSONValue {
        .object([
            "name": .string(name),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": MCPToolGuide.annotations(for: name, includeTitle: includeTitle)
        ])
    }
}

// MARK: - Schema Construction Helpers

internal enum MCPSchemaBuilder {
    static func object(
        properties: [String: JSONValue],
        required: [String] = []
    ) -> JSONValue {
        var dict: [String: JSONValue] = [
            "type": .string("object"),
            "properties": .object(properties)
        ]
        if !required.isEmpty {
            dict["required"] = .array(required.map { .string($0) })
        }
        return .object(dict)
    }

    static func string(_ desc: String, enumValues: [String]? = nil) -> JSONValue {
        var d: [String: JSONValue] = [
            "type": .string("string"),
            "description": .string(desc)
        ]
        if let enumValues {
            d["enum"] = .array(enumValues.map { .string($0) })
        }
        return .object(d)
    }

    static func number(_ desc: String) -> JSONValue {
        .object([
            "type": .string("number"),
            "description": .string(desc)
        ])
    }

    static func integer(_ desc: String) -> JSONValue {
        .object([
            "type": .string("integer"),
            "description": .string(desc)
        ])
    }

    static func boolean(_ desc: String) -> JSONValue {
        .object([
            "type": .string("boolean"),
            "description": .string(desc)
        ])
    }

    static func vec3(_ desc: String) -> JSONValue {
        .object([
            "type": .string("array"),
            "items": .object(["type": .string("number")]),
            "minItems": .int(3),
            "maxItems": .int(3),
            "description": .string(desc)
        ])
    }

    private static let threeNumbers: JSONValue = .object(["type": .string("array"), "items": .object(["type": .string("number")]), "minItems": .int(3), "maxItems": .int(3)])

    static func numberOrVec3(_ desc: String) -> JSONValue {
        .object(["anyOf": .array([.object(["type": .string("number")]), threeNumbers]), "description": .string(desc)])
    }

    static func stringOrNull(_ desc: String) -> JSONValue {
        .object(["type": .array([.string("string"), .string("null")]), "description": .string(desc)])
    }

    /// A number, a switch, or 2 to 4 numbers such as a place or color.
    static func nodeValue(_ desc: String, orNull: Bool = false, orName: Bool = false) -> JSONValue {
        var choices: [JSONValue] = [.object(["type": .string("number")]), .object(["type": .string("boolean")]),
                                    .object(["type": .string("array"), "items": .object(["type": .string("number")]), "minItems": .int(2), "maxItems": .int(4)])]
        if orName { choices.append(.object(["type": .string("string")])) }
        if orNull { choices.append(.object(["type": .string("null")])) }
        return .object(["anyOf": .array(choices), "description": .string(desc)])
    }

    static func array(items: JSONValue, description: String) -> JSONValue {
        .object([
            "type": .string("array"),
            "items": items,
            "description": .string(description)
        ])
    }
}
