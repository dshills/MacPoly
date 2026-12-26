import Foundation
import PolyCore

// Measure construction alone. Check every mesh outside the timed region.
// Use the same build configuration and deterministic hashing on both runs.
let runs = Int(CommandLine.arguments.dropFirst().first ?? "3") ?? 0
guard runs > 0 else { fatalError("Supply a positive number of runs.") }
let id = MeshID(uuidString: "1AC1DEC0-1000-4000-8000-000000000001")!
var alice = CharacterBody(height: 1.715, head: 0.10, legs: 0.59, width: 0.65, detail: .high)
alice.bareLegs = true
let figures = [("Alice", alice), ("Anime", CharacterBody(detail: .high, face: .init(.anime))),
               ("Realistic", CharacterBody(.realistic, detail: .medium)), ("Hero", CharacterBody(detail: .high))]
var hashes = [String: String]()
for _ in 0..<runs {
    for (name, body) in figures {
        let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let made = try body.make(name: "Test", meshID: id)
        let elapsed = Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6
        let mesh = made.mesh
        guard mesh.validate().isValid else { fatalError("Invalid mesh for \(name)") }
        let hash = mesh.contentHashHex
        if let previous = hashes[name], previous != hash { fatalError("Mesh changed between runs for \(name)") }
        hashes[name] = hash
        print(name, String(format: "%.3f ms", elapsed), mesh.vertexCount, mesh.faceCount, hash)
    }
}
