import CoreGraphics
import CoreText
import Foundation
import simd

// MARK: - CoreText 3D Extruded Typography Generator (V1.3)

public enum Text3DGenerator {
    /// Generates an extruded, optionally beveled 3D typography mesh from a string using Apple CoreText.
    ///
    /// - Parameters:
    ///   - id: Unique identifier for the resulting `MeshHandle`.
    ///   - text: Text to convert to 3D geometry (supports multi-line strings separated by `\n`).
    ///   - fontName: PostScript or display font name (defaults to `"Helvetica Neue Bold"`).
    ///   - heightMeters: Desired overall height of the text geometry in meters.
    ///   - depth: Extrusion depth along the Z axis in meters.
    ///   - bevelSize: Optional front/back edge bevel size in meters (`0` for sharp edges).
    ///   - flatness: Adaptive Bezier curve flattening tolerance in 100pt font units (smaller = smoother).
    public static func generateMesh(
        id: MeshID = MeshID(),
        text: String,
        fontName: String = "Helvetica Neue Bold",
        heightMeters: Double = 1.0,
        depth: Double = 0.2,
        bevelSize: Double = 0.02,
        flatness: CGFloat = 0.45
    ) -> Result<MeshHandle, PolyCoreError> {
        guard depth.isFinite && depth > 1e-5 else {
            return .failure(.invalidOperation("3D text depth must be finite and greater than 1e-5 m."))
        }
        guard bevelSize.isFinite && bevelSize >= 0.0 else {
            return .failure(.invalidOperation("3D text bevelSize must be finite and non-negative."))
        }

        switch extractPolygons(
            text: text,
            fontName: fontName,
            heightMeters: heightMeters,
            flatness: flatness
        ) {
        case .success(let polygons):
            return MeshHandle.extrude2DPolygons(
                id: id,
                polygons: polygons,
                depth: depth,
                bevelSize: bevelSize
            )
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Extracts normalized 2D glyph polygon contours (in meters, centered horizontally at X=0 with bottom at Y=0).
    public static func extractPolygons(
        text: String,
        fontName: String = "Helvetica Neue Bold",
        heightMeters: Double = 1.0,
        flatness: CGFloat = 0.45
    ) -> Result<[[SIMD2<Float>]], PolyCoreError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.invalidOperation("3D text string cannot be empty."))
        }
        guard heightMeters.isFinite && heightMeters > 1e-4 else {
            return .failure(.invalidOperation("3D text heightMeters must be finite and greater than 1e-4 m."))
        }

