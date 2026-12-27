import Foundation
import PolyCore
import PolyAutomation
import PolyStorage
import PolyExchange

@main
struct TextProbe {
    private struct Reference: Decodable {
        let blocks: [String:String]
        let version: String
        let build: String
        let area: String
        let findReplaceAndJump: Bool
        let syntax: Bool
        let numbers: Bool
        let controls: [String]
    }

    static func main() throws {
        let folder = URL(fileURLWithPath:FileManager.default.currentDirectoryPath,isDirectory:true)
        let source = try Data(contentsOf:folder.appending(path:"reference.json"))
        let reference = try JSONDecoder().decode(Reference.self,from:source)
        guard reference.area == "TEXT_EDITOR" else { throw AutomationError("Missing reference editor.") }
        var checks: [[String:Any]] = []
        for name in ["Plain","Packed"] {
            let original = folder.appending(path:name + ".blend")
            let before = try Data(contentsOf:original)
            let project = try BlendProject(from:original)
            let doc = try project.convert(acceptLosses:true)
            guard doc.textBlocks.count == reference.blocks.count,
                  doc.textBlocks.allSatisfy({ block in
                      reference.blocks[block.name].map { block.body.utf8.elementsEqual($0.utf8) } == true
                  }) else { throw AutomationError("Embedded text changed during conversion.") }
            let url = folder.appending(path:name + ".macpoly")
            let write = try PackageWriter().write(snapshot:doc,to:url)
            let read = try PackageReader().read(at:url)
            let opened = read.snapshot
            guard opened.textBlocks == doc.textBlocks, opened.semanticHash() == doc.semanticHash(),
                  try Data(contentsOf:original) == before,
                  let inert = opened.textBlocks.first(where:{ $0.name == "Inert.py" }),
                  let supported = opened.textBlocks.first(where:{ $0.name == "Automation.py" }),
                  write.manifest.requiredFeatures.contains("text-blocks.v1") else {
                throw AutomationError("Native package round trip failed.")
            }
            do {
                _ = try PythonConsole.prepare(inert.body,snapshot:opened)
                throw AutomationError("Unexpected acceptance of unrestricted Python.")
            } catch let failure as PythonConsoleError where failure.line == 1 {}
            let history = TransactionHistory(initialSnapshot:opened)
            let review = try PythonConsole.prepare(supported.body,snapshot:opened)
            try review.validate(source:supported.body,snapshot:opened,selection:.init())
            guard let command = review.automation.command else { throw AutomationError("No executable edit.") }
            _ = history.commit(command:command)
            guard history.currentSnapshot.objects.count == opened.objects.count + 1 else {
                throw AutomationError("Explicit reviewed edit failed.")
            }
            _ = try history.undo().get()
            guard history.currentSnapshot.semanticHash() == opened.semanticHash() else {
                throw AutomationError("Review undo failed.")
            }
            checks.append(["compression":project.inventory.compression,"blocks":opened.textBlocks.count,
                           "reader":write.manifest.minimumReaderVersion,"sourceUnchanged":true,
                           "textMatchesRNA":true,"roundTrip":true,"rejectedLine":1,"explicitEditAndUndo":true])
        }
        let invalid = ["Cycle","Length","Byte"]
        for file in invalid {
            let url = folder.appending(path:file + ".blend")
            do {
                _ = try BlendProject(from:url).convert(acceptLosses:true)
                throw AutomationError("A corrupted embedded text was accepted.")
            } catch ExchangeError.invalidInput { }
        }
        let output: [String:Any] = ["blender":reference.version,"build":reference.build,"area":reference.area,
                                    "syntax":reference.syntax,"lineNumbers":reference.numbers,
                                    "malformedRejected":invalid,"findReplaceAndJump":reference.findReplaceAndJump,
                                    "operators":reference.controls,"checks":checks]
        let report = try JSONSerialization.data(withJSONObject:output,options:[.prettyPrinted,.sortedKeys])
        try (report + Data([10])).write(to:folder.appending(path:"result.json"),options:.withoutOverwriting)
    }
}
