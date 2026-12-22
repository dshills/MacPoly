import Foundation

struct ExtensionRequest: Codable, Sendable {
    let script: String
    let input: String
    let timeoutMS: Int

    /// API 2 moves geometry. Nil is API 1 with its original limits.
    var version: Int?

    var inputLimit: Int { version == 2 ? 10 << 20 : 4 << 20 }
    var outputLimit: Int { version == 2 ? 8 << 20 : 1 << 20 }
    static let maxInput = 10 << 20
}
