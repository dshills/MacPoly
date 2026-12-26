import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import PolyCore

/// Optional local assistance for broad creative prompts. Only the user's text
/// is sent to the on-device model. The answer is editable text, never a command.
public enum SceneBrief {
    public static var available: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), case .available = SystemLanguageModel.default.availability { return true }
        #endif
        return false
    }

    public static func suggest(_ prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), available {
            let instructions = """
            Turn a scene idea into a compact inventory for a 3D editor. Return only ONE line in English with comma-separated noun phrases, each naming one visible object or its count, a floor material, or one lighting style. No commentary, verbs, markdown or URLs. Keep all requested objects, counts and descriptions, including exclusions. For a broad scene idea choose 3 to 6 suitable props, such as a sofa, chair, lamp, desk, plant, vase, books, car, tree, barrel or crate. No more than 12 items.
            Example output: oak floor, cream sofa, two plants, reading lamp, soft afternoon lighting
            """
            let session = LanguageModelSession(instructions: instructions)
            #if compiler(>=6.4)
            let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: 175)
            #else
            let options = GenerationOptions(sampling: .greedy, maximumResponseTokens: 175)
            #endif
            let response = try await session.respond(to: String(prompt.prefix(1600)), options: options)
            let text = response.content.split(whereSeparator: \.isNewline).joined(separator: ", ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 1600 else { throw LibraryError("Try a shorter scene description.") }
            return text
        }
        #endif
        throw LibraryError("On-device writing assistance is unavailable. Enter a list of props, floor and lighting.")
    }
}
