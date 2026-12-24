import Foundation

/// Refuses settings a tool does not have. Ignoring them would report success for something that never happened.
extension MCPToolRegistry {
    private static let settingNames: [String: Set<String>] = Dictionary(
        allSchemas.map { ($0.name, Set($0.inputSchema["properties"]?.objectValue?.keys.map { $0 } ?? [])) },
        uniquingKeysWith: { $0.union($1) }
    )

    /// Names agents often try, and what MacPoly calls the same thing.
    private static let otherNames: [String: [String]] = [
        "position": ["translation"], "location": ["translation", "position"], "translate": ["translation"],
        "translation": ["position"], "rotation": ["rotationDegrees"], "rotate": ["rotationDegrees"],
        "type": ["kind"], "primitive": ["kind"], "shape": ["kind"],
        "color": ["baseColor", "color"], "colour": ["baseColor", "color"], "emission": ["emissive"],
        "id": ["object"], "objectID": ["object"], "objectId": ["object"], "objectName": ["object"], "target": ["object"],
        "objectIDs": ["objects"], "materialID": ["material"], "materialName": ["material", "name"],
        "file": ["path", "outputPath"], "filename": ["path", "outputPath"], "filePath": ["path", "outputPath"], "output": ["outputPath"]
    ]

    static func checkSettings(of tool: String, in arguments: [String: JSONValue]) throws {
        guard let known = settingNames[tool] else { return }
        // Some clients send null for a setting they leave out.
        let unknown = arguments.filter { !$0.value.isNull && !known.contains($0.key) }.keys.sorted()
        guard !unknown.isEmpty else { return }
        let hints = unknown.compactMap { name in closest(to: name, in: known).map { "Use '\($0)' instead of '\(name)'." } }
        let choices = known.isEmpty ? "\(tool) has no settings." : "Settings of \(tool): \(known.sorted().joined(separator: ", "))."
        throw MCPToolError(
            code: "UNKNOWN_SETTING",
            message: "\(tool) has no setting named \(unknown.map { "'\($0)'" }.joined(separator: " or ")). Nothing was changed.",
            suggestedAction: (hints + [choices]).joined(separator: " ")
        )
    }

    private static func closest(to name: String, in known: Set<String>) -> String? {
        if let usual = otherNames[name]?.first(where: known.contains) { return usual }
        let plain = simplified(name)
        let ranked = known.map { ($0, distance(plain, simplified($0))) }.min { ($0.1, $0.0) < ($1.1, $1.0) }
        guard let (match, edits) = ranked, edits <= max(1, plain.count / 4) else { return nil }
        return match
    }

    private static func simplified(_ name: String) -> [Character] {
        Array(name.lowercased().filter { $0 != "_" && $0 != "-" })
    }

    /// How many letters have to be added, removed or replaced.
    private static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for (i, letter) in a.enumerated() {
            var corner = row[0]
            row[0] = i + 1
            for (j, other) in b.enumerated() {
                let next = min(row[j] + 1, row[j + 1] + 1, corner + (letter == other ? 0 : 1))
                corner = row[j + 1]
                row[j + 1] = next
            }
        }
        return row[b.count]
    }
}
