import Foundation
import XCTest
import PolyCore
import PolyAutomation

final class TextBlockTests: XCTestCase {
    func testDocumentEditsUndoRedoAndStaleBuffer() throws {
        let initial = DocumentSnapshot.makeEmpty(), history = TransactionHistory(initialSnapshot:initial)
        let block = TextBlock(name:"Test.py",language:.python,body:"print('é')")
        XCTAssertTrue(history.commit(command:try TextBlock.edit(nil,to:block,in:initial)).isCommitted)
        let saved = history.currentSnapshot
        XCTAssertEqual(saved.textBlocks,[block])
        XCTAssertEqual(history.lastChanges?.domains,[.metadata])
        XCTAssertTrue(saved.objects.isEmpty)
        var draft = block
        draft.body = "print('e\u{301}')"
        XCTAssertNotEqual(block,draft)
        XCTAssertTrue(history.commit(command:try TextBlock.edit(block,to:draft,in:saved)).isCommitted)
        let updated = history.currentSnapshot
        XCTAssertNotEqual(updated.semanticHash(),saved.semanticHash())
        XCTAssertThrowsError(try TextBlock.edit(block,to:nil,in:updated))
        XCTAssertTrue(history.commit(command:try TextBlock.edit(draft,to:nil,in:updated)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.semanticHash(),initial.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.textBlocks,[draft])
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.textBlocks,[block])
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.textBlocks,[draft])
    }

    func testLimitsIdentityAndNoSilentOverwrite() throws {
        let initial = DocumentSnapshot.makeEmpty(), history = TransactionHistory(initialSnapshot:initial)
        let block = TextBlock(name:"Script")
        for blocks: [TextBlock] in [
            [block,.init(id:block.id,name:"Other")], [block,.init(name:"Script")],
            [.init(name:"")],[.init(name:"\nName")],[.init(name:"A",body:"\0")],
            [.init(name:"A",body:String(repeating:"x",count:TextBlock.maximumBytes+1))],
            (0...128).map { .init(name:"Block \($0)") },
            (0..<8).map { .init(name:"Block \($0)",body:String(repeating:"a",count:TextBlock.maximumBytes)) }
        ] {
            XCTAssertFalse(history.commit(command:.setTextBlocks(blocks)).isCommitted)
            XCTAssertTrue(history.currentSnapshot.textBlocks.isEmpty)
        }
        XCTAssertEqual(history.undoCount,0)
    }

    func testLineMapMatchesCompilerAndKeepsUTF16Offsets() throws {
        let source = "print(\"📐#\") # 1\r\n\rimport os\n"
        let map = TextLineMap(source,colorPython:true)
        XCTAssertEqual(map.starts.count,4)
        XCTAssertEqual(map.tokens.map { (source as NSString).substring(with:$0.0) },["print","\"📐#\"","# 1","import"])
        XCTAssertEqual(map.number(at:map.length),4)
        XCTAssertEqual(map.range(line:4),NSRange(location:map.length,length:0))
        XCTAssertNil(map.range(line:0))
        XCTAssertNil(map.range(line:5))
        XCTAssertThrowsError(try PythonConsole.prepare(source,snapshot:.makeEmpty())) { error in
            let number = (error as? PythonConsoleError)?.line
            XCTAssertEqual(number,3)
            if let number, let range = map.range(line:number) {
                XCTAssertEqual((source as NSString).substring(with:range),"import os\n")
            }
        }
    }
}
