import CoreGraphics
import Foundation
import ImageIO
import simd

/// Which way green points in a relief picture, also called a normal map.
///
/// MacPoly reads green as pointing down the image. glTF, USD and most downloads point it up.
/// Read the wrong way, light from above falls on a bump as if it came from below, so bumps look like dents.
public enum ReliefDirection: String, Sendable, Codable, CaseIterable {
    case down, up

    /// The direction that the picture itself shows, or nil when it does not say.
    ///
    /// The slopes belong to one surface, so going right and then down climbs as much as going down and then right.
    /// That holds only when green is read the right way. Flat pictures and straight grooves fit both ways.
    public static func shown(by rgba: [UInt8], width: Int, height: Int) -> Self? {
        guard width > 4, height > 4, rgba.count == width * height * 4 else { return nil }
        // Slopes of the surface along the picture. Steep places are cut off, because there a rounded blue says little.
        var slopes = [SIMD2<Float>](unsafeUninitializedCapacity: width * height) { out, count in
            rgba.withUnsafeBufferPointer { p in
                for i in 0..<width * height {
                    (out.baseAddress! + i).initialize(to: SIMD2(Float(p[i * 4]) - 127.5, Float(p[i * 4 + 1]) - 127.5) / max(20, Float(p[i * 4 + 2]) - 127.5))
                }
            }
            count = width * height
        }
        // The noise of a JPEG hides faint relief. Averaging four places at a time removes the noise first.
        var w = width, h = height, best: (down: Double, up: Double)?
        while w > 16, h > 16 {
            if let found = mismatch(slopes, w, h), best.map({ min(found.down, found.up) / max(found.down, found.up) < min($0.down, $0.up) / max($0.down, $0.up) }) ?? true { best = found }
            slopes = halved(slopes, w, h)
            (w, h) = (w / 2, h / 2)
        }
        guard let best else { return nil }
        return best.down < best.up * 0.7 ? .down : best.up < best.down * 0.7 ? .up : nil
    }

    /// How badly the slopes fit together with green pointing down and up. Nothing when there is hardly any relief.
    private static func mismatch(_ slopes: [SIMD2<Float>], _ width: Int, _ height: Int) -> (down: Double, up: Double)? {
        // About a quarter of a million places are plenty.
        let step = max(1, Int((Double(width * height) / 262_144).squareRoot()))
        return slopes.withUnsafeBufferPointer { p in
            var down = 0.0, up = 0.0, count = 0
            for y in stride(from: 1, to: height - 1, by: step) {
                for x in stride(from: 1, to: width - 1, by: step) {
                    let i = y * width + x, across = p[i + 1].y - p[i - 1].y, along = p[i + width].x - p[i - width].x
                    // One hard edge must not outvote a whole surface.
                    down += Double(min(1, abs(along - across)))
                    up += Double(min(1, abs(along + across)))
                    count += 1
                }
            }
            return count > 64 && max(down, up) > Double(count) * 0.003 ? (down, up) : nil
        }
    }

    private static func halved(_ v: [SIMD2<Float>], _ width: Int, _ height: Int) -> [SIMD2<Float>] {
        let w = width / 2, h = height / 2
        return v.withUnsafeBufferPointer { p in
            [SIMD2<Float>](unsafeUninitializedCapacity: w * h) { out, count in
                for y in 0..<h {
                    for x in 0..<w {
                        let i = y * 2 * width + x * 2
                        (out.baseAddress! + y * w + x).initialize(to: (p[i] + p[i + 1] + p[i + width] + p[i + width + 1]) / 4)
                    }
                }
                count = w * h
            }
        }
    }

    public static func shown(by image: ImageResource) -> Self? {
        guard image.format != .hdr, !image.isMissingOrCorrupt, let found = ColorService.decodeRGBA8(data: image.encodedBytes, isSRGB: false) else { return nil }
        return shown(by: found.bytes, width: found.width, height: found.height)
    }
}

