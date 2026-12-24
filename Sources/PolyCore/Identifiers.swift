import Foundation

/// Strongly-typed UUID-backed identifier with deterministic lowercase UUID string encoding and ordering.
public protocol EntityID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible, CodingKeyRepresentable, RawRepresentable where RawValue == UUID {
    init(rawValue: UUID)
}

public extension EntityID {
    init() {
        self.init(rawValue: UUID())
    }

    init(_ uuid: UUID) {
        self.init(rawValue: uuid)
    }

    init?(uuidString: String) {
        guard let uuid = UUID(uuidString: uuidString) else { return nil }
        self.init(rawValue: uuid)
    }

    init(bytes16: [UInt8]) {
        precondition(bytes16.count == 16, "UUID requires exactly 16 bytes")
        let tuple: uuid_t = (
            bytes16[0], bytes16[1], bytes16[2], bytes16[3],
            bytes16[4], bytes16[5], bytes16[6], bytes16[7],
            bytes16[8], bytes16[9], bytes16[10], bytes16[11],
            bytes16[12], bytes16[13], bytes16[14], bytes16[15]
        )
        self.init(rawValue: UUID(uuid: tuple))
    }

    var uuidString: String {
        rawValue.uuidString.lowercased()
    }

    var description: String {
        uuidString
    }

    var bytes16: [UInt8] {
        let u = rawValue.uuid
        return [
            u.0, u.1, u.2, u.3,
            u.4, u.5, u.6, u.7,
            u.8, u.9, u.10, u.11,
            u.12, u.13, u.14, u.15
        ]
    }

    func withUUIDBytes<R>(_ body: (UnsafePointer<UInt8>) throws -> R) rethrows -> R {
        let bytes = bytes16
        return try bytes.withUnsafeBufferPointer { ptr in
            try body(ptr.baseAddress!)
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.uuidString < rhs.uuidString
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let uuid = UUID(uuidString: string) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid UUID string '\(string)' for \(Self.self)"
            )
        }
        if let references = decoder.userInfo[LibraryReferences.key] as? LibraryReferences { references.add(Self(rawValue:uuid)) }
        if let namespace = decoder.userInfo[LibraryCoding.namespaceKey] as? LibraryNamespace {
            self = namespace.map(Self(rawValue:uuid))
        } else { self.init(rawValue:uuid) }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(uuidString)
    }

    var codingKey: any CodingKey {
        EntityIDCodingKey(stringValue: uuidString)
    }

    init?<T: CodingKey>(codingKey: T) {
        self.init(uuidString: codingKey.stringValue)
    }
}

private struct EntityIDCodingKey: CodingKey, Sendable {
    var stringValue: String
    var intValue: Int? { nil }

    init(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        return nil
    }
}

public struct DocumentID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct SceneID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct ObjectID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct CollectionID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct MeshID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct MaterialID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct ImageID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct ClipID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct ModifierID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct TrackID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}

public struct KeyID: EntityID {
    public let rawValue: UUID
    public init(rawValue: UUID) { self.rawValue = rawValue }
}
