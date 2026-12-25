import Foundation
import PolyCore
import PolyEvaluation

/// Puts a file in the place of its earlier import instead of adding it once more.
public struct SceneImportReplace: Sendable, Equatable {
    /// What happens to shapes that were changed both in the file and in the scene.
    public var edited: ImportReplacement.Edited
    /// Whether objects that only the file has are added.
    public var addsNew: Bool

    public init(edited: ImportReplacement.Edited = .ask, addsNew: Bool = true) {
        self.edited = edited
        self.addsNew = addsNew
    }
}

public extension ExchangeImportResult {
    /// The same result, with every object knowing which file it came from. A changed file can then replace it.
    func remembering(_ file: URL) -> ExchangeImportResult {
        guard !isPartialPreview else { return self }
        return ExchangeImportResult(snapshot: snapshot.rememberingImport(of: file), bounds: bounds, report: report, isPartialPreview: isPartialPreview, variants: variants)
    }

    /// What would happen if this file took the place of its earlier import. Nil when the scene has none.
    func replacement(in scene: DocumentSnapshot, _ choice: SceneImportReplace = .init()) throws -> ImportReplacement? {
        guard !report.isBlocked, !isPartialPreview, !snapshot.isReadOnly else { return nil }
        return try scene.replacingImport(with: snapshot, edited: choice.edited, addsNew: choice.addsNew)
    }
}

public extension ImportReplacement {
    /// What changes, in words that need no knowledge of file formats.
    var lines: [SceneImportSummary.Line] {
        func names(_ ids: [ObjectID]) -> String {
            let all = ids.compactMap { snapshot.objects[$0]?.name }, shown = all.prefix(4).map { "“\($0)”" }
            return all.count > 4 ? shown.joined(separator: ", ") + " and \(all.count - 4) more" : shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        }
        func count(_ ids: [ObjectID], _ one: String, _ many: String) -> String { ids.count == 1 ? "1 " + one : "\(ids.count) " + many }
        var result = [SceneImportSummary.Line]()
        let clean = replaced.filter { !edited.contains($0) }, places = moved.filter { !replaced.contains($0) }
        if !clean.isEmpty { result.append(.init(symbol: "arrow.triangle.2.circlepath", text: count(clean, "shape changes: ", "shapes change: ") + names(clean))) }
        if !places.isEmpty { result.append(.init(symbol: "arrow.up.and.down.and.arrow.left.and.right", text: count(places, "object moves", "objects move") + " as in the file: " + names(places))) }
        if !added.isEmpty { result.append(.init(symbol: "plus.circle", text: "New: " + names(added))) }
        if !missing.isEmpty { result.append(.init(symbol: "tray", text: "No longer in the file, but kept in your scene: " + names(missing))) }
        for item in left.prefix(6) { result.append(.init(symbol: "lock", text: "“\(item.name)” keeps its shape. It " + item.reason)) }
        if left.count > 6 { result.append(.init(symbol: "lock", text: "\(left.count - 6) more keep their shape.")) }
        let loose = replaced.filter { GameAssetRealization.hasOutdatedHulls($0, in: snapshot) }
        if !loose.isEmpty { result.append(.init(symbol: "shippingbox", text: "Collision was fitted to the old shape. Fit it again for " + names(loose) + ".")) }
        if !changesAnything && left.isEmpty { result.append(.init(symbol: "checkmark.circle", text: "Nothing has changed in this file since you imported it.")) }
        return result
    }

    /// The question about shapes that were changed on both sides. Nil when there is none.
    var question: String? {
        let names = edited.compactMap { snapshot.objects[$0]?.name }
        guard let first = names.first else { return nil }
        return names.count == 1 ? "You changed “\(first)” here too." : "You changed “\(first)” and \(names.count - 1) more here too."
    }
}
