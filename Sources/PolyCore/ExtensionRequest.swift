import Foundation

struct ExtensionRequest: Codable, Sendable {
    let script: String
    let input: String
    let timeoutMS: Int

    static let inputLimit = 4 << 20
    static let outputLimit = 1 << 20
}
