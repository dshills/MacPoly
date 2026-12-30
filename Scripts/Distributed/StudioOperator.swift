// Test harness for the same native service called by DistributedPanel.
// Link against Debug products using the flags in ProofScene.swift.
import Foundation
import PolyJobs

@main
struct StudioOperator {
    static func main() async {
        let environment = ProcessInfo.processInfo.environment
        guard CommandLine.arguments.count == 2,
              let root = environment["MACPOLY_DISTRIBUTED_TEST_ROOT"], root.hasPrefix("/"),
              environment["MACPOLY_DISTRIBUTED_TEST_CLI"] != nil else { exit(2) }
        do {
            let result = try await DistributedStudio.call(tool: CommandLine.arguments[1],
                arguments: FileHandle.standardInput.readDataToEndOfFile(), client: .native)
            FileHandle.standardOutput.write(result)
        } catch {
            FileHandle.standardError.write(Data(error.localizedDescription.utf8))
            exit(1)
        }
    }
}
