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
    /// Figures take their skeletons along from here on.
    func remembering(_ file: URL) -> ExchangeImportResult {
        guard !isPartialPreview else { return self }
        let noted = snapshot.rememberingImport(of: file, authoredNames: authoredNames, authoredParents: authoredParents)
        var result = ExchangeImportResult(snapshot: noted.carryingFigures(fromFile: true), bounds: bounds, report: report, variants: variants)
        result.authoredNames = authoredNames
        result.authoredParents = authoredParents
        return result
    }

    /// What would happen if this file took the place of its earlier import. Nil when the scene has none.
    func replacement(in scene: DocumentSnapshot, _ choice: SceneImportReplace = .init()) throws -> ImportReplacement? {
        guard !report.isBlocked, !isPartialPreview, !snapshot.isReadOnly else { return nil }
        // Historic imports without source notes can only be compared by
        // display name and materials. Neither identifies an authored USD prim.
        if authoredNames != nil, let file = snapshot.objects.values.lazy.compactMap(\.importSource?.file).first,
           ["usd", "usda", "usdc", "usdz"].contains((file as NSString).pathExtension.lowercased()),
           !scene.objectOrder.contains(where: { scene.objects[$0]?.importSource?.file.caseInsensitiveCompare(file) == .orderedSame }) {
            return nil
        }
        return try scene.replacingImport(with: snapshot, edited: choice.edited, addsNew: choice.addsNew, requiresUniquePaths: authoredNames != nil)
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
        if !newShapes.isEmpty {
            let shown = newShapes.prefix(4).map { "“\($0)”" }.joined(separator: ", ")
            result.append(.init(symbol: "face.smiling", text: (newShapes.count == 1 ? "New shape key: " : "New shape keys: ") + shown + (newShapes.count > 4 ? " and \(newShapes.count - 4) more" : "")))
        }
        for figure in figures { result += lines(figure) }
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

    /// How well the bones fit, and what becomes of the moves.
    private func lines(_ figure: Figure) -> [SceneImportSummary.Line] {
        guard figure.changesAnything || !figure.keptMoves.isEmpty else { return [] }
        func names(_ all: [String]) -> String {
            let shown = all.prefix(3).map { "“\($0)”" }
            return all.count > 3 ? shown.joined(separator: ", ") + " and \(all.count - 3) more" : shown.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        }
        let name = snapshot.objects[figure.id]?.name ?? "", all = figure.matched == figure.bones
        var bones = "“\(name)”: " + (all ? "all \(figure.bones) bones match" : "\(figure.matched) of \(figure.bones) bones match")
        if !figure.newBones.isEmpty { bones += ". New: " + names(figure.newBones) }
        if !figure.goneBones.isEmpty { bones += ". Not in the file, but kept: " + names(figure.goneBones) }
        var result = [SceneImportSummary.Line(symbol: "figure.walk", text: bones + ".")]
        if figure.hasNewRest { result.append(.init(symbol: "figure.arms.open", text: "Its proportions or its starting pose changed. Your own moves are fitted to it.")) }
        if !figure.refitted.isEmpty { result.append(.init(symbol: "tshirt", text: "Fitted to the new body: " + names(figure.refitted))) }
        if !figure.movedAlong.isEmpty { result.append(.init(symbol: "hand.raised", text: "Moved along with the bones, so look how it sits: " + names(figure.movedAlong))) }
        func moves(_ list: [String], _ one: String, _ many: String) -> String { (list.count == 1 ? "1 move " + one : "\(list.count) moves " + many) + ": " + names(list) }
        if !figure.updatedMoves.isEmpty { result.append(.init(symbol: "arrow.triangle.2.circlepath", text: moves(figure.updatedMoves, "follows the file", "follow the file"))) }
        if !figure.newMoves.isEmpty { result.append(.init(symbol: "plus.circle", text: "New " + (figure.newMoves.count == 1 ? "move: " : "moves: ") + names(figure.newMoves))) }
        if !figure.keptMoves.isEmpty { result.append(.init(symbol: "hand.raised", text: moves(figure.keptMoves, "changed here too and stays yours", "changed here too and stay yours"))) }
        if !figure.goneMoves.isEmpty { result.append(.init(symbol: "tray", text: "No longer in the file, but kept: " + names(figure.goneMoves))) }
        return result
    }

    /// What has to be answered first, for beside a button that waits for it.
    var request: String? {
        let names = edited.compactMap { snapshot.objects[$0]?.name }
        guard let first = names.first else { return nil }
        return names.count == 1 ? "Choose which “\(first)” stays." : "Choose which versions stay."
    }

    /// The question about shapes that were changed on both sides. Nil when there is none.
    var question: String? {
        let names = edited.compactMap { snapshot.objects[$0]?.name }
        guard let first = names.first else { return nil }
        return names.count == 1 ? "You changed “\(first)” here too." : "You changed “\(first)” and \(names.count - 1) more here too."
    }
}
