import Foundation
import PolyCore
import zlib

/// A bounded, read-only view of ordinary single-volume ZIP files. Callers
/// choose an entry by name and receive bytes. No archive path is ever opened.
struct OnlineAssetZIP {
    private struct Entry {
        let range: Range<Int>
        let size, crc: Int
        let deflated: Bool
    }

    private let bytes: Data
    private let entries: [String: Entry]
    var paths: [String] { entries.keys.sorted() }
    private static let invalid = LibraryError("The asset archive is damaged or uses an unsupported ZIP feature.")

    init(_ source: Data) throws {
        let data = source.startIndex == 0 ? source : Data(source)
        guard data.count >= 22, data.count <= OnlineAssetTransfer.maximum else { throw Self.invalid }
        func word(_ p: Int) -> Int { Int(data[p]) | (Int(data[p + 1]) << 8) }
        func long(_ p: Int) -> Int { word(p) | (word(p + 2) << 16) }
        let last = data.count - 22
        guard let end = stride(from: last, through: max(0, last - 65535), by: -1).first(where: {
            long($0) == 0x06054b50 && $0 + word($0 + 20) == last
        }), long(end + 4) == 0, word(end + 8) == word(end + 10) else { throw Self.invalid }
        let count = word(end + 10), directory = long(end + 16)
        guard (1...16384).contains(count), directory + long(end + 12) == end else { throw Self.invalid }
        var index = [String: Entry](), seen = Set<String>()
        var pos = directory, expanded = 0
        for _ in 0..<count {
            guard pos + 46 <= end, long(pos) == 0x02014b50 else { throw Self.invalid }
            let flags = word(pos + 8), method = word(pos + 10)
            let crc = long(pos + 16), stored = long(pos + 20), size = long(pos + 24)
            let length = word(pos + 28), type = long(pos + 38) >> 28, local = long(pos + 42)
            let next = pos + 46 + length + word(pos + 30) + word(pos + 32)
            // Only UTF-8 names, compression hints and data descriptors are allowed.
            guard flags & ~0x080e == 0, method == 8 || (method == 0 && stored == size),
                  (1...1024).contains(length), next <= end, word(pos + 34) == 0,
                  type == 0 || type == 4 || type == 8, local + 30 <= directory,
                  long(local) == 0x04034b50, word(local + 6) == flags, word(local + 8) == method,
                  word(local + 26) == length else { throw Self.invalid }
            if flags & 8 == 0 {
                guard long(local + 14) == crc, long(local + 18) == stored, long(local + 22) == size else { throw Self.invalid }
            }
            let start = local + 30 + length + word(local + 28)
            let name = data[(pos + 46)..<(pos + 46 + length)]
            guard start + stored <= directory, name.elementsEqual(data[(local + 30)..<(local + 30 + length)]),
                  let path = String(data: name, encoding: .utf8),
                  path.rangeOfCharacter(from: CharacterSet(charactersIn: "\\:").union(.controlCharacters)) == nil,
                  seen.insert(path.lowercased()).inserted else { throw Self.invalid }
            let isDirectory = path.hasSuffix("/")
            let clean = path.dropLast(isDirectory ? 1 : 0)
            guard !clean.isEmpty, clean.split(separator: "/", omittingEmptySubsequences: false)
                .allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw Self.invalid }
            if isDirectory {
                guard size == 0 else { throw Self.invalid }
            } else {
                expanded += size
                guard type != 4, expanded <= 512 << 20 else { throw Self.invalid }
                index[path] = Entry(range: start..<(start + stored), size: size, crc: crc, deflated: method == 8)
            }
            pos = next
        }
        guard pos == end else { throw Self.invalid }
        entries = index
        bytes = data
    }

    func read(_ path: String, limit: Int) throws -> Data {
        try Task.checkCancellation()
        guard let entry = entries[path], entry.size > 0, entry.size <= limit, entry.size <= OnlineAssetTransfer.maximum else {
            throw LibraryError("The requested file is missing from the archive, empty or too large.")
        }
        let result: Data
        if entry.deflated {
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
                throw Self.invalid
            }
            defer { inflateEnd(&stream) }
            var buffer = Data(count: entry.size)
            let status = bytes.withUnsafeBytes { raw in
                buffer.withUnsafeMutableBytes { out in
                    stream.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress?.advanced(by: entry.range.lowerBound))
                    stream.avail_in = uInt(entry.range.count)
                    stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(entry.size)
                    return inflate(&stream, Z_FINISH)
                }
            }
            guard status == Z_STREAM_END, stream.total_out == entry.size, stream.total_in == entry.range.count else {
                throw Self.invalid
            }
            result = buffer
        } else {
            result = bytes.subdata(in: entry.range)
        }
        let checksum = result.withUnsafeBytes { raw in
            crc32(0, raw.bindMemory(to: Bytef.self).baseAddress, uInt(raw.count))
        }
        guard checksum == entry.crc else { throw Self.invalid }
        return result
    }
}
