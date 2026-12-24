import CoreText
import Foundation
import simd

/// Retains typography and its optional local path independently of the derived
/// solid, so opening a document never requires fonts to reproduce its mesh.
public struct TextSource: Codable, Sendable, Hashable {
    public enum Alignment: String, Codable, CaseIterable, Sendable { case start, center, end }

    public var text: String
    public var fontName: String
    public var heightMeters: Double
    public var depth: Double
    public var bevelSize: Double
    public var baseline: CurveSource?
    /// The curve that `baseline` is a copy of. The copy follows it after every command.
    public var baselineLink: MeshID?
    public var alignment: Alignment
    public var offsetMeters: Double

    public init(text: String, fontName: String = "Helvetica Neue Bold", heightMeters: Double = 1,
                depth: Double = 0.2, bevelSize: Double = 0.02, baseline: CurveSource? = nil,
                alignment: Alignment = .center, offsetMeters: Double = 0, baselineLink: MeshID? = nil) {
        self.text = text
        self.fontName = fontName
        self.heightMeters = heightMeters
        self.depth = depth
        self.bevelSize = bevelSize
        self.baseline = baseline
        self.baselineLink = baselineLink
        self.alignment = alignment
        self.offsetMeters = offsetMeters
    }

    public func validate() throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 4096,
              !fontName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, fontName.utf8.count <= 512,
              heightMeters.isFinite, heightMeters > 1e-4, depth.isFinite, depth > 1e-5,
              bevelSize.isFinite, bevelSize >= 0, offsetMeters.isFinite else {
            throw PolyCoreError.invalidOperation("Check the text, font, height, depth, bevel and baseline offset.")
        }
        guard baselineLink == nil || baseline != nil else {
            throw PolyCoreError.invalidOperation("Linked text needs a copy of the curve it follows.")
        }
        try baseline?.validate()
    }

    public var fontDiagnostic: DiagnosticItem? {
        let resolved = CTFontCreateWithName(fontName as CFString, 100, nil)
        let actual = CTFontCopyPostScriptName(resolved) as String
        let names = [actual, CTFontCopyFullName(resolved) as String, CTFontCopyFamilyName(resolved) as String]
        func key(_ name: String) -> String { name.lowercased().filter { $0.isLetter || $0.isNumber } }
        guard !names.contains(where: { key($0) == key(fontName) }) else { return nil }
        return DiagnosticItem(code: "GEOMETRY_FONT_SUBSTITUTION", severity: .warning,
            message: "Font “\(fontName)” is unavailable. Editing the text will use “\(actual)”.",
            suggestedAction: "Install the requested font or choose an available font before editing.")
    }

    public func generateMesh(id: MeshID = MeshID()) throws -> MeshHandle {
        try validate()
        let flat = try Text3DGenerator.generateMesh(id: id, text: text, fontName: fontName,
            heightMeters: heightMeters, depth: depth, bevelSize: bevelSize).get()
        guard let baseline else { return flat }
        let path = try baseline.frames()
        let length = path[path.count - 1].distance
        let points = flat.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
        guard let left = points.map(\.x).min(), let right = points.map(\.x).max(), right - left < length else {
            throw PolyCoreError.invalidOperation("The text is wider than its path. Reduce the text height or extend the curve.")
        }
        let anchor: Double
        switch alignment {
        case .start: anchor = -left
        case .center: anchor = (length - left - right) / 2
        case .end: anchor = length - right
        }
        let offset = anchor + offsetMeters
        if !baseline.closed && (left + offset < -1e-9 || right + offset > length + 1e-9) {
            throw PolyCoreError.invalidOperation("The label extends past the end of its open path.")
        }

        // Move each connected solid rigidly, including its counter walls. This
        // preserves the holes and thickness of O, B, etc. across curved spans.
        var parent = Array(points.indices)
        var rank = Array(repeating: 0, count: points.count)
        func root(_ i: Int) -> Int {
            var j = i
            while parent[j] != j { j = parent[j] }
            return j
        }
        let indices = Dictionary(uniqueKeysWithValues: flat.vertices.enumerated().map { ($1.id, $0) })
        for edge in flat.edges {
            guard let u = indices[edge.v0], let v = indices[edge.v1] else {
                throw PolyCoreError.invalidOperation("Missing glyph edge endpoint.")
            }
            let a = root(u), b = root(v)
            if a == b { continue }
            if rank[a] < rank[b] { parent[a] = b } else {
                parent[b] = a
                if rank[a] == rank[b] { rank[a] += 1 }
            }
        }
        var ranges: [Int: ClosedRange<Double>] = [:]
        for (i, p) in points.enumerated() {
            let key = root(i)
            let range = ranges[key] ?? p.x...p.x
            ranges[key] = min(range.lowerBound, p.x)...max(range.upperBound, p.x)
        }
        var placed = points
        for (i, p) in points.enumerated() {
            guard let range = ranges[root(i)] else { throw PolyCoreError.invalidOperation("Missing glyph bounds.") }
            let center = (range.lowerBound + range.upperBound) / 2
            var target = center + offset
            if baseline.closed {
                target = target.truncatingRemainder(dividingBy: length)
                if target < 0 { target += length }
            }
            var lo = 0, hi = path.count - 1
            while hi > lo + 1 {
                let mid = (hi + lo) / 2
                if path[mid].distance < target { lo = mid } else { hi = mid }
            }
            let a = path[lo], b = path[hi]
            let fraction = (target - a.distance) / (b.distance - a.distance)
            func mix(_ x: SIMD3<Double>, _ y: SIMD3<Double>) -> SIMD3<Double> { x + (y - x) * fraction }
            let tangent = simd_normalize(mix(a.tangent, b.tangent))
            let z = simd_normalize(simd_cross(tangent, mix(a.normal, b.normal)))
            let y = simd_cross(z, tangent)
            let base = mix(a.position, b.position)
            placed[i] = base + tangent * (p.x - center) + y * p.y + z * p.z
        }
        return try flat.rebuildingWithPositions(placed).get()
    }
}
