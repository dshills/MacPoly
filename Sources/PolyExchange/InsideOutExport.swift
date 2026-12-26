import PolyCore

extension ExchangeConversionReport {
    /// Names parts whose faces look inward. Games and most other programs do not draw such faces.
    func notingInsideOutParts(in snapshot: DocumentSnapshot, selection: Set<ObjectID>?, expands: Bool) -> Self {
        guard !isBlocked else { return self }
        let scope = selection.map { snapshot.exportScope($0, expands: expands) }
        let ids = snapshot.objectOrder.filter { scope?.contains($0) ?? snapshot.effectiveRenderVisible(objectID: $0) }
        let found = InsideOutCheck.findings(for: ids + ids.flatMap { InsideOutCheck.levels(of: $0, in: snapshot) }.filter { !ids.contains($0) }, in: snapshot)
        guard !found.isEmpty else { return self }
        var result = self
        result.warnings += found.map(\.diagnostic)
        return result
    }
}
