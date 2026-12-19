import CoreGraphics
import Foundation
import ImageIO
import simd
import PolyGeometry

// MARK: - 3D Texture Painting Engine (V1.3)

public struct PaintBrushSettings: Sendable, Equatable, Codable {
    /// Brush RGBA color in sRGB `[0, 1]` space.
    public var color: SIMD4<Float>
    /// Brush dab radius in texture pixels.
    public var radiusPixels: Float
    /// Opacity / flow strength in `[0, 1]`.
    public var strength: Float
    /// Falloff hardness in `[0, 1]` (`1` = sharp circle, `0` = soft radial falloff).
    public var hardness: Float
    /// When true, paints the canvas background/base color instead of `color`.
    public var erase: Bool

    public init(
        color: SIMD4<Float> = SIMD4<Float>(0.90, 0.22, 0.16, 1.0),
        radiusPixels: Float = 18.0,
        strength: Float = 0.85,
        hardness: Float = 0.65,
        erase: Bool = false
    ) {
        self.color = color
        self.radiusPixels = radiusPixels
        self.strength = strength
        self.hardness = hardness
        self.erase = erase
    }
}

public struct TexturePaintHit: Sendable, Equatable {
    public let rayHit: MeshRayHit
    public let uv: SIMD2<Float>

    public init(rayHit: MeshRayHit, uv: SIMD2<Float>) {
        self.rayHit = rayHit
        self.uv = uv
    }
}

/// CPU RGBA8 texture canvas that paints soft radial brushstrokes directly from 3D mesh raycasts
/// via barycentric UV interpolation, performs UV-seam edge bleed, and encodes back to PNG for a single undoable commit.
public struct TexturePaintCanvas: Sendable {
    public let width: Int
    public let height: Int
    /// Tightly packed 8-bit straight-alpha RGBA bytes (`width * height * 4`, top-left origin matching Metal/UV V=0).
    public private(set) var rgba8: [UInt8]
    /// Erase fill color in sRGB `[0, 1]`.
    public var eraseColor: SIMD4<Float>

    /// Creates a blank RGBA8 texture canvas filled with `fillColor` (sRGB `[0, 1]`).
    public init(
        width: Int = 1024,
        height: Int = 1024,
        fillColor: SIMD4<Float> = SIMD4<Float>(0.78, 0.78, 0.78, 1.0)
    ) {
        let safeW = max(16, min(4096, width))
        let safeH = max(16, min(4096, height))
        self.width = safeW
        self.height = safeH
        self.eraseColor = fillColor

        let r = Self.floatToByte(fillColor.x)
        let g = Self.floatToByte(fillColor.y)
        let b = Self.floatToByte(fillColor.z)
        let a = Self.floatToByte(fillColor.w)

        var buf = [UInt8](repeating: 0, count: safeW * safeH * 4)
        for i in stride(from: 0, to: buf.count, by: 4) {
            buf[i] = r
            buf[i + 1] = g
            buf[i + 2] = b
            buf[i + 3] = a
        }
        self.rgba8 = buf
    }

    /// Decodes an existing `ImageResource` (PNG/JPEG) into an editable RGBA8 paint canvas.
    public init(decoding imageResource: ImageResource, eraseColor: SIMD4<Float> = SIMD4<Float>(0.78, 0.78, 0.78, 1.0)) throws {
        guard !imageResource.isMissingOrCorrupt, !imageResource.encodedBytes.isEmpty else {
            throw PolyCoreError.invalidOperation("Cannot decode missing or empty image resource '\(imageResource.name)'.")
        }
        guard let source = CGImageSourceCreateWithData(imageResource.encodedBytes as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PolyCoreError.invalidOperation("Failed to decode image '\(imageResource.name)' for texture painting.")
        }

        let w = cgImage.width
        let h = cgImage.height
        guard w > 0 && h > 0 else {
            throw PolyCoreError.invalidOperation("Decoded image '\(imageResource.name)' has zero dimensions.")
        }
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw PolyCoreError.invalidOperation("Failed to create sRGB color space.")
        }

        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let bytesPerRow = w * 4
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

