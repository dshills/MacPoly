import Foundation
import PolyCore
import PolyMetal

// Files that cards read, graphs in files, and other ways to begin.
extension CompositeSession {
    /// The file that a card needs and that nobody has chosen yet.
    func missingFile(of node: CompositeNode, in graph: CompositeGraph) -> CompositeInput? {
        guard case .input(let read) = node.operation, graph.binding(of: read.source) == nil else { return nil }
        let input = CompositeInput(read.source, frameOffset: read.frameOffset)
        return files[input] == nil ? input : nil
    }

    func file(of node: CompositeNode?, in graph: CompositeGraph) -> CompositeFile? {
        guard case .input(let read)? = node?.operation, graph.binding(of: read.source) == nil else { return nil }
        return files[CompositeInput(read.source, frameOffset: read.frameOffset)]
    }

    var readsFiles: Bool { graph.map { graph in graph.nodes.contains { file(of: $0, in: graph) != nil } } ?? false }

    /// Lets a card read a file. A source that stood for nothing yet gets the file for all its cards. Otherwise the cards get a source of their own,
    /// so that whatever else reads the old one stays as it is.
    /// - Parameter everywhere: Every card with the same source reads the file, not only this one.
    @discardableResult
    func use(_ file: CompositeFile, on id: NodeID, everywhere: Bool = false) -> Bool {
        guard let graph, case .input(let read)? = graph.node(id)?.operation, host?.personMayEdit() == true else { return false }
        let isOpen = graph.binding(of: read.source) == nil
        let readers = graph.nodes.filter { node in
            guard case .input(let other) = node.operation else { return false }
            return node.id == id || (other.source == read.source && other.frameOffset == read.frameOffset && (isOpen || everywhere))
        }
        var name = read.source
        if !isOpen {
            let taken = Set(graph.nodes.compactMap(\.operation.sourceName)).union(files.keys.map(\.source))
            let base = String((file.name as NSString).deletingPathExtension.prefix(40)), first = base.isEmpty ? "File" : base
            var number = 1
            name = first
            while graph.binding(of: name) != nil || taken.contains(name) { number += 1; name = "\(first) \(number)" }
        }
        let input = CompositeInput(name, frameOffset: read.frameOffset), before = files[input]
        files[input] = file
        let isDone = edit { next in
            for node in readers {
                guard case .input(var reference) = node.operation else { continue }
                reference.source = name
                try next.read(file.adapted(reference), on: node.id)
            }
        }
        if !isDone { files[input] = before }
        return isDone
    }

    /// Chooses another part of the file that a card reads.
    func read(_ part: CompositeFile.Part, on id: NodeID) {
        edit { next in
            guard case .input(var reference)? = next.node(id)?.operation else { return }
            (reference.layer, reference.pass, reference.socket) = (part.layer, part.pass, part.socket)
            try next.read(reference, on: id)
        }
    }

    func start(_ start: CompositeStart) {
        guard let shot = host?.compositeShot else { return }
        var next = start.graph(canvas: shot.canvas)
        // Until its files are chosen, a render could not use this one.
        next.isActive = start == .twoScenes ? nil : graph?.isActive ?? true
        next.tidy(pictures: true)
        replace(with: next)
    }

    /// Reads a graph that was exported here or by the older compositor.
    func load(graph data: Data) throws {
        guard let shot = host?.compositeShot else { throw CompositeError("Open a project that can be rendered first.") }
        guard data.count <= 16 << 20 else { throw CompositeError("This file is too large for a compositing graph.") }
        guard var next = try? JSONDecoder().decode(CompositeGraph.self, from: data) else {
            throw CompositeError("This is not a compositing graph. Choose a file that was made with Export Graph.")
        }
        // What the other project had is not here. Those cards ask for something else.
        let scene = shot.snapshot
        next.sources = next.sources?.filter { _, source in
            switch source {
            case .picture(let id): return scene.images[id] != nil
            case .render(let place, let layer, let camera):
                let found = place.flatMap { id in scene.sceneLayout?.scenes.first { $0.id == id } }
                if place != nil, found == nil { return false }
                if let layer, (found ?? scene.sceneLayout?.activeScene)?.layers.contains(where: { $0.id == layer }) != true { return false }
                return camera.map { scene.objects[$0]?.kind.cameraData != nil } ?? true
            }
        }
        next.isActive = graph?.isActive
        try next.validateStructure()
        if next.layout == nil { next.tidy(pictures: true) }
        replace(with: next)
    }
}
