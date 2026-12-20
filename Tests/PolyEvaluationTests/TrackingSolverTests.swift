import XCTest
import simd
import PolyCore
import PolyEvaluation

final class TrackingSolverTests: XCTestCase {
    private func survey(poses: [Transform], lens: TrackingCamera) throws -> TrackingProject {
        var shot = try TrackingProject(camera:lens,rate:RationalRate(24_000,1001))
        for i in 0..<20 {
            let depth = 3 + 0.75 * Double(i%4)
            let point = SIMD3(Double(i%5-2)*0.65,(Double(i/5)-1.5)*0.7,-depth)
            var marker = TrackingMarker(name:"L\(i)",position:point,heldOut:i%6==0)
            for (frame,pose) in poses.enumerated() {
                let p = try lens.project(point,pose:pose)
                marker.put(.init(frame:frame,pixel:[p.x,p.y]))
            }
            shot.markers.append(marker)
        }
        return shot
    }

    func testSurveyedLensCameraMotionAndUndo() throws {
        let lens = TrackingCamera(width:640,height:480,focal:520,principal:[318,238],radial:[-0.12,0.03])
        let poses = [Transform.identity,Transform(translation:[0.16,-0.02,0.05],rotation:Quatd(axis:[0,1,0],angleDegrees:3))]
        var project = try survey(poses:poses,lens:lens)
        project.camera = .init(width:640,height:480,focal:450)
        let fitted = try TrackingSolver.calibrate(project,frame:0,pose:.identity)
        XCTAssertEqual(fitted.focal,lens.focal,accuracy:1e-7)
        XCTAssertLessThan(simd_distance(fitted.principal,lens.principal),1e-7)
        XCTAssertLessThan(simd_distance(fitted.radial,lens.radial),1e-7)
        project.camera = fitted
        let solution = try TrackingSolver.solve(project,frames:0...1)
        XCTAssertLessThan(simd_distance(solution[1].transform.translation,poses[1].translation),1e-7)
        XCTAssertLessThan(try XCTUnwrap(solution[1].heldOutErrors.max()),1e-6)
        let point = SIMD3<Double>(0.5,0.3,-3.5)
        let pixel = try fitted.project(point,pose:poses[1])
        let restored = try fitted.unproject(pixel,pose:poses[1])
        XCTAssertLessThan(simd_distance(restored,point),1e-8)

        let snapshot = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot:snapshot)
        let command = try TrackingSolver.command(project,solution:solution,snapshot:snapshot)
        XCTAssertTrue(history.commit(command:command).isCommitted)
        let doc = history.currentSnapshot
        let clip = try XCTUnwrap(doc.renderSettings.activeClipID)
        XCTAssertEqual(doc.clips[clip]?.action?.frameRate,project.rate)
        let packet = SceneEvaluator().evaluate(snapshot:doc,frame:1)
        let transformed = packet.activeCamera.viewProjMatrix * SIMD4(point,1)
        let native = SIMD2(transformed.x/transformed.w * 320 + 320,240 - transformed.y/transformed.w * 240)
        let rectified = fitted.center + fitted.focal * (try fitted.normalized([pixel.x,pixel.y]))
        XCTAssertLessThan(simd_distance(native,rectified),1e-6)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),snapshot.semanticHash())
    }

    func testObjectMotionAndUnderconstrainedSolve() throws {
        let lens = TrackingCamera(width:640,height:480,focal:520)
        let translation = SIMD3<Double>(0.1,0.05,0)
        var shot = try survey(poses:[.identity,Transform(translation:-translation)],lens:lens)
        let poses = try TrackingSolver.solve(shot,frames:0...1,objectInitial:.identity)
        XCTAssertLessThan(simd_distance(poses[1].transform.translation,translation),1e-6)
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let command = try TrackingSolver.command(shot,solution:poses,snapshot:doc,objectID:id)
        let history = TransactionHistory(initialSnapshot:doc)
        XCTAssertTrue(history.commit(command:command).isCommitted)
        let packet = SceneEvaluator().evaluate(snapshot:history.currentSnapshot,frame:1)
        let world = try XCTUnwrap(packet.worldMatrices[id])
        XCTAssertLessThan(simd_distance(world.columns.3,SIMD4(translation,1)),1e-6)
        for i in shot.markers.indices { shot.markers[i].position = [0,0,-4] }
        XCTAssertThrowsError(try TrackingSolver.solve(shot,frames:0...1)) { error in
            XCTAssertTrue(error.localizedDescription.lowercased().contains("underconstrained"))
        }
        shot.markers.removeLast(16)
        XCTAssertThrowsError(try TrackingSolver.solve(shot,frames:0...1))
    }

    func testFixedTemplateRejectsOcclusionAndReacquires() throws {
        func plate(_ x: Double?) throws -> TrackingImage {
            var values = [Float](repeating:0.1,count:80*60)
            if let x {
                for y in 20...40 {
                    for i in 26...53 {
                        let d = simd_distance_squared(SIMD2(Double(i),Double(y)),SIMD2(x,30))
                        values[y*80+i] += Float(exp(-d/7))
                    }
                }
            }
            return try TrackingImage(width:80,height:60,luma:values)
        }
        var project = try TrackingProject(camera:.init(width:80,height:60,focal:80),rate:RationalRate(24))
        project.markers = [.init(name:"corner",samples:[.init(frame:0,pixel:[39.5,30.5])])]
        let first = try plate(39)
        for (frame,x) in [Double?(40.3),nil,42.9].enumerated() {
            let count = try plate(x).track(&project,template:first,reference:0,frame:frame+1)
            XCTAssertEqual(count,x == nil ? 0 : 1)
        }
        XCTAssertNil(project.markers[0].sample(at:2))
        let final = try XCTUnwrap(project.markers[0].sample(at:3))
        XCTAssertEqual(final.pixel.x,43.4,accuracy:0.05)
    }
}
