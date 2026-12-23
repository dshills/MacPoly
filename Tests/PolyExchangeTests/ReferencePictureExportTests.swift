import Foundation
import PolyCore
import XCTest
@testable import PolyExchange

/// REF-04: reference pictures never leave the document through an exporter or a print check.
final class ReferencePictureExportTests: XCTestCase {
    private func scenes() throws -> (plain: DocumentSnapshot, marked: DocumentSnapshot) {
        let plain = DocumentSnapshot.makeDefault()
        var marked = plain
        let image = PolyCore.ImageResource(name: "SecretPlan.png", format: .png, width: 4, height: 4, encodedBytes: Data("secret plan".utf8))
        marked.images[image.id] = image
        marked.referencePictures = [ReferencePicture(name: "SecretPlan", imageID: image.id, position: SIMD3(50, 50, 50),
                                                     size: SIMD2(100, 100), depth: .inScene)]
        return (plain, marked)
    }

    func testEveryWrittenFormatIsUnchangedAndSaysSo() throws {
        let (plain, marked) = try scenes()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        var written = 0
        for format in ExchangeFormat.allCases where ExchangeRegistry.profile(format, direction: .write).available {
            var outputs: [[String: Data]] = []
            for (name, scene) in [("a", plain), ("b", marked)] {
                let folder = root.appendingPathComponent("\(format.rawValue)-\(name)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let check = ExchangeRegistry.preflight(format, snapshot: scene)
                guard !check.isBlocked else { continue }
                let report = try ExchangeRegistry.write(format, snapshot: scene, to: folder.appendingPathComponent("Scene.\(format.rawValue)"),
                                                        approved: check.requiredLossCodes)
                let noted = name == "b"
                XCTAssertEqual(check.informationalNotes.contains("Reference pictures stay in MacPoly."), noted, format.rawValue)
                XCTAssertEqual(report.informationalNotes.contains("Reference pictures stay in MacPoly."), noted, format.rawValue)
                var files: [String: Data] = [:]
                for path in try FileManager.default.subpathsOfDirectory(atPath: folder.path) {
                    let file = folder.appendingPathComponent(path)
                    guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
                    // glTF puts its files in a folder with a new name each time.
                    files[path.replacingOccurrences(of: "Assets-[-0-9A-F]+", with: "Assets", options: .regularExpression)] = try Data(contentsOf: file)
                }
                outputs.append(files)
            }
            XCTAssertEqual(ExchangeRegistry.preflight(format, snapshot: plain).requiredLossCodes,
                           ExchangeRegistry.preflight(format, snapshot: marked).requiredLossCodes, "No extra approval")
            guard outputs.count == 2 else { continue }
            written += 1
            XCTAssertEqual(outputs[0].keys.sorted(), outputs[1].keys.sorted(), format.rawValue)
            for (name, data) in outputs[1] {
                XCTAssertNil(data.range(of: Data("secret plan".utf8)), name)
                XCTAssertNil(data.range(of: Data("SecretPlan".utf8)), name)
                XCTAssertEqual(data.count, outputs[0][name]?.count, "\(format.rawValue) \(name)")
            }
        }
        XCTAssertGreaterThanOrEqual(written, 6)
    }

    func testDirectExportersWriteTheSameBytes() throws {
        let (plain, marked) = try scenes()
        let losses = Set(ExchangeRegistry.preflight(.glb, snapshot: plain).requiredLossCodes)
            .union(ExchangeRegistry.preflight(.obj, snapshot: plain).requiredLossCodes)
            .union(ExchangeRegistry.preflight(.usdz, snapshot: plain).requiredLossCodes)
        XCTAssertEqual(try GLBExporter.exportGLB(snapshot: plain, options: .init(approvedLosses: losses)).data,
                       try GLBExporter.exportGLB(snapshot: marked, options: .init(approvedLosses: losses)).data)
        XCTAssertEqual(try OBJExchange.exportOBJ(snapshot: plain, options: .init(approvedLosses: losses)).data,
                       try OBJExchange.exportOBJ(snapshot: marked, options: .init(approvedLosses: losses)).data)
        XCTAssertEqual(try USDExporter.exportUSDA(snapshot: plain, options: .init(approvedLosses: losses)).usdaString,
                       try USDExporter.exportUSDA(snapshot: marked, options: .init(approvedLosses: losses)).usdaString)
    }

    func testBlenderCopyNamesTheLossOnce() throws {
        let (plain, marked) = try scenes()
        let extra = BlendSave.preflight(snapshot: marked).losses.filter { !BlendSave.preflight(snapshot: plain).losses.contains($0) }
        XCTAssertEqual(extra, ["Reference pictures stay in MacPoly."])
    }

    func testPrintCheckIgnoresThem() throws {
        let (plain, marked) = try scenes()
        XCTAssertEqual(String(describing: STLExchange.analyze3DPrintReadiness(snapshot: plain)),
                       String(describing: STLExchange.analyze3DPrintReadiness(snapshot: marked)))
    }
}
