import Foundation
import PolyCore
import PolyMetal

/// An EXR file that cards read, with every part it holds. The project does not store it, only the name of the source that it stands for.
struct CompositeFile: Sendable {
    /// One part of the file, such as its colors or distances.
    struct Part: Hashable, Identifiable, Sendable {
        let layer, pass: String
        let socket: CompositeSocket
        let title: String
        /// What the names of its channels begin with.
        var prefix: String { [layer, pass].filter { !$0.isEmpty }.map { $0 + "." }.joined() }
        var id: String { "\(layer)/\(pass)/\(socket.rawValue)" }
    }

    let id = UUID()
    let name: String
    let film: LinearFilm
    let parts: [Part]

    init(name: String, film: LinearFilm) throws {
        self.name = name
        self.film = film
        parts = Self.parts(of: film)
        guard !parts.isEmpty else { throw CompositeError("‘\(name)’ has no colors, distances or other parts that a card can read.") }
    }

    static func load(from url: URL) throws -> CompositeFile {
        do { return try CompositeFile(name: url.lastPathComponent, film: CompositeIO.read(from: url)) } catch let error as CompositeError { throw error } catch {
            throw CompositeError("‘\(url.lastPathComponent)’ could not be read. \(error.localizedDescription)")
        }
    }

    /// Channels are called layer.pass.component. Files from elsewhere may leave out the layer, or both.
    private static func parts(of film: LinearFilm) -> [Part] {
        var groups: [String: [String: FilmPlane]] = [:]
        for (channel, plane) in film.channels {
            let dot = channel.lastIndex(of: ".")
            groups[dot.map { String(channel[..<$0]) } ?? "", default: [:]][dot.map { String(channel[channel.index(after: $0)...]) } ?? channel] = plane
        }
        let known = CompositeRenderPass.all(custom: [])
        var found: [Part] = []
        for (prefix, planes) in groups {
            func has(_ names: String...) -> Bool { names.allSatisfy { if let plane = planes[$0], case .uint = plane { false } else { planes[$0] != nil } } }
            func isFloat(_ name: String) -> Bool { if case .float? = planes[name] { true } else { false } }
            let words = prefix.split(separator: ".", maxSplits: 1).map(String.init), layer = words.count > 1 ? words[0] : "", pass = words.last ?? "", plain = pass.lowercased()
            let socket: CompositeSocket
            if case .uint? = planes["ID"] { socket = .id }
            else if plain.contains("crypto") {
                guard has("R", "G", "B", "A"), ["R", "G", "B", "A"].allSatisfy(isFloat) else { continue }
                socket = .crypto
            } else if has("R", "G", "B") { socket = plain.contains("albedo") ? .albedo : .color }
            else if has("X", "Y", "Z"), !has("W"), !plain.contains("vector"), !plain.contains("motion") { socket = .normal }
            else if has("X", "Y") { socket = .motion }
            else if has("Z") { socket = plain.contains("mask") ? .mask : .depth }
            else if has("X") || has("R") { socket = .mask }
            else { continue }
            let title = known.first { $0.pass == pass && $0.socket == socket }?.title ?? (pass.isEmpty ? "Picture" : pass)
            found.append(Part(layer: layer, pass: pass, socket: socket, title: title))
            // Many programs put the distance right beside the colors.
            if socket == .color, has("Z") { found.append(Part(layer: layer, pass: pass, socket: .depth, title: "Distance")) }
        }
        // Several layers have parts of the same name.
        let layers = Set(found.map(\.layer))
        if layers.count > 1 { found = found.map { Part(layer: $0.layer, pass: $0.pass, socket: $0.socket, title: $0.layer.isEmpty ? $0.title : "\($0.title) · \($0.layer)") } }
        func rank(_ part: Part) -> Int { part.socket != .color ? 2 : part.pass == "Combined" || part.pass.isEmpty ? 0 : 1 }
        return found.sorted { (rank($0), $0.title, $0.id) < (rank($1), $1.title, $1.id) }
    }

    func part(of read: CompositeReference) -> Part? { parts.first { $0.layer == read.layer && $0.pass == read.pass && $0.socket == read.socket } }

    /// The same part under the name that this file gives it. Without anything alike the reference stays, and its card says what is missing.
    func adapted(_ read: CompositeReference) -> CompositeReference {
        guard part(of: read) == nil,
              let near = parts.first(where: { $0.pass == read.pass && $0.socket == read.socket }) ?? parts.first(where: { $0.socket == read.socket }) else { return read }
        return CompositeReference(read.source, layer: near.layer, pass: near.pass, socket: near.socket, frameOffset: read.frameOffset)
    }

