import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import PolyCore
import simd

public enum SequenceMedia {
    /// Zero-based frame indices at an exact rational media rate.
    public static func frame(from url: URL, index: Int, rate: RationalRate) async throws -> LinearFilm {
        guard url.isFileURL, (0...100_000_000).contains(index) else {
            throw SequenceError("Choose a local source at a non-negative frame.")
        }
        let source = url.path.contains("{frame}") ? URL(fileURLWithPath:
            url.path.replacingOccurrences(of: "{frame}", with: String(format: "%04d", index))) : url
        guard FileManager.default.fileExists(atPath: source.path) else {
            throw SequenceError("Offline media. Reconnect \(source.lastPathComponent).")
        }
        switch source.pathExtension.lowercased() {
        case "mp4", "mov", "m4v", "avi":
            let pts = CMTime(value: Int64(index) * Int64(rate.denominator), timescale: Int32(rate.numerator))
            return try await CompositeIO.movieFrame(from: source, at: pts)
        case "mpdraw":
            let project = try DrawingProject.load(source)
            let frame = project.start + Int(rate.convert(Int64(index), to: project.rate))
            guard frame <= project.end else { throw SequenceError("Drawing ends before its strip.") }
            return try DrawingRenderer.render(project, frame: frame)
        default: return try CompositeIO.read(from: source)
        }
    }

    public static func pixels(_ film: LinearFilm) throws -> [SIMD4<Float>] {
        let prefix: String
        if film.channels["ViewLayer.Combined.R"] != nil { prefix = "ViewLayer.Combined." }
        else if film.channels["R"] != nil { prefix = "" }
        else if let name = film.channels.keys.sorted().first(where: { $0.hasSuffix(".Combined.R") }) {
            prefix = String(name.dropLast())
        } else { throw SequenceError("Missing RGB or Combined image pass.") }
        guard (1...16384).contains(film.width), (1...16384).contains(film.height),
              film.metadata["macpoly/workingSpace"] ?? "Linear Rec.709" == "Linear Rec.709" else {
            throw SequenceError("Supply a linear Rec.709 image of supported dimensions.")
        }
        let count = film.width*film.height
        var result = [SIMD4<Float>](repeating: SIMD4(0,0,0,1), count: count)
        for (i,key) in ["R","G","B","A"].enumerated() {
            switch film.channels[prefix + key] {
            case .float(let values) where values.count == count:
                for j in values.indices { result[j][i] = values[j] }
            case .half(let values) where values.count == count:
                for j in values.indices { result[j][i] = Float(values[j]) }
            case nil where i == 3: break
            default: throw SequenceError("Missing or incomplete color channel \(key).")
            }
        }
        if film.metadata["macpoly/alpha"] == "straight" {
            for i in result.indices {
                let a = result[i].w
                result[i] *= SIMD4(a,a,a,1)
            }
        }
        return result
    }

    public static func film(width: Int, height: Int, pixels: [SIMD4<Float>]) -> LinearFilm {
        var result = LinearFilm(width: width, height: height,
                                metadata: ["macpoly/workingSpace":"Linear Rec.709","macpoly/alpha":"premultiplied"])
        result.setRGBA("ViewLayer.Combined",pixels)
        return result
    }

    public static func resize(_ film: LinearFilm, width: Int, height: Int,
                              framing: SequenceFraming = .stretch) throws -> LinearFilm {
        guard (1...4096).contains(width), (1...4096).contains(height) else {
            throw SequenceError("Invalid target resolution.")
        }
        let src = try pixels(film)
        if width == film.width && height == film.height { return self.film(width: width, height: height, pixels: src) }
        var dst = [SIMD4<Float>](repeating: .zero, count: width*height)
        let sx = Double(width)/Double(film.width), sy = Double(height)/Double(film.height)
        let uniform = framing == .fit ? min(sx,sy) : max(sx,sy)
        func coordinate(_ i: Int, _ count: Int, _ destination: Int) -> (Int,Int,Float)? {
            let v: Float
            if framing == .stretch {
                v = max(0, (Float(i)+0.5)*Float(count)/Float(destination) - 0.5)
            } else {
                let position = (Double(i)+0.5-Double(destination)*0.5)/uniform + Double(count)*0.5
                guard position >= 0, position < Double(count) else { return nil }
                v = max(0, Float(position - 0.5))
            }
            let first = min(count-1,Int(v))
            return (first,min(count-1,first+1),v-Float(first))
        }
        let columns = (0..<width).map { coordinate($0,film.width,width) }
        for y in 0..<height {
            guard let (a,b,t) = coordinate(y,film.height,height) else { continue }
            for x in 0..<width {
                guard let (c,d,s) = columns[x] else { continue }
                let lo = src[a*film.width+c]*(1-s) + src[a*film.width+d]*s
                let hi = src[b*film.width+c]*(1-s) + src[b*film.width+d]*s
                dst[y*width+x] = lo*(1-t) + hi*t
            }
        }
        return self.film(width: width, height: height, pixels: dst)
    }

    public static func title(_ text: String, color: SIMD4<Float>, size: Float, width: Int, height: Int) throws -> LinearFilm {
        guard (1...4096).contains(width), (1...4096).contains(height), (1...4096).contains(size) else {
            throw SequenceError("Invalid title dimensions.")
        }
        let font = CTFontCreateWithName("Helvetica Neue" as CFString, CGFloat(size), nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        var alpha = [UInt8](repeating: 0, count: width*height)
        try alpha.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { throw SequenceError("Title rasterization failed.") }
            context.setFillColor(gray: 1, alpha: 1)
            let rect = CTLineGetBoundsWithOptions(line, [.useGlyphPathBounds])
            context.textPosition = CGPoint(x: CGFloat(width)/2 - rect.midX, y: CGFloat(height)/2 - rect.midY)
            CTLineDraw(line, context)
        }
        let tint = SIMD4(color.x,color.y,color.z,1) * color.w
        return film(width: width, height: height, pixels: alpha.map { tint * (Float($0)/255) })
    }
}
