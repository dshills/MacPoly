import Foundation
import PolyCore
import PolyExchange
import XCTest

final class AdditionalExchangeTests: XCTestCase {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func reflected() throws -> (DocumentSnapshot,SelectionState) {
        var snapshot = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(snapshot.defaultInitialSelection.activeObjectID)
        var parent = SceneObject(id: ObjectID(),name: "Reflected", collectionID: snapshot.rootCollectionID, kind: .empty)
        parent.transform.translation = .init(2,4,-3)
        parent.transform.scale = .init(-0.5,1,1.5)
        snapshot.objects[parent.id] = parent
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(parent.id)
        snapshot.objectOrder.append(parent.id)
        snapshot.objects[id]?.parentID = parent.id
        return (snapshot,SelectionState(selectedObjectIDs: [parent.id]))
    }

    func testReflectedSelectionAndAtomicWrite() throws {
        try withFolder { root in
            let (snapshot, selection) = try reflected()
            for format in [ExchangeFormat.stl,.ply,.fbx,.svg] {
                let url = root.appendingPathComponent("reflected file.\(format.rawValue)")
                let sentinel = Data("existing result".utf8)
                try sentinel.write(to: url)
                let report = AdditionalExchange.preflight(format, snapshot: snapshot, selection: selection, frame: 1)
                XCTAssertFalse(report.isBlocked)
                // FBX keeps the hierarchy but reduces the material.
                XCTAssertEqual(report.requiredLossCodes, format == .fbx ? [.materials] : [.hierarchy,.materials])
                XCTAssertThrowsError(try AdditionalExchange.write(format, snapshot: snapshot, to: url,
                    selection: selection, frame: 1, approved: [], overwrite: true))
                XCTAssertEqual(try Data(contentsOf: url),sentinel)
                XCTAssertThrowsError(try AdditionalExchange.write(format, snapshot: snapshot, to: url, selection: selection,
                    frame: 1, approved: report.requiredLossCodes))
                XCTAssertEqual(try Data(contentsOf: url),sentinel)
                _ = try AdditionalExchange.write(format,snapshot: snapshot,to: url,selection: selection,frame: 1,
                                                 approved: report.requiredLossCodes,overwrite: true)
                let result = try AdditionalExchange.read(format,from: url,authorizedRoot: nil)
                XCTAssertFalse(result.isPartialPreview)
                XCTAssertEqual(result.bounds.min, SIMD3(1.5,3,format == .svg ? 0 : -4.5))
                XCTAssertEqual(result.bounds.max, SIMD3(2.5,5,format == .svg ? 0 : -1.5))
                let mesh = try XCTUnwrap(result.snapshot.meshes.values.first)
                if format != .svg {
                    XCTAssertTrue(try mesh.inspect().get().isWatertight)
                    // FBX keeps the mirrored parent, so its mesh is still unscaled.
                    let id = try XCTUnwrap(result.snapshot.objects.values.first { $0.kind.meshData != nil }?.id)
                    let scale = abs(result.snapshot.worldMatrix(objectID: id).upperLeft3x3.determinant)
                    XCTAssertEqual(mesh.signedVolume * scale,6,accuracy:1e-6)
                }
            }
        }
    }

    func testRestrictedASCIIAndLinearPaths() throws {
        try withFolder { root in
            let examples: [(ExchangeFormat,String)] = [
                (.stl,"solid x\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1000 0 0\nvertex 0 1000 0\nendloop\nendfacet\nendsolid x\n"),
                (.ply,"ply\nformat ascii 1.0\nelement vertex 3\nproperty double z\nproperty float x\nproperty float y\nproperty uchar red\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n0 0 0 255\n0 1 0 0\n0 0 1 0\n3 0 1 2\n"),
                (.svg,"<svg width='100cm' height='100cm' viewBox='0 -1 1 1'><g><path d='M0 0 h1 L0 -1 Z'/></g></svg>")]
            for (type,text) in examples {
                let url = root.appendingPathComponent("case.\(type.rawValue)")
                try Data(text.utf8).write(to: url)
                let result = try AdditionalExchange.read(type,from: url,authorizedRoot: nil)
                XCTAssertEqual(result.bounds.min,.zero)
                XCTAssertEqual(result.bounds.max,SIMD3(1,1,0))
            }
        }
    }

