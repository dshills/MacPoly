import Foundation
import PolyCore

extension BlendArchive {
    /// The only pointers followed are the embedded, owner-scoped lines. The
    /// text's external filename, module flag and compiled pointer are ignored.
    func localTextBlocks() throws -> [TextBlock] {
        var result = [TextBlock](), total = 0
        for block in blocks where block.code == "TX" {
            let record = try self.record(block)
            if record.layout.name == "ID" { continue }
            try BlendLimits.check(record.layout.name == "Text" && block.count == 1, "Invalid Blender text.")
            let id = try record.nested("id")
            guard try id.pointer("lib") == 0 && id.pointer("override_library") == 0 else { continue }
            try BlendLimits.check(result.count < TextBlock.maximumCount, "Too many embedded texts.")
            let fullName = try id.string("name")
            try BlendLimits.check(fullName.hasPrefix("TX"), "Invalid text ID.")
            let name = String(fullName.dropFirst(2))
            let lines = try record.nested("lines")
            var address = try lines.pointer("first"), previous: UInt64 = 0
            var visited = Set<UInt64>()
            var data = Data()
            while address != 0 {
                try BlendLimits.check(visited.insert(address).inserted, "Cyclic text line list.")
                let lineBlock = try target(address, scope:record.scope)
                let line = try self.record(lineBlock)
                try BlendLimits.check(try line.layout.name == "TextLine" && lineBlock.count == 1 &&
                                      line.pointer("prev") == previous, "Invalid embedded line list.")
                let length = try line.int("len")
                let chars = try line.target("line")
                if previous != 0 { data.append(10) }
                try BlendLimits.check(length >= 0 && data.count + length <= TextBlock.maximumBytes &&
                                      chars.schema == 0 && chars.length == length + 1 &&
                                      self.data[chars.start + length] == 0, "Invalid or oversized embedded line.")
                data.append(self.data[chars.start..<(chars.start + length)])
                previous = address
                address = try line.pointer("next")
            }
            total += data.count + name.utf8.count
            guard try previous == lines.pointer("last"), total <= TextBlock.totalBytes,
                  let body = String(data:data,encoding:.utf8) else {
                throw ExchangeError.invalidInput("Invalid or oversized embedded UTF-8 text.")
            }
            result.append(.init(name:name,language:name.lowercased().hasSuffix(".py") ? .python : .plain,body:body))
        }
        try TextBlock.validate(result)
        return result
    }
}