    /// The whole picture in the middle of a canvas. A file of the right size stays exactly as it is.
    func film(for canvas: CompositeCanvas) -> LinearFilm {
        guard film.width != canvas.width || film.height != canvas.height else { return film }
        let scale = min(Double(canvas.width) / Double(film.width), Double(canvas.height) / Double(film.height))
        let width = min(canvas.width, max(1, Int((Double(film.width) * scale).rounded()))), height = min(canvas.height, max(1, Int((Double(film.height) * scale).rounded())))
        let exact = parts.filter { [.depth, .normal, .crypto].contains($0.socket) }.flatMap { part in
            (part.socket == .depth ? ["Z"] : ["X", "Y", "Z", "R", "G", "B", "A"]).map { part.prefix + $0 }
        }
        var small = CompositeDisplay.small(film, width: width, height: height, exact: Set(exact))
        // Motion is measured in pixels.
        for part in parts where part.socket == .motion {
            let prefix = part.prefix
            for (component, factor) in [("X", Double(width) / Double(film.width)), ("Z", Double(width) / Double(film.width)),
                                        ("Y", Double(height) / Double(film.height)), ("W", Double(height) / Double(film.height))] {
                switch small.channels[prefix + component] {
                case .float(let values)?: small.channels[prefix + component] = .float(values.map { $0 * Float(factor) })
                case .half(let values)?: small.channels[prefix + component] = .float(values.map { Float($0) * Float(factor) })
                default: break
                }
            }
        }
        guard width != canvas.width || height != canvas.height else { return small }
        let left = (canvas.width - width) / 2, top = (canvas.height - height) / 2
        func spread<T>(_ values: [T], _ empty: T) -> [T] {
            var whole = [T](repeating: empty, count: canvas.width * canvas.height)
            for y in 0..<height { whole.replaceSubrange((top + y) * canvas.width + left..<(top + y) * canvas.width + left + width, with: values[y * width..<(y + 1) * width]) }
            return whole
        }
        var whole = LinearFilm(width: canvas.width, height: canvas.height, metadata: small.metadata)
        let distances = Set(parts.filter { $0.socket == .depth }.map { $0.prefix + "Z" })
        for (name, plane) in small.channels {
            // Nothing is far away, or it would cover what lies behind.
            let empty: Float = distances.contains(name) ? 1e10 : 0
            switch plane {
            case .uint(let values): whole.channels[name] = .uint(spread(values, 0))
            case .half(let values): whole.channels[name] = .float(spread(values.map { Float($0) }, empty))
            case .float(let values): whole.channels[name] = .float(spread(values, empty))
            }
        }
        return whole
    }
}

/// A part of the plain shot to look at, without changing any card.
enum CompositePeek: String, CaseIterable, Identifiable {
    case colors, direction, depth

    var id: String { rawValue }
    var title: String {
        switch self {
        case .colors: "Colors Only"
        case .direction: "Surface Direction"
        case .depth: "Depth"
        }
    }

    func graph(canvas: CompositeCanvas) -> CompositeGraph {
        var graph = CompositeGraph.starter(canvas: canvas)
        graph.nodes[0].operation = switch self {
        case .colors: .input(.init("Render", pass: "Albedo", socket: .albedo))
        case .direction: .input(.init("Render", pass: "Normal", socket: .normal))
        case .depth: .input(.init("Render", pass: "Depth", socket: .depth))
        }
        return graph
    }
}

/// Cards to begin with, other than the looks.
enum CompositeStart: String, CaseIterable, Identifiable {
    case denoise, denoiseWithPasses, twoScenes

    var id: String { rawValue }
    var title: String {
        switch self {
        case .denoise: "Denoise"
        case .denoiseWithPasses: "Denoise, Keep Fine Detail"
        case .twoScenes: "Two Scenes and a Background"
        }
    }
    var help: String {
        switch self {
        case .denoise: "Smooths grain by looking at the picture alone."
        case .denoiseWithPasses: "Smooths grain and uses the colors and directions of surfaces to keep edges. Needs Realistic."
        case .twoScenes: "Puts two renders together by distance, in front of a picture. You choose the three files or renders on the cards."
        }
    }

    func graph(canvas: CompositeCanvas) -> CompositeGraph {
        switch self {
        case .denoise: .denoising(canvas: canvas)
        case .denoiseWithPasses: .denoising(canvas: canvas, guidance: .both)
        case .twoScenes: .shot(canvas: canvas)
        }
    }
}
