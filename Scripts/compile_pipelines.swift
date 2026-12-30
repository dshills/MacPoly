// Build a read-only archive for the packaging GPU. Metal compiles missing states
// normally on other GPUs and after driver changes.
import Foundation
import Metal

@main enum CompilePipelines {
    static func main() {
        let args = CommandLine.arguments
        guard args.count == 3 else {
            FileHandle.standardError.write(Data("Expected a shader library and new archive path.\n".utf8))
            exit(64)
        }
        guard let device = MTLCreateSystemDefaultDevice() else { exit(77) }
        let output = URL(fileURLWithPath: args[2])
        guard !FileManager.default.fileExists(atPath: output.path) else { exit(73) }
        do {
            let library = try device.makeLibrary(URL: URL(fileURLWithPath: args[1]))
            let states = try descriptors(library)
            let archive = try device.makeBinaryArchive(descriptor: MTLBinaryArchiveDescriptor())
            for state in states { try archive.addRenderPipelineFunctions(descriptor: state) }
            try archive.serialize(to: output)

            // Reopen the on-disk artifact. Ordinary Metal creation can silently compile a miss.
            let descriptor = MTLBinaryArchiveDescriptor()
            descriptor.url = output
            let saved = try device.makeBinaryArchive(descriptor: descriptor)
            for state in states {
                state.binaryArchives = [saved]
                _ = try device.makeRenderPipelineState(descriptor: state, options: .failOnBinaryArchiveMiss, reflection: nil)
            }
            print("Verified all \(states.count) archived surface pipelines on \(device.name)")
        } catch {
            FileHandle.standardError.write(Data("Metal pipeline archive failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func descriptors(_ library: any MTLLibrary) throws -> [MTLRenderPipelineDescriptor] {
        var result = [MTLRenderPipelineDescriptor]()
        func append(stage: Bool = false, variant: SurfacePipeline.Variant? = nil, mirrors: Bool = false) throws {
            for (cutout, plain) in [(false, false), (false, true), (true, false)] {
                if plain && variant?.hasPlain == false { continue }
                let flags = variant?.constants(cutout: cutout, plain: plain, mirrors: mirrors)
                let vertex = try library.makeFunction(name: "mesh_vertex_instanced",
                    constantValues: flags ?? SurfacePipeline.meshConstants())
                let fragment = try library.makeFunction(name: "pbr_fragment_instanced",
                    constantValues: flags ?? SurfacePipeline.fragmentConstants(stage: stage, cutout: cutout, plain: plain))
                result.append(SurfacePipeline.descriptor(vertex: vertex, fragment: fragment, blended: false))
                if cutout && !mirrors {
                    result.append(SurfacePipeline.descriptor(vertex: vertex, fragment: fragment, blended: true))
                }
            }
        }
        try append()
        try append(stage: true)
        // Common first-frame requests in the five production scenes. Other
        // combinations stay demand-driven to bound build time and bundle size.
        try append(variant: .init(lamps: true))
        try append(variant: .init(drawn: true))
        try append(variant: .init(colors: true, drawn: true))
        try append(variant: .init(), mirrors: true)
        try append(variant: .init(colors: true), mirrors: true)
        try append(variant: .init(lamps: true), mirrors: true)
        // Transmissive materials with reflections and shadow-casting lamps.
        for plain in [false, true] {
            let glass = SurfacePipeline.Glass(plain: plain, mirrors: true, lamps: true)
            result.append(try glass.descriptor(library: library))
        }
        return result
    }
}