extension ImageResource {
    /// The same relief with green pointing the other way, as a PNG, because saving a JPEG again would roughen it.
    /// Pictures with 16 bits keep them, so that gentle slopes do not turn into steps.
    public func turningRelief() throws -> ImageResource {
        let unreadable = PolyCoreError.invalidOperation("Relink or replace the relief picture ‘\(name)’. It cannot be read.")
        guard format != .hdr, !isMissingOrCorrupt else { throw unreadable }
        if let fine = try turningFineRelief() { return fine }
        guard let found = ColorService.decodeRGBA8(data: encodedBytes, isSRGB: false) else { throw unreadable }
        var pixels = found.bytes
        pixels.withUnsafeMutableBufferPointer { p in
            for i in stride(from: 1, to: p.count, by: 4) { p[i] = 255 - p[i] }
        }
        // Only green changes. With the same color profile and alpha channel, MacPoly's own pictures are the same files again after two turns.
        let source = CGImageSourceCreateWithData(encodedBytes as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        let hasAlpha = source.map { ![.none, .noneSkipLast, .noneSkipFirst].contains($0.alphaInfo) } ?? true
        let png = try MeshHandle.encodeRGBA8ToPNG(rgba8: Data(pixels), width: found.width, height: found.height,
                                                  isSRGB: source?.colorSpace?.name == CGColorSpace.sRGB, preserveAlpha: hasAlpha).get()
        return ImageResource(name: name, format: .png, width: found.width, height: found.height, encodedBytes: png)
    }

    /// Nil for pictures with 8 bits.
    private func turningFineRelief() throws -> ImageResource? {
        guard let source = CGImageSourceCreateWithData(encodedBytes as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.bitsPerComponent == 16, image.colorSpace?.model == .rgb, image.width <= 8192, image.height <= 8192,
              let raw = image.copy(colorSpace: CGColorSpaceCreateDeviceRGB()) else { return nil }
        let isClear = ![.none, .noneSkipLast, .noneSkipFirst].contains(image.alphaInfo), width = image.width, height = image.height
        let info = CGBitmapInfo(rawValue: (isClear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        var pixels = [UInt16](repeating: .max, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 16, bytesPerRow: width * 8,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue) else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            context.draw(raw, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        pixels.withUnsafeMutableBufferPointer { p in
            // Colors are stored times their opacity here, so full green is as large as the opacity.
            for i in stride(from: 0, to: p.count, by: 4) { p[i + 1] = (isClear ? max(p[i + 3], p[i + 1]) : .max) - p[i + 1] }
        }
        let bytes = pixels.withUnsafeBytes { Data($0) }, out = NSMutableData()
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB), let provider = CGDataProvider(data: bytes as CFData),
              let turned = CGImage(width: width, height: height, bitsPerComponent: 16, bitsPerPixel: 64, bytesPerRow: width * 8, space: space, bitmapInfo: info,
                                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let writer = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(writer, turned, nil)
        guard CGImageDestinationFinalize(writer) else { throw PolyCoreError.invalidOperation("The relief picture ‘\(name)’ could not be saved.") }
        return ImageResource(name: name, format: .png, width: width, height: height, encodedBytes: out as Data)
    }
}

extension DocumentSnapshot {
    /// Whether the relief of a material is an ordinary picture. Paint layers and nodes make theirs themselves, always the right way round.
    public func hasOwnRelief(_ material: MaterialResource) -> Bool {
        material.normalTexture != nil && material.shaderGraph == nil && paintStacks[material.id] == nil
    }

    /// The relief pictures of a material that show green pointing up, which MacPoly reads as dents.
    public func reliefInsideOut(_ material: MaterialResource) -> Bool {
        guard hasOwnRelief(material), let image = material.normalTexture.flatMap({ images[$0.imageID] }) else { return false }
        return ReliefDirection.shown(by: image) == .up
    }

    /// Turns the relief of a material around, for every material that uses the same picture as relief.
    /// Where a picture also serves as something else, that use keeps the original.
    public func turningRelief(of id: MaterialID) throws -> DocumentCommand {
        guard let material = materials[id] else { throw PolyCoreError.invalidOperation("The material no longer exists.") }
        guard hasOwnRelief(material), let binding = material.normalTexture else {
            throw PolyCoreError.invalidOperation(material.normalTexture == nil ? "‘\(material.name)’ has no bumps to turn around."
                : "Paint layers or nodes make the bumps of ‘\(material.name)’, so there is no picture to turn around.")
        }
        let pictures = Set([binding.imageID] + (binding.udimTiles.map { Array($0.values) } ?? []))
        func uses(_ m: MaterialResource) -> Set<ImageID> { Set(m.normalTexture.map { [$0.imageID] + ($0.udimTiles.map { Array($0.values) } ?? []) } ?? []) }
        let owners = materials.values.filter { hasOwnRelief($0) && !uses($0).isDisjoint(with: pictures) }.sorted { $0.id < $1.id }
        var others = self
        for owner in owners { others.materials[owner.id]?.normalTexture = nil }
        let kept = others.referencedImages().union(paintStacks.values.flatMap { $0.original.bindings.map(\.imageID) })
        var commands = [DocumentCommand](), replaced = [ImageID: ImageID]()
        for picture in pictures.sorted() {
            guard let image = images[picture] else { throw PolyCoreError.imageNotFound(picture) }
            let turned = try image.turningRelief()
            if kept.contains(picture) {
                commands.append(.addImage(image: turned))
                replaced[picture] = turned.id
            } else {
                commands.append(.relinkImage(imageID: picture, newImage: turned))
            }
        }
        if !replaced.isEmpty {
            for var owner in owners {
                guard var binding = owner.normalTexture else { continue }
                binding.imageID = replaced[binding.imageID] ?? binding.imageID
                binding.udimTiles = binding.udimTiles?.mapValues { replaced[$0] ?? $0 }
                owner.normalTexture = binding
                commands.append(.updateMaterial(material: owner))
            }
        }
        return .batch(commands: commands, label: "Turn Bumps Around")
    }
}
