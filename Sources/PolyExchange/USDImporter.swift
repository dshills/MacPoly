import Foundation
import PolyCore

// MARK: - V2.0 Native Pure-Swift USD (.usda) & Apple Quick Look (.usdz) Importer

public struct USDImportResult: Sendable {
    public let snapshot: DocumentSnapshot
    public let importedObjectCount: Int
    public let importedMeshCount: Int
    public let importedMaterialCount: Int
    public let importedImageCount: Int
    public let warnings: [String]
    /// Composed USD prim paths used for replacement, independent of displayName.
    var authoredNames: [ObjectID: String] = [:]
    /// A moving parent can place the mesh through its skeleton alone.
    var authoredParents: [ObjectID: ObjectID] = [:]
    /// Parts of the file that come in several versions.
    public var variants: [SceneVariant] = []
}

public enum USDImporter {

    /// Reads a `.usdz` archive, a binary layer or a text layer that needs no other files.
    public static func importUSD(data: Data, name: String = "Imported USD", variants: [String: String] = [:]) throws -> USDImportResult {
        if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return try importUSDZ(data: data, name: name, variants: variants) }
        guard data.starts(with: "PXR-USDC".utf8) || data.starts(with: "#usda".utf8) else {
            throw ExchangeError.invalidInput("This is not a USD file.")
        }
        return try USDLayerExchange.compose(data, at: URL(fileURLWithPath: "/Stage.usd"), files: nil, name: name, variants: variants)
    }

    /// The first layer in the archive is the scene. It may use other files inside the archive and none outside.
    public static func importUSDZ(data: Data, name: String = "Imported USDZ", variants: [String: String] = [:]) throws -> USDImportResult {
        let (files, order) = try extractUncompressedZIP(data: data)
        guard let main = order.first(where: { ["usd", "usda", "usdc"].contains(($0 as NSString).pathExtension.lowercased()) }), let layer = files[main] else {
            throw ExchangeError.invalidInput("The USDZ archive has no USD scene in it.")
        }
        return try USDLayerExchange.compose(layer, at: URL(fileURLWithPath: "/" + main), files: .archive(files), name: name, variants: variants)
    }

    // MARK: - Uncompressed ZIP Reader (USDZ Spec)

    private static func extractUncompressedZIP(data source: Data) throws -> (files: [String: Data], order: [String]) {
        let data = source.startIndex == 0 ? source : Data(source)
        var order: [String] = []
        var result: [String: Data] = [:]
        var offset = 0
        let total = data.count

        func readU16(_ pos: Int) -> UInt16 {
            UInt16(data[pos]) | (UInt16(data[pos + 1]) << 8)
        }
        func readU32(_ pos: Int) -> UInt32 {
            UInt32(data[pos])
                | (UInt32(data[pos + 1]) << 8)
                | (UInt32(data[pos + 2]) << 16)
                | (UInt32(data[pos + 3]) << 24)
        }

        while offset + 30 <= total {
            let sig = readU32(offset)
            if sig == 0x0201_4B50 || sig == 0x0605_4B50 {
                break // Reached Central Directory or EOCD
            }
            guard sig == 0x0403_4B50 else {
                throw ExchangeError.invalidInput("Invalid ZIP local header signature at offset \(offset).")
            }
            let compMethod = readU16(offset + 8)
            let compSize = Int(readU32(offset + 18))
            let nameLen = Int(readU16(offset + 26))
            let extraLen = Int(readU16(offset + 28))
            let nameStart = offset + 30
            let dataStart = nameStart + nameLen + extraLen
            let dataEnd = dataStart + compSize
            guard dataEnd <= total else {
                throw ExchangeError.invalidInput("Truncated ZIP entry at offset \(offset).")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let payload = data.subdata(in: dataStart..<dataEnd)
            guard let fileName = String(data: nameData, encoding: .utf8), !fileName.contains("\\"),
                  fileName.split(separator: "/", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." }),
                  result[fileName] == nil, result.count < 4096, compMethod == 0,
                  readU16(offset + 6) & 9 == 0, Int(readU32(offset + 22)) == compSize,
                  USDZArchiveWriter.computeCRC32(payload) == readU32(offset + 14) else {
                throw ExchangeError.invalidInput("Invalid, compressed or damaged USDZ entry.")
            }
            result[fileName] = payload
            order.append(fileName)
            offset = dataEnd
        }
        return (result, order)
    }
}
