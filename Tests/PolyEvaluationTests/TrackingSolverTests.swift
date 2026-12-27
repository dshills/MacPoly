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

extension TrackingSolverTests {
    private static let window = 11...22

    /// A calibrated, static scene. Only the test knows the camera path and
    /// depths. Use a nonzero start frame to catch indexing and timing errors.
    private func handheld(baseline: Double = 0.75, planar: Bool = false) throws -> TrackingProject {
        let lens = TrackingCamera(width:1280,height:720,focal:960,principal:[644,357],radial:[-0.045,0.008])
        var project = try TrackingProject(camera:lens,rate:RationalRate(24_000,1001))
        for i in 0..<48 {
            let depth = planar ? 6.0 : 3.5 + Double((i*i+7*i+13)%23)*0.27
            let x = (Double(i%8)-3.5)*0.09, y = (Double(i/8)-2.5)*0.08
            let point = SIMD3(x*depth,y*depth,-depth)
            var marker = TrackingMarker(name:"T\(i)",heldOut:i >= 40)
            for frame in Self.window {
                let t = Double(frame-11)/11
                let center = SIMD3(t,0.04*sin(2*Double.pi*t),0.03*sin(Double.pi*t))*baseline
                let rotation = Quatd(axis:[0,1,0],angleDegrees:4*t)
                let pixel = try lens.project(point,pose:Transform(translation:center,rotation:rotation))
                marker.put(.init(frame:frame,pixel:[pixel.x,pixel.y]))
            }
            project.markers.append(marker)
        }
        return project
    }

