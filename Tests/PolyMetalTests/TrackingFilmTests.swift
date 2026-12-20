import XCTest
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

final class TrackingFilmTests: XCTestCase {
    func testPlanarStabilizationAndAnimatedFeather() throws {
        let lens = TrackingCamera(width:32,height:24,focal:28)
        let shift = SIMD2<Double>(3,1)
        var project = try TrackingProject(camera:lens,rate:RationalRate(24))
        let points: [SIMD2<Double>] = [[3,4],[25,3],[25,19],[4,20],[11,16]]
        for (i,p) in points.enumerated() {
            let marker = TrackingMarker(name:"P\(i)",samples:[.init(frame:0,pixel:p),.init(frame:1,pixel:p+shift)])
            project.markers.append(marker)
        }
        let warp = try TrackingWarp(project:project,reference:0,frame:1)
        XCTAssertLessThan(warp.rmsPixels,1e-9)
        let p = SIMD2<Double>(9.5,11.5)
        XCTAssertLessThan(simd_distance(try warp.map(p),p+shift),1e-9)
        let vertices: [SIMD2<Double>] = [[5,4],[17,4],[17,17],[5,17]]
        let other = vertices.map { $0 + SIMD2(3,0) }
        project.masks = [.init(name:"Door",reference:0,markerIDs:project.markers.map(\.id),
            shapes:[.init(frame:0,vertices:vertices,feather:1),
                    .init(frame:2,vertices:other,feather:3,opacity:0.5)])]
        let matte = try TrackingFilm.matte(project,frame:1)
        guard case .float(let alpha) = matte.channels["ViewLayer.Combined.A"] else { return XCTFail("Missing alpha") }
        XCTAssertEqual(alpha[10*32+9],0.375,accuracy:1e-6)
        XCTAssertEqual(alpha[10*32+13],0.75,accuracy:1e-6)
        XCTAssertEqual(alpha[10*32+5],0)
        XCTAssertEqual(matte.channels["ViewLayer.Mask.Z"],matte.channels["ViewLayer.Combined.A"])
        let stabilized = try TrackingFilm.stabilize(matte,warp:warp)
        guard case .float(let moved) = stabilized.channels["ViewLayer.Combined.A"] else { return XCTFail("Missing warped alpha") }
        XCTAssertEqual(moved[9*32+6],alpha[10*32+9],accuracy:1e-6)
        XCTAssertEqual(moved[9*32+31],0)
        let luma = try TrackingImage(film:stabilized)
        XCTAssertEqual(luma.luma[9*32+6],moved[9*32+6],accuracy:1e-6)
        project.markers[0].samples.removeLast()
        XCTAssertThrowsError(try TrackingFilm.matte(project,frame:1))
    }

    func testLensRectifyAndDistortShareCoordinates() throws {
        let lens = TrackingCamera(width:48,height:32,focal:38,principal:[23,17],radial:[-0.14,0.03])
        var source = LinearFilm(width:48,height:32)
        let pixels = (0..<(48*32)).map { i in SIMD4<Float>(Float(i%48)/48,Float(i/48)/32,1.5,1) }
        source.setRGBA("ViewLayer.Combined",pixels)
        let rectified = try TrackingFilm.rectify(source,camera:lens)
        let restored = try TrackingFilm.distortRender(rectified,camera:lens)
        guard case .float(let r) = restored.channels["ViewLayer.Combined.R"] else { return XCTFail("Missing lens output") }
        for y in 4..<28 { for x in 5..<43 {
            XCTAssertEqual(r[y*48+x],pixels[y*48+x].x,accuracy:0.0002)
        }}
    }
}
