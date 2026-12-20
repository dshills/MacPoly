import XCTest
import PolyStorage
import PolyCore

final class TrackingStorageTests: XCTestCase {
    func testPlateResourceRequiresReaderAndRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".macpoly")
        defer { try? FileManager.default.removeItem(at:url) }
        var snapshot = DocumentSnapshot.makeEmpty()
        let old = try PackageWriter().write(snapshot:snapshot,to:url)
        XCTAssertFalse(old.manifest.requiredFeatures.contains("tracking.v1"))
        let marker = TrackingMarker(name:"handle",samples:[.init(frame:0,pixel:[13,7])])
        let mask = TrackingMask(name:"matte",reference:0,markerIDs:[marker.id],shapes:[
            .init(frame:0,vertices:[[6,5],[15,5],[14,8]])])
        let project = try TrackingProject(camera:.init(width:640,height:480,focal:517.5),
            rate:RationalRate(24_000,1001),sourceName:"plate.mov",markers:[marker],masks:[mask])
        snapshot.tracking = project
        let written = try PackageWriter().write(snapshot:snapshot,to:url)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("tracking.v1"))
        let reopened = try PackageReader().read(at:url).snapshot
        XCTAssertEqual(reopened.tracking,project)
        XCTAssertEqual(reopened.semanticHash(),snapshot.semanticHash())
        snapshot.tracking?.markers.removeAll()
        XCTAssertThrowsError(try PackageWriter().write(snapshot:snapshot,to:url))
        XCTAssertEqual(try PackageReader().read(at:url).snapshot.tracking,project)
    }
}