        let drawn: Bool = pixels.withUnsafeMutableBytes { rawBuf in
            guard let ptr = rawBuf.baseAddress,
                  let ctx = CGContext(
                      data: ptr,
                      width: w,
                      height: h,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: srgb,
                      bitmapInfo: bitmapInfo.rawValue
                  ) else {
                return false
            }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else {
            throw PolyCoreError.invalidOperation("Failed to rasterize image '\(imageResource.name)' into RGBA8 canvas.")
        }

        // Convert premultiplied alpha back to straight alpha
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let a = pixels[i + 3]
            if a > 0 && a < 255 {
                let scale = 255.0 / Double(a)
                pixels[i] = UInt8(min(255, Int((Double(pixels[i]) * scale).rounded())))
                pixels[i + 1] = UInt8(min(255, Int((Double(pixels[i + 1]) * scale).rounded())))
                pixels[i + 2] = UInt8(min(255, Int((Double(pixels[i + 2]) * scale).rounded())))
            }
        }

        self.width = w
        self.height = h
        self.rgba8 = pixels
        self.eraseColor = eraseColor
    }

    // MARK: - Raycast & Barycentric UV Interpolation

    /// Raycasts `mesh` in object-local space and computes exact barycentric UV coordinates on the hit triangle.
    public static func raycastUV(
        mesh: MeshHandle,
        localOrigin: SIMD3<Double>,
        localDirection: SIMD3<Double>
    ) -> TexturePaintHit? {
        guard let hit = mesh.raycast(origin: localOrigin, direction: localDirection),
              let uv = interpolateUV(mesh: mesh, hit: hit) else {
            return nil
        }
        return TexturePaintHit(rayHit: hit, uv: uv)
    }

    /// Computes exact barycentric UV coordinates at `hit.point` on `hit.faceID`.
    public static func interpolateUV(mesh: MeshHandle, hit: MeshRayHit) -> SIMD2<Float>? {
        guard let face = mesh.findFace(id: hit.faceID) else { return nil }
        let start = Int(face.cornerStart)
        let count = Int(face.cornerCount)
        let corners = mesh.corners
        guard count >= 3, start >= 0, start + count <= corners.count else { return nil }

        var positions: [SIMD3<Double>] = []
        var uvs: [SIMD2<Float>] = []
        positions.reserveCapacity(count)
        uvs.reserveCapacity(count)

        for i in 0..<count {
            let c = corners[start + i]
            guard let v = mesh.findVertex(id: c.vertexID) else { return nil }
            positions.append(SIMD3<Double>(pgVec3d: v.position))
            uvs.append(SIMD2<Float>(c.uv.x, c.uv.y))
        }

        // Evaluate all fan triangles (0, k, k+1) and pick the best enclosing triangle for hit.point
        var bestUV = uvs[0]
        var bestError = Double.greatestFiniteMagnitude

        for k in 1..<(count - 1) {
            let p0 = positions[0]
            let p1 = positions[k]
            let p2 = positions[k + 1]
            let v0 = p1 - p0
            let v1 = p2 - p0
            let v2 = hit.point - p0

            let d00 = simd_dot(v0, v0)
            let d01 = simd_dot(v0, v1)
            let d11 = simd_dot(v1, v1)
            let denom = d00 * d11 - d01 * d01
            guard abs(denom) > 1e-16 else { continue }

            let d20 = simd_dot(v2, v0)
            let d21 = simd_dot(v2, v1)
            let b1 = (d11 * d20 - d01 * d21) / denom
            let b2 = (d00 * d21 - d01 * d20) / denom
            let b0 = 1.0 - b1 - b2

            let outsidePenalty = max(0.0, -b0) + max(0.0, -b1) + max(0.0, -b2)
            let clamped0 = max(0.0, b0)
            let clamped1 = max(0.0, b1)
            let clamped2 = max(0.0, b2)
            let sum = clamped0 + clamped1 + clamped2
            let w0 = sum > 1e-12 ? clamped0 / sum : (1.0 / 3.0)
            let w1 = sum > 1e-12 ? clamped1 / sum : (1.0 / 3.0)
            let w2 = sum > 1e-12 ? clamped2 / sum : (1.0 / 3.0)

            let closestPt = p0 * w0 + p1 * w1 + p2 * w2
            let distErr = simd_distance(closestPt, hit.point)
            let totalErr = outsidePenalty * 10.0 + distErr

            if totalErr < bestError {
                bestError = totalErr
                bestUV = uvs[0] * Float(w0) + uvs[k] * Float(w1) + uvs[k + 1] * Float(w2)
            }
        }

        return bestUV
    }

    // MARK: - Brush Dab & Stroke Painting

    /// Paints a single soft radial brush dab at `uv` in `[0, 1]^2` (wrapped modulo 1).
    @discardableResult
    public mutating func paintDab(atUV uv: SIMD2<Float>, settings: PaintBrushSettings) -> Bool {
        let wrappedU = wrapUnit(uv.x)
        let wrappedV = wrapUnit(uv.y)
        let cx = wrappedU * Float(width - 1)
        let cy = wrappedV * Float(height - 1)

        let radius = max(1.0, settings.radiusPixels)
        let strength = min(1.0, max(0.0, settings.strength))
        let hardness = min(0.99, max(0.0, settings.hardness))
        guard strength > 1e-4 else { return false }

        let targetColor = settings.erase ? eraseColor : settings.color
        let srcAlphaBase = strength * min(1.0, max(0.0, targetColor.w))
        guard srcAlphaBase > 1e-4 else { return false }

        let minX = max(0, Int(floor(cx - radius)))
        let maxX = min(width - 1, Int(ceil(cx + radius)))
        let minY = max(0, Int(floor(cy - radius)))
        let maxY = min(height - 1, Int(ceil(cy + radius)))
        guard minX <= maxX && minY <= maxY else { return false }

        let innerRadius = radius * hardness
        let falloffSpan = max(1e-4, radius - innerRadius)
        let radiusSq = radius * radius

        var paintedAny = false
        for py in minY...maxY {
            let dy = Float(py) - cy
            let dySq = dy * dy
            let rowBase = py * width * 4
            for px in minX...maxX {
                let dx = Float(px) - cx
                let distSq = dx * dx + dySq
                if distSq > radiusSq { continue }

                let dist = sqrt(distSq)
                let falloff: Float
                if dist <= innerRadius {
                    falloff = 1.0
                } else {
                    let t = min(1.0, max(0.0, (dist - innerRadius) / falloffSpan))
                    // Smoothstep falloff: 1 - (3t^2 - 2t^3)
                    falloff = 1.0 - (t * t * (3.0 - 2.0 * t))
                }

                let alpha = srcAlphaBase * falloff
                if alpha <= 1e-4 { continue }

                let idx = rowBase + px * 4
                let dstR = Float(rgba8[idx]) / 255.0
                let dstG = Float(rgba8[idx + 1]) / 255.0
                let dstB = Float(rgba8[idx + 2]) / 255.0
                let dstA = Float(rgba8[idx + 3]) / 255.0

                let invA = 1.0 - alpha
                let outR = targetColor.x * alpha + dstR * invA
                let outG = targetColor.y * alpha + dstG * invA
                let outB = targetColor.z * alpha + dstB * invA
                let outA = min(1.0, alpha + dstA * invA)

                rgba8[idx] = Self.floatToByte(outR)
                rgba8[idx + 1] = Self.floatToByte(outG)
                rgba8[idx + 2] = Self.floatToByte(outB)
                rgba8[idx + 3] = Self.floatToByte(outA)
                paintedAny = true
            }
        }
        return paintedAny
    }

    /// Paints interpolated dabs along a UV stroke segment, automatically skipping jumps across UV island seams.
    @discardableResult
    public mutating func paintStrokeSegment(
        fromUV startUV: SIMD2<Float>,
        toUV endUV: SIMD2<Float>,
        settings: PaintBrushSettings
    ) -> Bool {
        let du = endUV.x - startUV.x
        let dv = endUV.y - startUV.y
        let uvDist = hypot(du, dv)
        // Large UV jump indicates crossing a UV seam: paint endpoints without streaking across unrelated islands
        if uvDist > 0.25 {
            return paintDab(atUV: endUV, settings: settings)
        }
        let pxDist = hypot(du * Float(width), dv * Float(height))
        let stepPx = max(1.0, settings.radiusPixels * 0.25)
        let steps = max(1, min(128, Int(ceil(pxDist / stepPx))))

        var modified = false
        for i in 1...steps {
            let t = Float(i) / Float(steps)
            let uv = startUV + (endUV - startUV) * t
            if paintDab(atUV: uv, settings: settings) {
                modified = true
            }
        }
        return modified
    }

    /// Raycasts `mesh` in local space and paints a dab or continuous segment from `previousUV`.
    @discardableResult
    public mutating func paintRay(
        mesh: MeshHandle,
        localOrigin: SIMD3<Double>,
        localDirection: SIMD3<Double>,
        settings: PaintBrushSettings,
        previousUV: SIMD2<Float>? = nil
    ) -> TexturePaintHit? {
        guard let hit = Self.raycastUV(mesh: mesh, localOrigin: localOrigin, localDirection: localDirection) else {
            return nil
        }
        if let prev = previousUV {
            _ = paintStrokeSegment(fromUV: prev, toUV: hit.uv, settings: settings)
        } else {
            _ = paintDab(atUV: hit.uv, settings: settings)
        }
        return hit
    }

    // MARK: - Fast UV-Seam Edge Bleed (Dilation Outside UV Islands)

    /// Dilates pixels along UV island boundaries outward by `marginPixels` to prevent mipmap seam artifacts.
    public mutating func applyUVSeamBleed(for mesh: MeshHandle, marginPixels: Int = 2) {
        let passes = max(0, min(16, marginPixels))
        guard passes > 0 else { return }

        // 1. Rasterize all UV triangles of `mesh` into a coverage mask
        var covered = [UInt8](repeating: 0, count: width * height)
        let corners = mesh.corners
        var anyCovered = false

        for face in mesh.faces {
            let start = Int(face.cornerStart)
            let count = Int(face.cornerCount)
            guard count >= 3, start >= 0, start + count <= corners.count else { continue }
            let uv0 = corners[start].uv
            for k in 1..<(count - 1) {
                let uv1 = corners[start + k].uv
                let uv2 = corners[start + k + 1].uv
                if rasterizeUVTriangle(
                    SIMD2<Float>(wrapUnit(uv0.x) * Float(width - 1), wrapUnit(uv0.y) * Float(height - 1)),
                    SIMD2<Float>(wrapUnit(uv1.x) * Float(width - 1), wrapUnit(uv1.y) * Float(height - 1)),
                    SIMD2<Float>(wrapUnit(uv2.x) * Float(width - 1), wrapUnit(uv2.y) * Float(height - 1)),
                    mask: &covered
                ) {
                    anyCovered = true
                }
            }
        }
        guard anyCovered else { return }

        // 2. Iteratively bleed boundary texels outward into uncovered gutter pixels
        var nextCovered = covered
        var nextRGBA = rgba8
        let offsets: [(Int, Int)] = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)]

        for _ in 0..<passes {
            var changed = false
            for y in 0..<height {
                let rowIdx = y * width
                for x in 0..<width {
                    let pIdx = rowIdx + x
                    if covered[pIdx] != 0 { continue }

                    var rSum = 0, gSum = 0, bSum = 0, aSum = 0, nCount = 0
                    for (ox, oy) in offsets {
                        let nx = x + ox
                        let ny = y + oy
                        if nx >= 0 && nx < width && ny >= 0 && ny < height {
                            let nIdx = ny * width + nx
                            if covered[nIdx] != 0 {
                                let base = nIdx * 4
                                rSum += Int(rgba8[base])
                                gSum += Int(rgba8[base + 1])
                                bSum += Int(rgba8[base + 2])
                                aSum += Int(rgba8[base + 3])
                                nCount += 1
                            }
                        }
                    }

                    if nCount > 0 {
                        let dst = pIdx * 4
                        nextRGBA[dst] = UInt8(rSum / nCount)
                        nextRGBA[dst + 1] = UInt8(gSum / nCount)
                        nextRGBA[dst + 2] = UInt8(bSum / nCount)
                        nextRGBA[dst + 3] = UInt8(aSum / nCount)
                        nextCovered[pIdx] = 1
                        changed = true
                    }
                }
            }
            if !changed { break }
            rgba8 = nextRGBA
            covered = nextCovered
        }
    }

    // MARK: - Pixel Inspection & PNG Encoding

    public func pixel(atUV uv: SIMD2<Float>) -> SIMD4<UInt8> {
        let px = min(width - 1, max(0, Int((wrapUnit(uv.x) * Float(width - 1)).rounded())))
        let py = min(height - 1, max(0, Int((wrapUnit(uv.y) * Float(height - 1)).rounded())))
        let idx = (py * width + px) * 4
        return SIMD4<UInt8>(rgba8[idx], rgba8[idx + 1], rgba8[idx + 2], rgba8[idx + 3])
    }

    public func encodePNG(isSRGB: Bool = true) -> Result<Data, PolyCoreError> {
        MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data(rgba8),
            width: width,
            height: height,
            isSRGB: isSRGB,
            preserveAlpha: true
        )
    }

    public func makeImageResource(
        id: ImageID = ImageID(),
        name: String = "Painted BaseColor.png",
        isSRGB: Bool = true
    ) -> Result<ImageResource, PolyCoreError> {
        switch encodePNG(isSRGB: isSRGB) {
        case .success(let pngData):
            return .success(ImageResource(
                id: id,
                name: name,
                format: .png,
                width: width,
                height: height,
                encodedBytes: pngData,
                isMissingOrCorrupt: false
            ))
        case .failure(let err):
            return .failure(err)
        }
    }

    // MARK: - Internal Helpers

    private func wrapUnit(_ value: Float) -> Float {
        if !value.isFinite { return 0.0 }
        if value >= 0.0 && value <= 1.0 { return value }
        let frac = value - floor(value)
        return min(1.0, max(0.0, frac))
    }

    private static func floatToByte(_ value: Float) -> UInt8 {
        let clamped = min(1.0, max(0.0, value.isFinite ? value : 0.0))
        return UInt8((clamped * 255.0).rounded())
    }

    private func rasterizeUVTriangle(
        _ p0: SIMD2<Float>,
        _ p1: SIMD2<Float>,
        _ p2: SIMD2<Float>,
        mask: inout [UInt8]
    ) -> Bool {
        let minX = max(0, Int(floor(min(p0.x, min(p1.x, p2.x)))))
        let maxX = min(width - 1, Int(ceil(max(p0.x, max(p1.x, p2.x)))))
        let minY = max(0, Int(floor(min(p0.y, min(p1.y, p2.y)))))
        let maxY = min(height - 1, Int(ceil(max(p0.y, max(p1.y, p2.y)))))
        guard minX <= maxX && minY <= maxY else { return false }

        let area = edgeFunction(p0, p1, p2)
        guard abs(area) > 1e-5 else { return false }
        let invArea = 1.0 / area
        var wrote = false

        for y in minY...maxY {
            let fy = Float(y) + 0.5
            let rowOffset = y * width
            for x in minX...maxX {
                let fx = Float(x) + 0.5
                let pt = SIMD2<Float>(fx, fy)
                let w0 = edgeFunction(p1, p2, pt) * invArea
                let w1 = edgeFunction(p2, p0, pt) * invArea
                let w2 = edgeFunction(p0, p1, pt) * invArea
                if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
                    mask[rowOffset + x] = 1
                    wrote = true
                }
            }
        }
        return wrote
    }

    private func edgeFunction(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> Float {
        (c.x - a.x) * (b.y - a.y) - (c.y - a.y) * (b.x - a.x)
    }
}