    func testUnsurveyedCameraGaugeValidationAndUndo() throws {
        var project = try handheld()
        let anchor = Transform(translation:[4,-7,2],rotation:Quatd(axis:[1,2,-1],angleDegrees:36))
        project.initialCamera = anchor
        let before = try project.encoded()
        XCTAssertThrowsError(try TrackingSolver.solve(project,frames:Self.window))
        let result = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertEqual(result.poses.map(\.frame),Array(Self.window))
        XCTAssertEqual(result.poses.first?.transform,anchor)
        XCTAssertEqual(result.points.count,40)
        XCTAssertEqual(result.epipolarInliers,40)
        XCTAssertEqual(result.rejectedSamples,0)
        XCTAssertEqual(result.skippedTracks,0)
        XCTAssertGreaterThan(result.medianParallaxDegrees,1.5)
        let end = try XCTUnwrap(result.poses.last?.transform)
        XCTAssertLessThan(simd_distance(end.translation,anchor.translation + anchor.rotation.rotate([1,0,0])),1e-7)
        let expected = anchor.rotation * Quatd(axis:[0,1,0],angleDegrees:4)
        XCTAssertEqual(abs(Quatd.dot(end.rotation,expected)),1,accuracy:1e-9)
        let errors = result.poses.flatMap(\.heldOutErrors)
        XCTAssertEqual(errors.count,80)
        XCTAssertLessThan(try XCTUnwrap(errors.max()),1e-5)
        XCTAssertEqual(result.unscoredHeldOutTracks,0)
        for pose in result.poses {
            XCTAssertEqual(pose.inliers,40)
            XCTAssertEqual(pose.heldOutErrors.count,(12...21).contains(pose.frame) ? 8 : 0)
            for marker in project.markers where !marker.heldOut {
                let point = try XCTUnwrap(result.points[marker.id])
                let p = try project.camera.project(point,pose:pose.transform)
                let observed = try XCTUnwrap(marker.sample(at:pose.frame))
                XCTAssertLessThan(simd_distance(SIMD2(p.x,p.y),observed.pixel),1e-5)
            }
        }
        let start = DocumentSnapshot.makeEmpty()
        let history = TransactionHistory(initialSnapshot:start)
        let command = try TrackingSolver.command(project,solution:result.poses,snapshot:start)
        XCTAssertTrue(history.commit(command:command).isCommitted)
        let doc = history.currentSnapshot
        XCTAssertEqual(try project.encoded(),before)
        XCTAssertEqual(doc.tracking,project)
        let clip = try XCTUnwrap(doc.clips[try XCTUnwrap(doc.renderSettings.activeClipID)])
        XCTAssertEqual(clip.action?.frameRate,project.rate)
        XCTAssertEqual(clip.tracks.count,2)
        for track in clip.tracks {
            XCTAssertEqual(track.keyframes.map(\.tick),Self.window.map { project.rate.ticks(at:Int64($0)) })
        }
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),start.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),doc.semanticHash())
    }

    func testUnsurveyedOcclusionsOutliersAndHeldOutIsolation() throws {
        var project = try handheld()
        // Two incomplete endpoint tracks, two bad matches in the seed and
        // one bad middle observation, all without a confidence hint.
        project.markers[0].samples.removeFirst()
        project.markers[1].samples.removeLast()
        project.markers[2].samples[0].pixel += [42,-29]
        project.markers[3].samples[11].pixel += [-31,44]
        project.markers[4].samples[5].pixel += [36,21]
        for i in 5..<15 { project.markers[i].samples.removeSubrange(3...6) }
        let result = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertEqual(result.commonTracks,38)
        XCTAssertEqual(result.points.count,36)
        XCTAssertEqual(result.skippedTracks,4)
        XCTAssertEqual(result.rejectedSamples,1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(result.poses.map(\.inliers).min()),25)
        let errors = result.poses.flatMap(\.heldOutErrors).sorted()
        XCTAssertEqual(errors.count,80)
        XCTAssertLessThan(try XCTUnwrap(errors.dropFirst(75).first),1.2)
        XCTAssertEqual(try TrackingSolver.solveUnsurveyed(project,frames:Self.window),result)

        project.markers[40].samples.removeFirst()
        project.markers[41].samples[4].pixel += [200,100]
        project.markers[42].position = [1,0,10]
        project.markers[43].enabled = false
        project.markers[5].put(.init(frame:15,pixel:[999,999],confidence:0))
        let changed = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertEqual(changed.poses.map(\.transform),result.poses.map(\.transform))
        XCTAssertEqual(changed.points,result.points)
        XCTAssertEqual(changed.unscoredHeldOutTracks,1)
        XCTAssertEqual(changed.poses.flatMap(\.heldOutErrors).count,60)
        XCTAssertGreaterThan(try XCTUnwrap(changed.poses.flatMap(\.heldOutErrors).max()),200)
        project.markers.removeAll(where:\.heldOut)
        let blind = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertEqual(blind.poses.map(\.transform),result.poses.map(\.transform))
        XCTAssertEqual(blind.points,result.points)
        XCTAssertTrue(blind.poses.flatMap(\.heldOutErrors).isEmpty)
    }

    func testUnsurveyedTrackDiagnosticsAlongEpipolarJump() throws {
        // Reduce the 606073 P011 failure to a horizontal endpoint baseline.
        // A depth change explains the endpoint pair but not the middle frames.
        var project = try handheld()
        project.initialCamera = Transform(translation:[4,-7,2],rotation:Quatd(axis:[1,2,-1],angleDegrees:36))
        let clean = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertTrue(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:clean).isEmpty)
        let lens = project.camera
        let ray = try lens.normalized(project.markers[11].samples[0].pixel)
        project.markers[11].samples[0].pixel = lens.distorted(ray + SIMD2(24.6/lens.focal,0))
        let suspect = project.markers[11]
        let before = try project.encoded()
        let fit = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        let warnings = try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit)
        XCTAssertEqual(warnings.map(\.markerID),[suspect.id])
        let warning = try XCTUnwrap(warnings.first)
        XCTAssertTrue(warning.contributed)
        XCTAssertEqual(warning.assessment,.suspectEndpoint(frame:11))
        XCTAssertEqual(warning.sampleCount,12)
        XCTAssertEqual(warning.fittedInliers,3)
        XCTAssertGreaterThan(try XCTUnwrap(warning.fittedMedianPixels),9)
        XCTAssertEqual(warning.interiorInliers,10)
        XCTAssertLessThan(try XCTUnwrap(warning.interiorMedianPixels),1)
        let ends = try XCTUnwrap(warning.endpointResidualsPixels)
        XCTAssertGreaterThan(ends.x,22)
        XCTAssertLessThan(ends.y,1)
        XCTAssertEqual(try project.encoded(),before)
        XCTAssertEqual(try TrackingSolver.solveUnsurveyed(project,frames:Self.window),fit)

        project.markers.reverse()
        XCTAssertEqual(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit),warnings)
        let reversed = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        let reordered = try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:reversed)
        XCTAssertEqual(reordered.map(\.markerID),[suspect.id])
        XCTAssertEqual(reordered.first?.assessment,warning.assessment)
        XCTAssertEqual(reordered.first?.contributed,true)
    }

    func testUnsurveyedTrackDiagnosticsExcludedAndAmbiguous() throws {
        var p = try handheld()
        p.markers[0].samples[0].pixel += [42,-29]
        p.markers[1].samples[11].pixel += [-31,44]
        p.markers[2].samples[0].pixel += [0,-25]
        p.markers[2].samples[11].pixel += [0,25]
        p.markers[3].samples[0].confidence = 0
        p.markers[3].samples[11].pixel += [0,25]
        p.markers[4].samples[0].pixel += [0,25]
        p.markers[4].enabled = false
        p.markers[40].samples[11].pixel += [0,25]
        p.markers[5].put(.init(frame:10,pixel:[10,10]))
        p.markers[5].put(.init(frame:23,pixel:[10,10]))
        let fit = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let warnings = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit)
        let byID = Dictionary(uniqueKeysWithValues:warnings.map { ($0.markerID,$0) })
        XCTAssertEqual(warnings.count,3)
        XCTAssertEqual(byID[p.markers[0].id]?.assessment,.suspectEndpoint(frame:11))
        XCTAssertEqual(byID[p.markers[1].id]?.assessment,.suspectEndpoint(frame:22))
        XCTAssertEqual(byID[p.markers[2].id]?.assessment,.bothEndpointsDisagree)
        for warning in warnings {
            XCTAssertNil(fit.points[warning.markerID])
            XCTAssertFalse(warning.contributed)
            XCTAssertNil(warning.fittedInliers)
            XCTAssertNil(warning.fittedMedianPixels)
            XCTAssertEqual(warning.interiorInliers,10)
            XCTAssertNotNil(warning.endpointResidualsPixels)
        }
        p.markers[4].samples[0].pixel += [20,20]
        p.markers[40].samples[11].pixel += [20,20]
        XCTAssertEqual(try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit),warnings)
        p.markers[5].heldOut = true
        XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit))
    }

    func testUnsurveyedTrackDiagnosticsMatchTrainingInputs() throws {
        var project = try handheld()
        project.markers[0].samples[0].pixel += [42,-29] // Excluded endpoint pair.
        project.markers[1].samples.removeLast()         // Incomplete training track.
        project.markers[3].samples[4].confidence = 0
        let fit = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        XCTAssertNil(fit.points[project.markers[0].id])
        XCTAssertNil(fit.points[project.markers[1].id])
        let original = try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit)
        XCTAssertEqual(original.map(\.markerID),[project.markers[0].id])

        func rejects(file: StaticString = #filePath, line: UInt = #line, _ edit: (inout TrackingProject) -> Void) {
            var changed = project
            edit(&changed)
            XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(changed,solution:fit),
                                 file:file,line:line) { error in
                XCTAssertTrue(error is TrackingError,file:file,line:line)
            }
        }
        rejects { $0.camera.focal *= 1.05 }
        rejects { $0.camera.principal.x += 1 }
        rejects { $0.camera.radial.y += 0.001 }
        rejects { $0.initialCamera.translation.x += 1 }
        rejects { $0.markers[0].samples[0].pixel -= [42,-29] }
        rejects { $0.markers[2].samples[11].pixel.y += 1 }
        rejects { $0.markers[2].samples[4].confidence = 1.0.nextDown }
        rejects { $0.markers.remove(at:1) }
        rejects { p in
            let skipped = p.markers[1]
            p.markers[1] = TrackingMarker(name:skipped.name,samples:skipped.samples)
        }

        // An edit to a skipped track leaves the reconstruction equal, but
        // each solution must retain its own inputs for diagnostic review.
        var changed = project
        changed.markers[1].samples[1].pixel.x += 1
        let revised = try TrackingSolver.solveUnsurveyed(changed,frames:Self.window)
        XCTAssertEqual(revised,fit)
        XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(changed,solution:fit))
        XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:revised))
        XCTAssertEqual(try TrackingSolver.unsurveyedTrackDiagnostics(changed,solution:revised),original)

        project.markers[3].samples[4].pixel.x += 50 // Zero confidence.
        project.markers[3].put(.init(frame:23,pixel:[10,10]))
        project.markers[40].samples[0].pixel.y += 50 // Held out.
        project.markers[0].name = "Renamed"
        project.markers.reverse()
        XCTAssertEqual(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit,frames:Self.window),original)
    }

    func testUnsurveyedTrackDiagnosticsMatchRequestedFrames() throws {
        let project = try handheld()
        let fit = try TrackingSolver.solveUnsurveyed(project,frames:Self.window)
        for range in [12...22,11...21,10...22,Int.min...Int.max] {
            XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit,frames:range)) {
                XCTAssertTrue($0 is TrackingError)
            }
        }
        XCTAssertEqual(try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit,frames:Self.window),
                       try TrackingSolver.unsurveyedTrackDiagnostics(project,solution:fit))
    }

    func testUnsurveyedTrackDiagnosticsRequireInteriorSupport() throws {
        var p = try handheld()
        let lens = p.camera
        let ray = try lens.normalized(p.markers[11].samples[0].pixel)
        p.markers[11].samples[0].pixel = lens.distorted(ray + SIMD2(24.6/lens.focal,0))
        for i in 6...10 { p.markers[11].samples[i].confidence = 0 }
        let fit = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let warnings = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit)
        XCTAssertEqual(warnings.map(\.markerID),[p.markers[11].id])
        let sparse = try XCTUnwrap(warnings.first)
        XCTAssertEqual(sparse.interiorSampleCount,5)
        XCTAssertEqual(sparse.assessment,.insufficientInterior)
        XCTAssertNil(sparse.endpointResidualsPixels)
        XCTAssertNil(sparse.interiorInliers)
        XCTAssertNil(sparse.interiorMedianPixels)

        p.markers[11].samples[6].confidence = 1
        XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit))
        let enough = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let supported = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:enough)
        XCTAssertEqual(supported.first?.interiorInliers,6)
        XCTAssertEqual(supported.first?.assessment,.suspectEndpoint(frame:11))
    }

    func testUnsurveyedTrackDiagnosticsRequireConsensus() throws {
        var p = try handheld()
        // A track supported exactly half the time is outside the warning gate.
        for i in 1...6 { p.markers[0].samples[i].pixel.y += 25 }
        // Symmetric pairs point to different heights. None has a majority.
        for i in 1...10 { p.markers[1].samples[i].pixel.y += 18 * Double(min(i,11-i)) }
        let fit = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let warnings = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:fit)
        XCTAssertEqual(warnings.map(\.markerID),[p.markers[1].id])
        let split = try XCTUnwrap(warnings.first)
        XCTAssertEqual(split.assessment,.noConsensus)
        XCTAssertLessThanOrEqual(try XCTUnwrap(split.interiorInliers),5)
        XCTAssertNil(split.endpointResidualsPixels)

        // The endpoints have parallax but the interior cameras are stationary.
        p = try handheld()
        for j in p.markers.indices {
            let pixel = p.markers[j == 0 ? 1 : j].samples[5].pixel
            for i in 1...10 { p.markers[j].samples[i].pixel = pixel }
        }
        let stationary = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let weak = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:stationary)
        XCTAssertEqual(weak.map(\.markerID),[p.markers[0].id])
        XCTAssertEqual(weak.first?.assessment,.weakGeometry)
        XCTAssertNil(weak.first?.endpointResidualsPixels)
    }

    func testUnsurveyedRejectsWeakGeometryAndRecovers() throws {
        func refuses(_ p: TrackingProject, _ reason: String) {
            XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(p,frames:Self.window)) { error in
                XCTAssertTrue(error is TrackingError && error.localizedDescription.contains(reason),"\(error)")
            }
        }
        refuses(try handheld(baseline:0),"Rotation")
        refuses(try handheld(baseline:0.003),"parallax")
        refuses(try handheld(planar:true),"plane")
        let valid = try handheld()
        var p = valid
        p.camera.focal = .nan
        refuses(p,"calibration")
        p = valid
        p.markers[0].position = [1,0,-4]
        refuses(p,"surveyed")
        p = valid
        for i in 15..<40 { p.markers[i].samples[0].confidence = 0 }
        refuses(p,"16")
        for count in [0,5,11,12] {
            p = valid
            for i in count..<40 { p.markers[i].samples[6].confidence = 0 }
            if count < 12 {
                refuses(p,"Frame 17 has \(count) reliable reconstructed markers")
            } else {
                let fit = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
                XCTAssertEqual(fit.poses[6].inliers,12)
            }
        }
        p.markers[0].samples[6].pixel += [50,40]
        refuses(p,"Frame 17 has 11 reliable reconstructed markers")
        p = valid
        for i in p.markers.indices {
            p.markers[i].samples[0].pixel = [Double(i)*12,357]
            p.markers[i].samples[11].pixel = [Double(i)*11,357]
        }
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(p,frames:Self.window))
        for i in p.markers.indices { p.markers[i].samples = valid.markers[0].samples }
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(p,frames:Self.window))
        XCTAssertEqual(try TrackingSolver.solveUnsurveyed(valid,frames:Self.window).poses.count,12)
    }

    func testUnsurveyedSignalPlaneAfterDisablingOneMarker() throws {
        struct Scene: Decodable { let tracking: TrackingProject }
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("docs/milestones/P13-Signal/Signal.macpoly/scene.json")
        var project = try JSONDecoder().decode(Scene.self,from:Data(contentsOf:file)).tracking
        for i in project.markers.indices {
            project.markers[i].position = nil
            project.markers[i].heldOut = project.markers[i].name == "Star 13"
        }
        let saved = project.markers
        var orders = [saved]
        for i in [9,15] {
            var swapped = saved
            swapped.swapAt(i-1,i)
            orders.append(swapped)
        }
        orders.append(Array(saved.reversed()))
        for seed in [UInt64(17),42,271828,271829] {
            var state = seed, shuffled = saved
            for i in (1..<shuffled.count).reversed() {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                shuffled.swapAt(i,Int((state >> 32) % UInt64(i+1)))
            }
            orders.append(shuffled)
        }

        // With Star 7 enabled, Stars 1, 3, 8, 14 seed 13 matches that
        // refine to 14/18. Without it, Stars 1, 3, 15, 19 give 13/17.
        // Both clear the three-quarter gate, even in the saved order.
        for (index,order) in orders.enumerated() {
            project.markers = order
            let star = try XCTUnwrap(order.firstIndex { $0.name == "Star 7" })
            for enabled in [true,false] {
                project.markers[star].enabled = enabled
                XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(project,frames:19...86),
                                     "order \(index), Star 7 enabled \(enabled)") { error in
                    XCTAssertTrue(error is TrackingError && error.localizedDescription.contains("plane"),"\(error)")
                }
            }
        }
    }

    func testUnsurveyedDominantPlaneInLargerMarkerSets() throws {
        // A shallow band of landmarks with depth variation and subpixel
        // noise, plus a few clearly off-plane points. The original sampler
        // missed the plane in the saved order but found it in reverse.
        // Seed 17 needs a refit from 13 to 15 inliers. The 65-marker
        // case also checks indices beyond a 64-bit mask.
        let lens = TrackingCamera(width:1280,height:720,focal:970,principal:[641,353])
        for (count,seed,spread) in [(20,17,0.34),(20,34,0.34),(24,50,0.34),(65,6,0.28)] {
            var state = UInt64(seed)
            func signed() -> Double {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                return Double(state >> 11) / 4_503_599_627_370_496 - 1
            }
            var project = try TrackingProject(camera:lens,rate:RationalRate(24))
            for i in 0..<count {
                let x = signed()*0.39, y = signed()*0.26
                var depth = 6.2 + signed()*spread
                if i < count/4-1 { depth = i.isMultiple(of:2) ? 4.1 : 8.6 }
                let point = SIMD3(x*depth,y*depth,-depth)
                var marker = TrackingMarker(name:"P\(i)")
                for frame in 0...2 {
                    let pose = Transform(translation:[0.125*Double(frame),0,0])
                    let p = try lens.project(point,pose:pose)
                    marker.put(.init(frame:frame,pixel:[p.x+signed()*0.14,p.y+signed()*0.14]))
                }
                project.markers.append(marker)
            }
            let saved = project.markers
            for order in [saved,Array(saved.reversed()),saved.sorted { $0.samples[0].pixel.x < $1.samples[0].pixel.x }] {
                project.markers = order
                XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(project,frames:0...2),"\(count) markers") { error in
                    XCTAssertTrue(error is TrackingError && error.localizedDescription.contains("plane"),"\(error)")
                }
            }
        }
    }

    func testUnsurveyedPlaneSupportBoundary() throws {
        let lens = TrackingCamera(width:1280,height:720,focal:960)
        // Include the first sampled size and the active limit, where
        // one below the cutoff means 65 off-plane landmarks.
        for count in [16,17,18,19,20,256] {
            let threshold = (3*count + 3)/4
            for onPlane in [threshold,threshold-1] {
                var project = try TrackingProject(camera:lens,rate:RationalRate(24))
                for i in 0..<count {
                    let depth: Double, x: Double, y: Double
                    if count == 256 {
                        depth = i < onPlane ? 6.0 : (i.isMultiple(of:2) ? 4.0 : 9.0)
                        x = Double(i*71%257-128)*0.003
                        y = Double((i*i*17+13*i)%263-131)*0.002
                    } else {
                        depth = i < onPlane ? 6.0 : [3.5,9.0,4.5,8.0,3.0,10.0][i-onPlane]
                        x = Double(i*7%23-11)*0.036
                        y = Double((i*i*5+3*i)%23-11)*0.023
                    }
                    let point = SIMD3(x*depth,y*depth,-depth)
                    var marker = TrackingMarker(name:"P\(i)")
                    for frame in 0...2 {
                        let pose = Transform(translation:[0.4*Double(frame),0,0])
                        let p = try lens.project(point,pose:pose)
                        marker.put(.init(frame:frame,pixel:[p.x,p.y]))
                    }
                    project.markers.append(marker)
                }
                if onPlane == threshold {
                    XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(project,frames:0...2)) { error in
                        XCTAssertTrue(error is TrackingError && error.localizedDescription.contains("plane"),"\(error)")
                    }
                } else {
                    let fit = try TrackingSolver.solveUnsurveyed(project,frames:0...2)
                    XCTAssertEqual(fit.points.count,count)
                    XCTAssertGreaterThan(fit.medianParallaxDegrees,5)
                    let end = try XCTUnwrap(fit.poses.last?.transform.translation)
                    XCTAssertLessThan(simd_distance(end,[1,0,0]),1e-6)
                    if count == 18 {
                        // The same 13 planar tracks are enough after removing
                        // one off-plane track. Re-enabling it restores the fit.
                        project.markers[17].enabled = false
                        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(project,frames:0...2)) { error in
                            XCTAssertTrue(error.localizedDescription.contains("plane"))
                        }
                        project.markers[17].enabled = true
                        XCTAssertEqual(try TrackingSolver.solveUnsurveyed(project,frames:0...2),fit)
                    }
                }
            }
        }
    }

    func testUnsurveyedLimitsAndCancellation() async throws {
        let p = try handheld()
        for range in [Int.min...Int.max,0...120,12...12] {
            XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(p,frames:range))
        }
        var large = p
        let samples = (0..<120).map { MarkerSample(frame:$0,pixel:[0,0]) }
        large.markers = (0..<257).map { TrackingMarker(name:"\($0)",samples:samples) }
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(large,frames:Self.window)) { error in
            XCTAssertTrue(error.localizedDescription.contains("256"))
        }
        large.markers.removeLast()
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(large,frames:0...119)) { error in
            XCTAssertTrue(error.localizedDescription.contains("30,000"))
        }
        let task = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        }
        do {
            _ = try await task.value
            XCTFail("A cancelled solve must not return partial motion.")
        } catch { XCTAssertTrue(error is CancellationError) }
        let solution = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        let review = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:solution)
        }
        do {
            _ = try await review.value
            XCTFail("A cancelled review must not return partial diagnostics.")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testUnsurveyedPartialTracksKeepOriginalEndpointsAndReview() throws {
        var p = try handheld()
        p.initialCamera = Transform(translation:[4,-7,2],rotation:Quatd(axis:[1,2,-1],angleDegrees:36))
        let reference = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        for i in 11..<24 { p.markers[i].samples[6].confidence = 0 }
        for i in 24..<40 {
            if i.isMultiple(of:2) { p.markers[i].samples.removeFirst() }
            else { p.markers[i].samples.removeLast() }
        }
        let before = p
        let result = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        XCTAssertEqual(p,before)
        XCTAssertEqual(result.commonTracks,24)
        XCTAssertEqual(result.points.count,40)
        XCTAssertEqual(result.poses.map(\.frame),Array(Self.window))
        XCTAssertEqual(result.poses.first?.transform,p.initialCamera)
        XCTAssertEqual(result.poses[6].inliers,27)
        for (pose,expected) in zip(result.poses,reference.poses) {
            XCTAssertLessThan(simd_distance(pose.transform.translation,expected.transform.translation),1e-6)
            XCTAssertLessThan(abs(1-abs(Quatd.dot(pose.transform.rotation,expected.transform.rotation))),1e-9)
            XCTAssertEqual(pose.heldOutErrors.count,(12...21).contains(pose.frame) ? 8 : 0)
            XCTAssertLessThan(pose.heldOutErrors.max() ?? 0,1e-5)
        }
        _ = try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:result)
        var drift = p
        for i in 24..<40 {
            let index = i.isMultiple(of:2) ? 5 : 6
            drift.markers[i].samples[index].pixel += [31,-23]
        }
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(drift,frames:Self.window))
        p.markers[24].samples[0].pixel.x += 1
        XCTAssertThrowsError(try TrackingSolver.unsurveyedTrackDiagnostics(p,solution:result))
    }

    func testUnsurveyedTwelfthObservationMustAddDistinctSupport() throws {
        var p = try handheld()
        for i in 11..<39 { p.markers[i].samples[6].confidence = 0 }
        p.markers[39].samples.removeFirst()
        let result = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        XCTAssertEqual(result.poses[6].inliers,12)
        p.markers[11].samples[6].confidence = 1
        let original = try TrackingSolver.solveUnsurveyed(p,frames:Self.window)
        XCTAssertEqual(original.points.count,39)
        XCTAssertEqual(original.skippedTracks,1)
        p.markers[11].samples[6].confidence = 0
        p.markers[39].samples = Array(p.markers[0].samples.dropFirst())
        for i in p.markers[39].samples.indices { p.markers[39].samples[i].pixel += [0.06,-0.04] }
        XCTAssertThrowsError(try TrackingSolver.solveUnsurveyed(p,frames:Self.window))
    }
}