    func testInvalidCountsNumbersPathsAndReferences() throws {
        try withFolder { root in
            let cases: [(ExchangeFormat,String)] = [
                (.stl,"solid bad\nfacet normal 0 0 1\nouter loop\nvertex inf 0 0\nvertex 1 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid bad"),
                (.ply,"ply\nformat binary_little_endian 1.0\nelement vertex 2147483647\nend_header\n"),
                (.abc,"unsupported HDF"),
                (.fbx,"Kaydara FBX Binary  \0\u{1a}\0"),
                (.svg,"<!DOCTYPE svg SYSTEM 'file:///untrusted'><svg><rect width='10' height='10'/></svg>"),
                (.svg,"<svg><image href='../no.png'/></svg>"),
                (.svg,"<svg><path d='M0 0 L10 10 Z'/></svg>"),
                (.svg,"<svg><script>unknown()</script></svg>")]
            for (type,text) in cases {
                let url = root.appendingPathComponent("invalid.\(type.rawValue)")
                let data = Data(text.utf8)
                try data.write(to: url)
                XCTAssertThrowsError(try AdditionalExchange.read(type,from: url,authorizedRoot: root))
                XCTAssertEqual(try Data(contentsOf: url),data)
            }
            let (snapshot,selection) = try reflected()
            XCTAssertTrue(AdditionalExchange.preflight(.vdb,snapshot: snapshot,selection: selection,frame: 0).isBlocked)
            XCTAssertTrue(AdditionalExchange.preflight(.ply,snapshot: snapshot,selection: SelectionState(),frame: 0).isBlocked)
        }
    }

    func testOutOfRangeCompressedFBXArraysAreRejected() throws {
        try withFolder { root in
            let url = root.appendingPathComponent("compressed.fbx")
            let (snapshot,selection) = try reflected()
            _ = try AdditionalExchange.write(.fbx,snapshot:snapshot,to:url,selection:selection,
                                             frame:nil,approved:Set(ExchangeLossCode.allCases))
            var bytes = try Data(contentsOf:url)
            let marker = try XCTUnwrap(bytes.range(of:Data("Verticesd".utf8))).upperBound
            bytes[marker+4] = 1
            try bytes.write(to:url)
            XCTAssertThrowsError(try AdditionalExchange.read(.fbx,from:url,authorizedRoot:nil))
            bytes.replaceSubrange(marker..<(marker+4),with:[255,255,255,255])
            try bytes.write(to:url)
            XCTAssertThrowsError(try AdditionalExchange.read(.fbx,from:url,authorizedRoot:nil))
        }
    }
}

extension AdditionalExchangeTests {
    func testPrintScaleAndLosslessTriangle() throws {
        try withFolder { root in
            let input = root.appendingPathComponent("input.stl")
            try Data("solid x\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 1000 0 0\nvertex 0 1000 0\nendloop\nendfacet\nendsolid x\n".utf8).write(to:input)
            var doc = try AdditionalExchange.read(.stl,from:input,authorizedRoot:nil).snapshot
            doc.environment.preset = .transparent
            let report = STLExchange.preflight(snapshot:doc)
            XCTAssertTrue(report.requiredLossCodes.isEmpty,"\(report.losses)")
            let destination = root.appendingPathComponent("print.stl")
            let options = STLExportOptions(unitScale:40,ascii:true)
            let ascii = try STLExchange.exportSTL(snapshot:doc,to:destination,options:options)
            XCTAssertTrue(ascii.isASCII)
            let imported = try STLExchange.importSTL(from:destination,unitScale:1/40)
            XCTAssertEqual(imported.mesh.bounds.max, SIMD3(1,1,0))
            XCTAssertEqual(imported.triangleCount, 1)
            let original = try Data(contentsOf:destination)
            let reflected = try self.reflected().0
            XCTAssertThrowsError(try STLExchange.exportSTL(snapshot:reflected,to:destination,options:.init(overwrite:true)))
            XCTAssertEqual(try Data(contentsOf:destination),original)
            let approved = STLExportOptions(approvedLosses:Set(ExchangeLossCode.allCases),overwrite:true)
            let binary = try STLExchange.exportSTL(snapshot:reflected,to:destination,options:approved)
            XCTAssertEqual(binary.triangleCount,12)
            XCTAssertEqual(try STLExchange.importSTL(from:destination).mesh.signedVolume,6,accuracy:1e-5)
            var damaged = try Data(contentsOf:destination)
            damaged.replaceSubrange(96..<100,with:[0,0,128,127])
            try damaged.write(to:destination)
            XCTAssertThrowsError(try STLExchange.importSTL(from:destination))
        }
    }
}