        let refPointSize: CGFloat = 100.0
        let safeFlatness = max(CGFloat(0.05), min(CGFloat(5.0), flatness))
        let resolvedFontName = fontName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Helvetica Neue Bold"
            : fontName
        let ctFont = CTFontCreateWithName(resolvedFontName as CFString, refPointSize, nil)

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let lineAdvance = CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont) + max(CTFontGetLeading(ctFont), refPointSize * 0.2)

        var rawContours: [[SIMD2<Double>]] = []

        for (lineIndex, lineText) in lines.enumerated() {
            guard !lineText.isEmpty else { continue }
            let yOffset = -Double(lineIndex) * Double(lineAdvance)

            let attrKey = NSAttributedString.Key(kCTFontAttributeName as String)
            let attrString = NSAttributedString(string: lineText, attributes: [attrKey: ctFont])
            let ctLine = CTLineCreateWithAttributedString(attrString as CFAttributedString)

            let runs = CTLineGetGlyphRuns(ctLine)
            let runCount = CFArrayGetCount(runs)
            let fontKeyPtr = Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()

            for rIdx in 0..<runCount {
                guard let rawRun = CFArrayGetValueAtIndex(runs, rIdx) else { continue }
                let run = unsafeBitCast(rawRun, to: CTRun.self)
                let glyphCount = CTRunGetGlyphCount(run)
                guard glyphCount > 0 else { continue }

                let runAttrs = CTRunGetAttributes(run)
                let runFont: CTFont
                if let rawFont = CFDictionaryGetValue(runAttrs, fontKeyPtr) {
                    runFont = unsafeBitCast(rawFont, to: CTFont.self)
                } else {
                    runFont = ctFont
                }

                var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
                var positions = [CGPoint](repeating: .zero, count: glyphCount)
                let range = CFRange(location: 0, length: glyphCount)
                CTRunGetGlyphs(run, range, &glyphs)
                CTRunGetPositions(run, range, &positions)

                for gIdx in 0..<glyphCount {
                    let offset = SIMD2<Double>(Double(positions[gIdx].x), Double(positions[gIdx].y) + yOffset)
                    let glyphContours = CTFontCreatePathForGlyph(runFont, glyphs[gIdx], nil).map {
                        flattenCGPath($0, offset: offset, flatness: Double(safeFlatness))
                    } ?? []
                    if glyphContours.isEmpty {
                        // CoreText indexes the original line in UTF-16. A fallback run
                        // can contain a visible bitmap glyph even among outlined text.
                        var index = kCFNotFound
                        CTRunGetStringIndices(run, CFRange(location: gIdx, length: 1), &index)
                        guard index >= 0, index < lineText.utf16.count,
                              let start = String.Index(utf16Offset: index, in: lineText).samePosition(in: lineText.unicodeScalars) else {
                            return .failure(.invalidOperation("3D text has a glyph without an outline on line \(lineIndex + 1)."))
                        }
                        let properties = lineText.unicodeScalars[start].properties
                        if properties.isWhitespace || properties.isDefaultIgnorableCodePoint ||
                            properties.generalCategory == .control || properties.generalCategory == .format {
                            continue
                        }
                        let line = lineText as NSString
                        let symbol = line.substring(with: line.rangeOfComposedCharacterSequence(at: index))
                        let font = CTFontCopyPostScriptName(runFont) as String
                        return .failure(.invalidOperation(
                            "“\(font)” has no outline for “\(symbol)” on line \(lineIndex + 1). Choose another font or replace this character."
                        ))
                    }
                    rawContours.append(contentsOf: glyphContours)
                }
            }
        }

        guard !rawContours.isEmpty else {
            return .failure(.invalidOperation("No printable glyph outlines were found for '\(trimmed)'."))
        }

        // Compute bounding box across all sampled contours
        var minX = Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude
        for contour in rawContours {
            for p in contour {
                minX = min(minX, p.x)
                minY = min(minY, p.y)
                maxX = max(maxX, p.x)
                maxY = max(maxY, p.y)
            }
        }

        let rawHeight = max(maxY - minY, 1e-4)
        let scale = heightMeters / rawHeight
        let centerX = (minX + maxX) * 0.5
        let baseY = minY
        let minEdgeSq = 1e-10

        var normalized: [[SIMD2<Float>]] = []
        normalized.reserveCapacity(rawContours.count)

        for contour in rawContours {
            var cleaned: [SIMD2<Float>] = []
            cleaned.reserveCapacity(contour.count)
            for p in contour {
                let np = SIMD2<Float>(
                    Float((p.x - centerX) * scale),
                    Float((p.y - baseY) * scale)
                )
                if let prev = cleaned.last {
                    let dx = Double(np.x - prev.x)
                    let dy = Double(np.y - prev.y)
                    if dx * dx + dy * dy < minEdgeSq { continue }
                }
                cleaned.append(np)
            }
            if cleaned.count >= 2, let first = cleaned.first, let last = cleaned.last {
                let dx = Double(last.x - first.x)
                let dy = Double(last.y - first.y)
                if dx * dx + dy * dy < minEdgeSq {
                    cleaned.removeLast()
                }
            }
            if cleaned.count >= 3 {
                normalized.append(cleaned)
            }
        }

        guard !normalized.isEmpty else {
            return .failure(.invalidOperation("Normalized glyph contours are degenerate."))
        }
        return .success(normalized)
    }

    // MARK: - Adaptive Bezier Path Flattening

    private static func flattenCGPath(
        _ path: CGPath,
        offset: SIMD2<Double>,
        flatness: Double
    ) -> [[SIMD2<Double>]] {
        var contours: [[SIMD2<Double>]] = []
        var current: [SIMD2<Double>] = []
        var lastPoint = SIMD2<Double>.zero
        var startPoint = SIMD2<Double>.zero

        func appendPoint(_ pt: SIMD2<Double>) {
            if let prev = current.last {
                let d = pt - prev
                if simd_length_squared(d) < 1e-8 { return }
            }
            current.append(pt)
        }

        func finishCurrentContour() {
            if current.count >= 2, let first = current.first, let last = current.last {
                if simd_length_squared(last - first) < 1e-8 {
                    current.removeLast()
                }
            }
            if current.count >= 3 {
                contours.append(current)
            }
            current.removeAll(keepingCapacity: true)
        }

        path.applyWithBlock { elementPtr in
            let element = elementPtr.pointee
            switch element.type {
            case .moveToPoint:
                finishCurrentContour()
                let p = SIMD2<Double>(Double(element.points[0].x), Double(element.points[0].y)) + offset
                startPoint = p
                lastPoint = p
                current = [p]

            case .addLineToPoint:
                let p = SIMD2<Double>(Double(element.points[0].x), Double(element.points[0].y)) + offset
                appendPoint(p)
                lastPoint = p

            case .addQuadCurveToPoint:
                let c = SIMD2<Double>(Double(element.points[0].x), Double(element.points[0].y)) + offset
                let end = SIMD2<Double>(Double(element.points[1].x), Double(element.points[1].y)) + offset
                flattenQuadBezier(p0: lastPoint, p1: c, p2: end, flatness: flatness, depth: 0, append: appendPoint)
                lastPoint = end

            case .addCurveToPoint:
                let c1 = SIMD2<Double>(Double(element.points[0].x), Double(element.points[0].y)) + offset
                let c2 = SIMD2<Double>(Double(element.points[1].x), Double(element.points[1].y)) + offset
                let end = SIMD2<Double>(Double(element.points[2].x), Double(element.points[2].y)) + offset
                flattenCubicBezier(p0: lastPoint, p1: c1, p2: c2, p3: end, flatness: flatness, depth: 0, append: appendPoint)
                lastPoint = end

            case .closeSubpath:
                if simd_length_squared(lastPoint - startPoint) > 1e-8 {
                    appendPoint(startPoint)
                }
                finishCurrentContour()
                lastPoint = startPoint

            @unknown default:
                break
            }
        }

        finishCurrentContour()
        return contours
    }

    private static func flattenQuadBezier(
        p0: SIMD2<Double>,
        p1: SIMD2<Double>,
        p2: SIMD2<Double>,
        flatness: Double,
        depth: Int,
        append: (SIMD2<Double>) -> Void
    ) {
        let midChord = (p0 + p2) * 0.5
        let err = simd_length(p1 - midChord)
        if err <= flatness || depth >= 6 {
            append(p2)
            return
        }
        let p01 = (p0 + p1) * 0.5
        let p12 = (p1 + p2) * 0.5
        let p012 = (p01 + p12) * 0.5
        flattenQuadBezier(p0: p0, p1: p01, p2: p012, flatness: flatness, depth: depth + 1, append: append)
        flattenQuadBezier(p0: p012, p1: p12, p2: p2, flatness: flatness, depth: depth + 1, append: append)
    }

    private static func flattenCubicBezier(
        p0: SIMD2<Double>,
        p1: SIMD2<Double>,
        p2: SIMD2<Double>,
        p3: SIMD2<Double>,
        flatness: Double,
        depth: Int,
        append: (SIMD2<Double>) -> Void
    ) {
        let err = max(pointToSegmentDistance(p1, a: p0, b: p3), pointToSegmentDistance(p2, a: p0, b: p3))
        if err <= flatness || depth >= 6 {
            append(p3)
            return
        }
        let p01 = (p0 + p1) * 0.5
        let p12 = (p1 + p2) * 0.5
        let p23 = (p2 + p3) * 0.5
        let p012 = (p01 + p12) * 0.5
        let p123 = (p12 + p23) * 0.5
        let p0123 = (p012 + p123) * 0.5
        flattenCubicBezier(p0: p0, p1: p01, p2: p012, p3: p0123, flatness: flatness, depth: depth + 1, append: append)
        flattenCubicBezier(p0: p0123, p1: p123, p2: p23, p3: p3, flatness: flatness, depth: depth + 1, append: append)
    }

    private static func pointToSegmentDistance(_ p: SIMD2<Double>, a: SIMD2<Double>, b: SIMD2<Double>) -> Double {
        let ab = b - a
        let lenSq = simd_length_squared(ab)
        if lenSq < 1e-12 {
            return simd_length(p - a)
        }
        let t = min(1.0, max(0.0, simd_dot(p - a, ab) / lenSq))
        let proj = a + ab * t
        return simd_length(p - proj)
    }
}
