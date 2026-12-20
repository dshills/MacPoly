import Foundation
import simd

extension ProfileMesh {
    func svg() throws -> Data {
        try Self.check(counts.count <= 100_000, "SVG projection exceeds 100,000 triangles.")
        let xy = points.map { SIMD2($0.x * 1000, -$0.y * 1000) }
        var low = xy[0], high = xy[0]
        for p in xy { low = simd_min(low, p); high = simd_max(high, p) }
        let size = high - low
        try Self.check(size.min() > 0, "Nothing projects onto the XY plane.")
        var svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(size.x)mm" height="\(size.y)mm"
             viewBox="\(low.x) \(low.y) \(size.x) \(size.y)">
        """
        var visible = 0
        for i in stride(from: 0, to: indices.count, by: 3) {
            let a = xy[Int(indices[i])], b = xy[Int(indices[i+1])], c = xy[Int(indices[i+2])]
            if abs((b.x-a.x)*(c.y-a.y) - (b.y-a.y)*(c.x-a.x)) <= 1e-12 { continue }
            svg += "\n<polygon points=\"\(a.x),\(a.y) \(b.x),\(b.y) \(c.x),\(c.y)\"/>"
            visible += 1
        }
        try Self.check(visible > 0, "Nothing projects onto the XY plane.")
        return Data((svg + "\n</svg>\n").utf8)
    }

    static func readSVG(_ bytes: Data) throws -> Self {
        try check(bytes.count <= 32 << 20 && !bytes.contains(0) && !bytes.contains(0xff) &&
                  bytes.range(of: Data("<!".utf8)) == nil,
                  "SVG must be UTF-8 without declarations, comments or entities.")
        let reader = PolygonSVG()
        let parser = XMLParser(data: bytes)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let ok = parser.parse()
        if let failure = reader.failure { throw failure }
        try check(ok && reader.depth == 0, "Malformed SVG.")
        return reader.result
    }
}

/// A deliberately restricted vector profile. Every shape becomes an independent
/// face so coincident front and back projections cannot corrupt edge incidence.
private final class PolygonSVG: NSObject, XMLParserDelegate {
    var result = ProfileMesh()
    var failure: Error?
    var depth = 0
    private let pixel = 0.0254/96
    private var scale = 0.0254/96
    private var parents = [String]()
    private let unsupported = ExchangeError.unsupportedFeature(
        "SVG supports closed linear paths, rectangles and polygons with uniform scale and no transforms or links.")

    func parser(_ parser: XMLParser, didStartElement tag: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String:String]) {
        do {
            guard depth < 32, a.count <= 64, !a.keys.contains(where: {
                $0.hasSuffix("href") || $0.hasPrefix("on") || $0 == "transform" ||
                $0 == "clip-path" || $0 == "mask" || $0 == "filter"
            }), !a.values.contains(where: { $0.lowercased().contains("url(") }),
                  parents.last == nil || ["svg","g"].contains(parents.last) else { throw unsupported }
            if depth == 0 {
                guard tag == "svg" else { throw unsupported }
                if let box = a["viewBox"] {
                    let s = scanner(box)
                    _ = try number(s)
                    _ = try number(s)
                    let w = try number(s), h = try number(s)
                    try ProfileMesh.check(s.isAtEnd && w > 0 && h > 0)
                    if let width = a["width"], let height = a["height"] {
                        scale = try length(width)/w
                        try ProfileMesh.check(abs(try length(height)/h-scale) < scale * 1e-6,
                                              "SVG requires uniform viewBox scaling.")
                    } else if a["width"] != nil || a["height"] != nil { throw unsupported }
                }
            } else {
                switch tag {
                case "g", "title", "desc": break
                case "polygon":
                    let s = scanner(a["points"] ?? "")
                    var polygon = [SIMD2<Double>]()
                    while !s.isAtEnd {
                        try ProfileMesh.check(polygon.count < 4096)
                        polygon.append(try SIMD2(number(s),number(s)))
                    }
                    try add(polygon)
                case "rect":
                    guard a["rx"] == nil, a["ry"] == nil, let x = Double(a["x"] ?? "0"),
                          let y = Double(a["y"] ?? "0"), let w = Double(a["width"] ?? ""), w > 0,
                          let h = Double(a["height"] ?? ""), h > 0 else { throw unsupported }
                    try add([SIMD2(x,y), SIMD2(x+w,y), SIMD2(x+w,y+h), SIMD2(x,y+h)])
                case "path": try path(a["d"] ?? "")
                default: throw unsupported
                }
            }
            parents.append(tag)
            depth += 1
        } catch {
            failure = error
            parser.abortParsing()
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName: String?) {
        depth -= 1
        _ = parents.popLast()
    }

    private func scanner(_ text: String) -> Scanner {
        let s = Scanner(string: text)
        s.charactersToBeSkipped = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        return s
    }

    private func number(_ scanner: Scanner) throws -> Double {
        guard let value = scanner.scanDouble(), value.isFinite else { throw unsupported }
        return value
    }

    private func length(_ text: String) throws -> Double {
        let s = scanner(text)
        let n = try number(s)
        let unit = s.scanCharacters(from: .letters) ?? "px"
        guard s.isAtEnd, n > 0, let m = ["mm":0.001, "cm":0.01, "in":0.0254,
                                          "px":pixel, "pt":0.0254/72][unit] else { throw unsupported }
        return n*m
    }

    private func path(_ d: String) throws {
        let s = scanner(d)
        var command = "", p = SIMD2<Double>(), polygon = [SIMD2<Double>]()
        while !s.isAtEnd {
            if let c = s.scanCharacters(from: .letters) { command = c }
            if command == "z" || command == "Z" {
                try add(polygon)
                p = polygon[0]
                polygon.removeAll()
                command = ""
                continue
            }
            let relative = command.lowercased() == command
            switch command.lowercased() {
            case "m", "l":
                guard (command.lowercased() == "m") == polygon.isEmpty else { throw unsupported }
                p = try SIMD2(number(s),number(s)) + (relative ? p : .zero)
                command = relative ? "l" : "L"
            case "h": p.x = try number(s) + (relative ? p.x : 0)
            case "v": p.y = try number(s) + (relative ? p.y : 0)
            default: throw unsupported
            }
            try ProfileMesh.check(polygon.count < 4096)
            polygon.append(p)
        }
        try ProfileMesh.check(polygon.isEmpty, "Close each SVG path with Z.")
    }

    private func add(_ polygon: [SIMD2<Double>]) throws {
        var points = polygon
        if !points.isEmpty && points.first == points.last { points.removeLast() }
        try ProfileMesh.check(points.count >= 3 && result.counts.count < 100_000 && result.points.count < 400_000)
        result.counts.append(UInt32(points.count))
        for p in points {
            result.indices.append(UInt32(result.points.count))
            result.points.append(SIMD3(p.x*scale,-p.y*scale,0))
        }
    }
}
