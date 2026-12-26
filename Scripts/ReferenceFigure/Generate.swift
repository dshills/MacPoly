import Foundation
import VeyraCore

/// Run Veyra's managed local engine and keep every original attempt in a
/// separate project. Export a verified PNG only after the attempt succeeds.
@main struct Generate {
    struct Request: Decodable {
        let name: String
        let prompt: String
        let seed: String
        let turnaround: Bool?
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    static func main() async {
        do {
            let args = CommandLine.arguments
            guard args.count == 5 else { fail("Expected resources, a new output folder, model folder and requests JSON.") }
            let resources = URL(fileURLWithPath: args[1])
            let output = URL(fileURLWithPath: args[2])
            let setup = try ManagedFlux(resources: resources, destination: URL(fileURLWithPath: args[3]))
            let engine = try await setup.engine()
            let items = try JSONDecoder().decode([Request].self, from: Data(contentsOf: URL(fileURLWithPath: args[4])))
            var seen = Set<String>()
            guard (1...8).contains(items.count) else { fail("Use one to eight references per project.") }
            let plans = try items.map { item in
                guard item.name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_-]{0,63}/) != nil,
                      seen.insert(item.name.lowercased()).inserted else { fail("Use unique short names without spaces or paths.") }
                return (item.name, try GenerationPlan(prompt: item.prompt, seed: item.seed, recipe: item.turnaround == true ? .fluxWidescreen : .fluxTall))
            }
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
            let project = try ProjectStore.create(at: output.appending(path: "References.veyraproject"))
            do {
                for (name, plan) in plans {
                    let start = Date()
                    let attempt = try await project.generate(plan: plan, engine: engine, appVersion: "MacPoly reference study")
                    guard let asset = attempt.asset else { throw NSError(domain: "Veyra", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Generation of \(name) ended with \(attempt.state). See References.veyraproject."
                    ]) }
                    let bytes = try await project.mediaData(for: asset)
                    try bytes.write(to: output.appending(path: name + ".png"), options: .withoutOverwriting)
                    print(name, asset.width, asset.height, engine.revision, Date().timeIntervalSince(start))
                }
            } catch {
                try? await project.close()
                throw error
            }
            try await project.close()
        } catch { fail("Veyra: \(error)") }
    }
}
