import PolyCore
import XCTest

/// ANIM-06. Strip edits without the screen.
final class StripEditingTests: XCTestCase {
    private static func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
    private func tick(_ frame: Int) -> Int64 { Self.tick(frame) }

    /// Mix plays Walk (frames 0 to 24) on Base and Wave (frames 0 to 12) at frame 10 on Top.
    private struct Scene {
        var doc = DocumentSnapshot.makeDefault()
        let mix = ClipID(), walk: AnimationClip, wave: AnimationClip
        let base = UUID(), top = UUID()
        var walkID: UUID { doc.clips[mix]!.action!.layers.first { $0.id == base }!.strips[0].id }
        var waveID: UUID { doc.clips[mix]!.action!.layers.first { $0.id == top }!.strips[0].id }
        var layers: [ActionLayer] { doc.clips[mix]!.action!.layers }

        init() throws {
            let start = doc
            let box = try XCTUnwrap(start.defaultInitialSelection.activeObjectID)
            func clip(_ name: String, _ last: Int) -> AnimationClip {
                AnimationClip(name: name, fps: 24, startFrame: 0, endFrame: last, tracks: [.init(target: .objectTranslation(box), keyframes: [
                    .init(tick: 0, value: .vec3(.zero)), .init(tick: tick(last), value: .vec3([Double(last), 0, 0]))])])
            }
            walk = clip("Walk", 24)
            wave = clip("Wave", 12)
            var main = AnimationClip(id: mix, name: "Mix", fps: 24, startFrame: 0, endFrame: 60)
            main.action = ActionSettings(layers: [ActionLayer(id: base, name: "Base", strips: [ActionStrip(clip: walk)]),
                                                  ActionLayer(id: top, name: "Top", strips: [ActionStrip(clip: wave, start: tick(10))])])
            for item in [walk, wave, main] { doc.clips[item.id] = item }
            doc.renderSettings.activeClipID = mix
        }

        mutating func apply(_ edit: StripEdit) throws -> Set<UUID> {
            let next = try doc.applying(edit, clipID: mix)
            doc.clips[mix]?.action = next.settings
            return next.selection
        }

        func strip(_ id: UUID) throws -> ActionStrip { try XCTUnwrap(doc.clips[mix]?.strip(id)) }

        /// What plays at each quarter frame.
        func played(_ frames: ClosedRange<Int>) -> [[ActionSample]] {
            (frames.lowerBound * 4...frames.upperBound * 4).map { doc.clips[mix]!.actionSamples(at: Int64($0) * tick(1) / 4) }
        }
    }

    private func assertClose(_ a: [[ActionSample]], _ b: [[ActionSample]], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.count, b.count, file: file, line: line)
        for (i, (x, y)) in zip(a, b).enumerated() {
            guard x.count == y.count else { return XCTFail("\(x.count) and \(y.count) strips play at quarter \(i)", file: file, line: line) }
            for (p, q) in zip(x, y) {
                XCTAssertEqual(p.clipID, q.clipID, file: file, line: line)
                XCTAssertLessThanOrEqual(abs(p.tick - q.tick), 2, "Quarter \(i)", file: file, line: line)
                XCTAssertEqual(p.influence, q.influence, accuracy: 1e-6, "Quarter \(i)", file: file, line: line)
            }
        }
    }

    func testMovingInTimeAndBetweenLayers() throws {
        var scene = try Scene()
        let wave = scene.waveID
        XCTAssertEqual(try scene.apply(.move([wave], ticks: tick(5), layers: 0)), [wave])
        XCTAssertEqual(try scene.strip(wave).start, tick(15))
        XCTAssertEqual(try scene.strip(wave).end, tick(27))
        // Down onto Base, where it overlaps Walk. Top is empty then and goes away.
        _ = try scene.apply(.move([wave], ticks: 0, layers: -1))
        XCTAssertEqual(scene.layers.map(\.name), ["Base"])
        XCTAssertEqual(scene.layers[0].strips.map(\.clipID), [scene.walk.id, scene.wave.id], "The later one lies on top")
        // Above the top layer makes a new one. Far above does the same.
        _ = try scene.apply(.move([wave], ticks: 0, layers: 9))
        XCTAssertEqual(scene.layers.count, 2)
        XCTAssertEqual(scene.layers[1].strips.map(\.id), [wave])
        // Below the bottom stops at the bottom.
        _ = try scene.apply(.move([wave], ticks: 0, layers: -9))
        XCTAssertEqual(scene.layers.count, 1)
    }

    func testAnEmptiedLayerStaysWhileDragging() throws {
        var scene = try Scene()
        _ = try scene.apply(.move([scene.waveID], ticks: 0, layers: -1, keepsEmptyLayers: true))
        XCTAssertEqual(scene.layers.map(\.strips.count), [2, 0])
    }

    func testTrimmingKeepsSpeedAndPlace() throws {
        for reversed in [false, true] {
            var scene = try Scene()
            var strip = try scene.strip(scene.walkID)
            strip.reversed = reversed
            _ = try scene.apply(.update(strip))
            let before = scene.played(6...18)
            _ = try scene.apply(.trim(strip.id, .start, to: tick(6)))
            _ = try scene.apply(.trim(strip.id, .end, to: tick(18)))
            XCTAssertEqual(try scene.strip(strip.id).start, tick(6))
            XCTAssertEqual(try scene.strip(strip.id).end, tick(18))
            assertClose(scene.played(6...18), before)
            // Dragging back out returns the motion, and stops where the source ends.
            _ = try scene.apply(.trim(strip.id, .start, to: tick(-40)))
            _ = try scene.apply(.trim(strip.id, .end, to: tick(90)))
            let whole = try scene.strip(strip.id)
            XCTAssertEqual([whole.start, whole.end, whole.sourceStart, whole.sourceEnd], [0, tick(24), 0, tick(24)])
        }
    }

    func testTrimmingNeverTurnsAStripInsideOut() throws {
        var scene = try Scene()
        _ = try scene.apply(.trim(scene.walkID, .end, to: tick(-100)))
        XCTAssertEqual(try scene.strip(scene.walkID).end, tick(1))
        XCTAssertNoThrow(try scene.doc.validateActions())
    }

    func testARepeatingStripTrimsByWholeRepeats() throws {
        var scene = try Scene()
        var strip = try scene.strip(scene.waveID)
        strip.repeats = 3
        strip.end = strip.start + 3 * tick(12)
        _ = try scene.apply(.update(strip))
        _ = try scene.apply(.trim(strip.id, .end, to: strip.start + tick(22)))
        XCTAssertEqual(try scene.strip(strip.id).repeats, 2)
        XCTAssertEqual(try scene.strip(strip.id).end, strip.start + tick(24))
        _ = try scene.apply(.trim(strip.id, .end, to: strip.start + tick(60)))
        XCTAssertEqual(try scene.strip(strip.id).repeats, 5)
    }

    func testFadesStayInsideTheStrip() throws {
        var scene = try Scene()
        let wave = scene.waveID
        _ = try scene.apply(.fade(wave, .start, length: tick(4)))
        _ = try scene.apply(.fade(wave, .end, length: tick(50)))
        XCTAssertEqual(try scene.strip(wave).blendIn, tick(4))
        XCTAssertEqual(try scene.strip(wave).blendOut, tick(8), "The two fades never cross")
        _ = try scene.apply(.fade(wave, .start, length: -5))
        XCTAssertEqual(try scene.strip(wave).blendIn, 0)
        _ = try scene.apply(.trim(wave, .end, to: tick(12)))
        XCTAssertLessThanOrEqual(try scene.strip(wave).blendOut, tick(2))
    }

    func testSplittingPlaysTheSame() throws {
        for (reversed, repeats) in [(false, 1), (true, 1), (false, 2), (true, 2)] {
            var scene = try Scene()
            var strip = try scene.strip(scene.walkID)
            strip.reversed = reversed
            strip.repeats = repeats
            strip.influenceKeys = [.init(offset: 0, value: 0.2), .init(offset: tick(20), value: 1)]
            strip.blendIn = tick(3)
            strip.blendOut = tick(5)
            _ = try scene.apply(.update(strip))
            let before = scene.played(0...30)
            let right = try scene.apply(.split([strip.id], at: tick(12)))
            XCTAssertEqual(scene.layers[0].strips.count, 2)
            XCTAssertEqual(right, [scene.layers[0].strips[1].id])
            assertClose(scene.played(0...30), before)
        }
    }

    func testImportedRepeatRestartsOnlyAtTheRoundedAbsoluteFrame() throws {
        for (fps, first) in [(29,1), (23,2), (57,8), (119,3)] {
            func at(_ f: Int) -> Int64 { TimeClock.frameToTicks(frame: f, fps: fps) }
            let motion = AnimationClip(name: "Walk", fps: fps, startFrame: 1, endFrame: 5)
            let seam = at(first+4)
            for reversed in [true, false] {
                let plain = ActionStrip(clip: motion, start: at(first), end: at(first+8), repeats: 2, reversed: reversed)
                XCTAssertFalse(String(decoding: try JSONEncoder().encode(plain), as: UTF8.self).contains("repeatFrameRate"))
                var strip = plain
                strip.repeatFrameRate = fps
                let saved = try JSONDecoder().decode(ActionStrip.self, from: JSONEncoder().encode(strip))
                XCTAssertEqual(saved, strip)
                // A new scene rate must not reinterpret the strip's original ticks.
                var take = AnimationClip(name: "Take", fps: 24, action: .init(layers: [.init(name: "Track", strips: [saved])]))
                let restart = reversed ? strip.sourceEnd : strip.sourceStart
                XCTAssertNotEqual(plain.sourceTick(at: seam), restart)
                XCTAssertEqual(strip.sourceTick(at: seam), restart)
                XCTAssertEqual(strip.sourceTick(at: strip.end), reversed ? strip.sourceStart : strip.sourceEnd)
                for t in [strip.start, seam-1, seam, seam+1, strip.end] {
                    if t != seam { XCTAssertEqual(strip.sourceTick(at: t), plain.sourceTick(at: t)) }
                    XCTAssertEqual(take.actionSamples(at: t).map(\.tick), [strip.sourceTick(at: t)])
                }
                take.action?.tweakStripID = strip.id
                XCTAssertEqual(take.actionSamples(at: seam).map(\.tick), [restart])
                // Moving an edge off-grid falls back to the native map.
                strip.end += 1
                var native = strip
                native.repeatFrameRate = nil
                for t in seam-1...seam+1 { XCTAssertEqual(strip.sourceTick(at: t), native.sourceTick(at: t)) }
                for invalid in [0, 24, 121] {
                    take.action?.layers[0].strips[0].repeatFrameRate = invalid
                    XCTAssertThrowsError(try take.validateAction())
                }
            }
        }
    }

    func testQuarterFrameRepeatRequiresExactBoundsAndExactCycles() throws {
        func at(_ frame: Double) -> Int64 { TimeClock.secondsToTicks(frame / 29) }
        let motion = AnimationClip(name: "Walk", fps: 29, startFrame: 1, endFrame: 5)
        for (start, end, seam) in [(1.25,8.75,5.0), (1.5,9.5,5.5)] {
            for reversed in [true, false] {
                let native = ActionStrip(clip: motion, start: at(start), end: at(end), repeats: 2, reversed: reversed)
                var strip = native
                strip.repeatFrameRate = 29
                XCTAssertNotEqual(native.sourceTick(at: at(seam)), strip.sourceTick(at: at(seam)))
                XCTAssertEqual(strip.sourceTick(at: at(seam)), reversed ? motion.endTick : motion.startTick)
                for t in [strip.start, at(seam)-1, at(seam)+1, strip.end] {
                    XCTAssertEqual(strip.sourceTick(at: t), native.sourceTick(at: t))
                }
                // A one-tick edit of either bound must not be rounded back
                // onto the grid. Two exact bounds can also give eighths.
                for (a,b) in [(strip.start+1,strip.end), (strip.start,strip.end+1),
                              (at(1.25),at(9)), (at(1.125),at(8.875))] {
                    var edited = strip
                    edited.start = a
                    edited.end = b
                    var plain = edited
                    plain.repeatFrameRate = nil
                    let middle = a + (b-a)/2
                    for t in middle-1...middle+1 {
                        XCTAssertEqual(edited.sourceTick(at: t), plain.sourceTick(at: t))
                    }
                }
            }
        }
    }

    func testFractionalQuarterTicksRestartAtEveryAbsoluteCycle() throws {
        // Exact fractions of 27,720,000 ticks/s, rounded once to nearest
        // even. The whole-frame lengths are integral at all three rates.
        let cases: [(fps:Int, boundaries:[Int64])] = [
            (32, [1_299_375, 3_681_562, 6_063_750, 8_445_938]), // 1.5 + k × 2.75
            (64, [433_125, 1_949_062, 3_465_000, 4_980_938]), // 1 + k × 3.5
            (96, [505_312, 1_155_000, 1_804_688, 2_454_375, 3_104_062, 3_753_750, 4_403_438, 5_053_125])
        ]
        for (fps, bounds) in cases {
            let move = AnimationClip(name: "Walk", fps: fps, startFrame: 1, endFrame: 5)
            for reversed in [false, true] {
                var strip = ActionStrip(clip: move, start: bounds.first, end: bounds.last,
                                        repeats: bounds.count-1, reversed: reversed)
                let native = strip
                strip.repeatFrameRate = fps
                let clip = AnimationClip(name: "Take", fps: fps, action: .init(layers: [
                    .init(name: "Track", strips: [strip])]))
                try clip.validateAction()
                for t in bounds {
                    let expected = (t == strip.end) != reversed ? strip.sourceEnd : strip.sourceStart
                    XCTAssertEqual(strip.sourceTick(at: t), expected)
                    XCTAssertEqual(clip.actionSamples(at: t).map(\.tick), [expected])
                    for adjacent in [t-1,t+1] {
                        XCTAssertEqual(strip.sourceTick(at: adjacent), native.sourceTick(at: adjacent))
                    }
                }
                XCTAssertTrue(clip.actionSamples(at: strip.start-1).isEmpty)
                XCTAssertTrue(clip.actionSamples(at: strip.end+1).isEmpty)
            }
        }
    }

    func testStripRequestsUseEvenTiesOnlyAtSelectedImportedDisplayBounds() throws {
        let motion = AnimationClip(name: "Move", fps: 96, startFrame: 1, endFrame: 5)
        var timed = ActionStrip(clip: motion, start: 505_312, end: 5_053_125, repeats: 7)
        let native = ActionStrip(clip: motion, start: 505_312, end: 5_053_125, repeats: 7)
        timed.repeatFrameRate = 96
        var take = AnimationClip(name: "Take", fps: 96, action: .init(layers: [
            .init(name: "Imported", strips: [timed]), .init(name: "Native", strips: [native])]))
        let selection: Set<UUID> = [timed.id]
        // 1.75 is the strip start and 10.75 is the fourth restart.
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: selection), 505_312)
        XCTAssertEqual(try take.ticks(inFrames: 10.75, forStrips: selection), 3_104_062)
        XCTAssertEqual(try take.ticks(inFrames: 1.75), 505_313, "Unrelated keys keep their original clock")
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: [native.id]), 505_313)
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: []), 505_313)
        for frame in [(1.75).nextUp, (1.75).nextDown, 2.75, 4, 90.75] {
            XCTAssertEqual(try take.ticks(inFrames: frame, forStrips: selection), try take.ticks(inFrames: frame))
        }
        XCTAssertThrowsError(try take.ticks(inFrames: .infinity, forStrips: selection))
        take.action?.frameRate = try RationalRate(96)
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: selection), 505_313)
        take.action?.frameRate = nil
        take.fps = 64
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: selection), try take.ticks(inFrames: 1.75))
        take.fps = 120
        XCTAssertEqual(try take.ticks(inFrames: 1.75, forStrips: selection), 404_250)
    }

    func testSingleCycleAfterTrimOrSplitKeepsImportedEdgeRounding() throws {
        for clocked in [false, true] {
            var scene = try Scene()
            scene.doc.clips[scene.mix]?.fps = 96
            var strip = try scene.strip(scene.walkID)
            strip.start = 505_312 // 1.75 frames
            strip.end = 3_104_062 // 10.75 frames
            strip.repeats = 2
            strip.repeatFrameRate = clocked ? 96 : nil
            _ = try scene.apply(.update(strip))
            let middle: Int64 = 1_804_688 // 6.25 frames
            var split = scene
            let right = try XCTUnwrap(split.apply(.split([strip.id], at: middle)).first)
            for keepFirst in [false, true] {
                var trimmed = scene
                _ = try trimmed.apply(.trim(strip.id, keepFirst ? .end : .start, to: middle))
                let frame = keepFirst ? 1.75 : 10.75
                let saved = keepFirst ? strip.start : strip.end
                let inside = keepFirst ? 2.75 : 8.75
                for (edited, id) in [(trimmed, strip.id), (split, keepFirst ? strip.id : right)] {
                    let clip = try XCTUnwrap(edited.doc.clips[edited.mix])
                    let single = try edited.strip(id)
                    XCTAssertEqual(single.repeats, 1)
                    XCTAssertEqual(single.repeatFrameRate, strip.repeatFrameRate)
                    XCTAssertEqual(keepFirst ? single.start : single.end, saved)
                    let usual = try clip.ticks(inFrames: frame)
                    XCTAssertEqual(try clip.ticks(inFrames: frame, forStrips: [id]), clocked ? saved : usual)
                    XCTAssertEqual(try clip.ticks(inFrames: inside, forStrips: [id]), try clip.ticks(inFrames: inside))
                }
            }
        }
    }

    func testTrimmingEitherEdgeToAnImportedRestartKeepsTheAbsoluteTick() throws {
        for edge in [StripEdge.start, .end] {
            var scene = try Scene()
            scene.doc.clips[scene.mix]?.fps = 96
            var strip = try scene.strip(scene.walkID)
            strip.start = 505_312
            strip.end = 5_053_125
            strip.repeats = 7
            strip.repeatFrameRate = 96
            _ = try scene.apply(.update(strip))
            let at = try XCTUnwrap(scene.doc.clips[scene.mix]).ticks(inFrames: 6.25, forStrips: [strip.id])
            XCTAssertEqual(at, 1_804_688)
            _ = try scene.apply(.trim(strip.id, edge, to: at))
            let after = try scene.strip(strip.id)
            XCTAssertEqual(edge == .start ? after.start : after.end, at)
            XCTAssertEqual(after.repeats, edge == .start ? 5 : 2)
        }
    }

    func testWholeFrameTrimSnapsAndExtendsOnTheImportedCycleClock() throws {
        for edge in [StripEdge.start, .end] {
            for reversed in [false, true] {
                var scene = try Scene()
                scene.doc.clips[scene.mix]?.fps = 64
                var strip = try scene.strip(scene.walkID)
                // Three 3.5-frame cycles from frame 1 or three 2.5-frame cycles from 1.5.
                strip.start = edge == .start ? 433_125 : 649_688
                strip.end = edge == .start ? 4_980_938 : 3_898_125
                strip.repeats = 3
                strip.reversed = reversed
                strip.repeatFrameRate = 64
                _ = try scene.apply(.update(strip))
                let request = TimeClock.frameToTicks(frame: edge == .start ? 4 : 6, fps: 64)
                _ = try scene.apply(.trim(strip.id, edge, to: request))
                let trimmed = try scene.strip(strip.id)
                XCTAssertEqual(trimmed.repeats, 2)
                XCTAssertEqual(trimmed.start, edge == .start ? 1_949_062 : strip.start) // 4.5
                XCTAssertEqual(trimmed.end, edge == .end ? 2_815_312 : strip.end) // 6.5
                let restart = TimeClock.frameToTicks(frame: edge == .start ? 8 : 4, fps: 64)
                XCTAssertEqual(trimmed.sourceTick(at: restart), reversed ? strip.sourceEnd : strip.sourceStart)
                _ = try scene.apply(.trim(strip.id, edge, to: edge == .start ? strip.start : strip.end))
                XCTAssertEqual(try scene.strip(strip.id), strip)
            }
        }
    }

    func testNativeAndOffGridTrimStillSnapInTicks() throws {
        for offGrid in [false, true] {
            var scene = try Scene()
            scene.doc.clips[scene.mix]?.fps = 64
            var strip = try scene.strip(scene.walkID)
            strip.start = offGrid ? 433_126 : 433_125
            strip.end = 4_980_938
            strip.repeats = 3
            strip.repeatFrameRate = offGrid ? 64 : nil
            _ = try scene.apply(.update(strip))
            _ = try scene.apply(.trim(strip.id, .start, to: 1_732_500))
            let trimmed = try scene.strip(strip.id)
            XCTAssertEqual(trimmed.start, 1_949_063)
            XCTAssertEqual(trimmed.repeats, 2)
        }
    }

    func testTrimAndSplitChooseTheEvenCycleAtImportedMidpoints() throws {
        // Four three-frame cycles from 1.5 through 13.5. Frame 6 is
        // exactly 1.5 cycles in, despite rounding the start up half a tick.
        for reversed in [false, true] {
            var scene = try Scene()
            scene.doc.clips[scene.mix]?.fps = 64
            var strip = try scene.strip(scene.walkID)
            strip.start = 649_688
            strip.end = 5_847_188
            strip.repeats = 4
            strip.repeatFrameRate = 64
            strip.reversed = reversed
            _ = try scene.apply(.update(strip))
            let bounds: [Int64] = [strip.start, 1_949_062, 3_248_438, 4_547_812, strip.end]
            for (frame, lower) in [(6, 1), (9, 2)] {
                let middle = TimeClock.frameToTicks(frame: frame, fps: 64)
                for delta in -1...1 {
                    let request = middle + Int64(delta)
                    let cut = delta == 0 ? 2 : lower + (delta < 0 ? 0 : 1)
                    for edge in [StripEdge.start, .end] {
                        var trimmed = scene
                        _ = try trimmed.apply(.trim(strip.id, edge, to: request))
                        let result = try trimmed.strip(strip.id)
                        XCTAssertEqual(result.repeats, edge == .end ? cut : 4 - cut)
                        XCTAssertEqual(edge == .end ? result.end : result.start, bounds[cut])
                    }
                    var split = scene
                    let right = try XCTUnwrap(split.apply(.split([strip.id], at: request)).first)
                    XCTAssertEqual(try split.strip(strip.id).repeats, cut)
                    XCTAssertEqual(try split.strip(right).start, bounds[cut])
                    XCTAssertEqual(try split.strip(right).sourceTick(at: bounds[cut]), reversed ? strip.sourceEnd : strip.sourceStart)
                }
            }
            scene.doc.clips[scene.mix]?.action?.layers[0].preferEndingStrip = true
            let before = scene.doc
            XCTAssertThrowsError(try scene.apply(.split([strip.id], at: 2_598_750))) {
                XCTAssertTrue($0.localizedDescription.contains("change the pose"))
            }
            XCTAssertEqual(scene.doc, before)
        }
    }

    func testImportedMidpointsRoundOnceEvenBeyondTheLastCycle() throws {
        // Exact frame fractions rounded once on the 27,720,000 Hz clock.
        let cases: [(fps: Int, start: Int64, end: Int64, request: Int64, lower: Int, expected: Int64)] = [
            (29, 955_862, 12_426_207, 6_691_034, 1, 8_602_759),   // frame 7
            (29, 955_862, 12_426_207, 10_514_483, 2, 8_602_759),  // frame 11
            (96, 360_938, 2_743_125, 1_552_031, 1, 1_949_062),   // frame 5.375
            (64, 433_125, 4_980_938, 8_770_781, 5, 9_528_750)    // extend to six cycles at 20.25
        ]
        for c in cases {
            var scene = try Scene()
            scene.doc.clips[scene.mix]?.fps = c.fps
            var strip = try scene.strip(scene.walkID)
            strip.start = c.start
            strip.end = c.end
            strip.repeats = 3
            strip.repeatFrameRate = c.fps
            _ = try scene.apply(.update(strip))
            for delta in -1...1 {
                var edited = scene
                _ = try edited.apply(.trim(strip.id, .end, to: c.request + Int64(delta)))
                let trimmed = try edited.strip(strip.id)
                if delta == 0 {
                    XCTAssertEqual(trimmed.end, c.expected)
                    XCTAssertTrue(trimmed.repeats.isMultiple(of: 2))
                } else {
                    XCTAssertEqual(trimmed.repeats, c.lower + (delta < 0 ? 0 : 1))
                }
            }
        }
    }

    func testSelectedImportedHalfCycleKeepsTheEvenTickOnlyAtTheExactFrame() throws {
        // The request is 2.5 two-frame cycles from the start. Each exact
        // midpoint is halfway between two ticks and rounds to the lower one.
        let cases: [(fps: Int, start: Int64, end: Int64, frame: Double, tick: Int64)] = [
            (32, 1_082_812, 8_012_812, 6.25, 5_414_062),
            (64, 649_688, 4_114_688, 6.5, 2_815_312),
            (96, 505_312, 2_815_312, 6.75, 1_949_062)
        ]
        for c in cases {
            let source = AnimationClip(name: "Walk", fps: c.fps)
            var strip = ActionStrip(clip: source, start: c.start, end: c.end, repeats: 4)
            strip.repeatFrameRate = c.fps
            var take = AnimationClip(name: "Take", fps: c.fps, action: .init(layers: [
                .init(name: "Travel", strips: [strip])]))
            let ids: Set<UUID> = [strip.id]
            XCTAssertEqual(try take.ticks(inFrames: c.frame), c.tick + 1)
            XCTAssertEqual(try take.ticks(inFrames: c.frame, forStrips: ids), c.tick)
            XCTAssertEqual(try take.ticks(inFrames: c.frame, forStrips: []), c.tick + 1)
            for delta: Int64 in [-1, 1] {
                let frame = take.frame(atTick: c.tick + delta)
                XCTAssertEqual(try take.ticks(inFrames: frame, forStrips: ids), c.tick + delta)
            }
            for frame in [c.frame.nextUp, c.frame.nextDown, c.frame + 0.5] {
                XCTAssertEqual(try take.ticks(inFrames: frame, forStrips: ids), try take.ticks(inFrames: frame))
            }
            take.action?.frameRate = try RationalRate(c.fps)
            XCTAssertEqual(try take.ticks(inFrames: c.frame, forStrips: ids), c.tick + 1)
            take.action?.frameRate = nil
            take.action?.layers[0].strips[0].start += 1
            XCTAssertEqual(try take.ticks(inFrames: c.frame, forStrips: ids), c.tick + 1)
        }
    }

    func testNativeAndOffGridMidpointsStillChooseCyclesInTicks() throws {
        for offGrid in [false, true] {
            var scene = try Scene()
            var strip = try scene.strip(scene.walkID)
            strip.start = offGrid ? 649_689 : 649_688
            strip.end = 5_847_188
            strip.repeats = 4
            strip.repeatFrameRate = offGrid ? 64 : nil
            _ = try scene.apply(.update(strip))
            for edit in [StripEdit.trim(strip.id, .end, to: 2_598_750), .split([strip.id], at: 2_598_750)] {
                var edited = scene
                _ = try edited.apply(edit)
                XCTAssertEqual(try edited.strip(strip.id).repeats, 1)
            }
        }
    }

    func testImportedShortCycleTrimKeepsTheSnappedDuration() throws {
        var scene = try Scene()
        scene.doc.clips[scene.mix]?.fps = 96
        var strip = try scene.strip(scene.walkID)
        strip.start = 0
        strip.end = 433_125 // two 0.75-frame cycles
        strip.repeats = 2
        strip.repeatFrameRate = 96
        _ = try scene.apply(.update(strip))
        _ = try scene.apply(.trim(strip.id, .end, to: 216_562))
        XCTAssertEqual(try scene.strip(strip.id).end, 216_562)
    }

    func testImportedRepeatSplitAndCopyUseTheOriginalFrameClock() throws {
        var scene = try Scene()
        func at(_ f: Int) -> Int64 { TimeClock.frameToTicks(frame: f, fps: 29) }
        var strip = try scene.strip(scene.walkID)
        strip.start = at(1)
        strip.end = at(9)
        strip.repeats = 2
        strip.repeatFrameRate = 29
        _ = try scene.apply(.update(strip))
        let copies = try scene.apply(.duplicate([strip.id], ticks: at(29)))
        let copy = try scene.strip(XCTUnwrap(copies.first))
        XCTAssertEqual(copy.repeatFrameRate, 29)
        XCTAssertEqual(copy.sourceTick(at: at(34)), copy.sourceStart)
        scene.doc.clips[scene.mix]?.action?.layers[0].preferEndingStrip = true
        let before = scene.doc
        XCTAssertThrowsError(try scene.apply(.split([strip.id], at: at(5))))
        XCTAssertEqual(scene.doc, before)
        scene.doc.clips[scene.mix]?.action?.layers[0].preferEndingStrip = nil
        let ids = try scene.apply(.split([strip.id], at: at(5)))
        let right = try scene.strip(XCTUnwrap(ids.first))
        XCTAssertEqual(right.start, at(5))
        XCTAssertEqual(right.sourceTick(at: at(5)), strip.sourceStart)
    }

    func testBlenderRepeatSplitRefusesTheWholeSelectionAtTheSnappedSeam() throws {
        for reversed in [false, true] {
            var scene = try Scene()
            var strip = try scene.strip(scene.waveID)
            strip.repeats = 2
            strip.reversed = reversed
            _ = try scene.apply(.update(strip))
            scene.doc.clips[scene.mix]?.action?.layers[1].preferEndingStrip = true
            let following = ActionStrip(clip: scene.walk, start: strip.end)
            scene.doc.clips[scene.mix]?.action?.layers[1].strips.append(following)
            let before = scene.doc
            let samples = scene.played(9...23)
            // The requested frame 15 snaps to 16, where the second cycle
            // restarts. A new ending strip would play the opposite endpoint.
            XCTAssertEqual(strip.sourceTick(at: tick(16)), reversed ? strip.sourceEnd : strip.sourceStart)
            let single = StripEdit.split([strip.id], at: tick(16))
            XCTAssertThrowsError(try scene.apply(single)) {
                XCTAssertTrue($0.localizedDescription.contains("repeat"))
            }
            let both = StripEdit.split([scene.walkID, strip.id], at: tick(15))
            XCTAssertThrowsError(try scene.doc.command(for: both, clipID: scene.mix))
            XCTAssertThrowsError(try scene.apply(both))
            XCTAssertEqual(scene.doc, before)
            XCTAssertEqual(scene.played(9...23), samples)
        }
    }

    func testBlenderSplitAllowsAnUnchangedSourceTime() throws {
        for reversed in [false, true] {
            for repeats in [1, 2] {
                var scene = try Scene()
                var strip = try scene.strip(scene.walkID)
                strip.reversed = reversed
                strip.repeats = repeats
                if repeats > 1 { strip.sourceEnd = strip.sourceStart }
                _ = try scene.apply(.update(strip))
                scene.doc.clips[scene.mix]?.action?.layers[0].preferEndingStrip = true
                let before = scene.played(0...24)
                let ids = try scene.apply(.split([strip.id], at: tick(11)))
                XCTAssertEqual(scene.layers[0].strips.count, 2)
                XCTAssertEqual(ids, [scene.layers[0].strips[1].id])
                XCTAssertEqual(scene.played(0...24), before)
            }
        }
    }

    func testSplitRefusesWithTheRemedy() throws {
        var scene = try Scene()
        let before = scene.doc
        XCTAssertThrowsError(try scene.apply(.split([scene.walkID], at: tick(40)))) { XCTAssertTrue($0.localizedDescription.contains("playhead")) }
        XCTAssertThrowsError(try scene.apply(.split([scene.walkID], at: 0)))
        XCTAssertThrowsError(try scene.apply(.split([], at: tick(4)))) { XCTAssertTrue($0.localizedDescription.contains("Select")) }
        XCTAssertThrowsError(try scene.apply(.move([UUID()], ticks: 0, layers: 0)))
        XCTAssertThrowsError(try scene.apply(.move([scene.walkID], ticks: .max, layers: 0)))
        XCTAssertThrowsError(try scene.apply(.add(ClipID(), layer: nil, at: 0)))
        XCTAssertEqual(scene.doc, before)
        _ = try scene.apply(.fade(scene.walkID, .start, length: tick(6)))
        XCTAssertThrowsError(try scene.apply(.split([scene.walkID], at: tick(3)))) { XCTAssertTrue($0.localizedDescription.contains("fade")) }
        scene.doc.isReadOnly = true
        XCTAssertThrowsError(try scene.apply(.mute([scene.walkID], true)))
    }

    func testDuplicateDeleteMuteAndSolo() throws {
        var scene = try Scene()
        let copy = try scene.apply(.duplicate([scene.walkID]))
        XCTAssertEqual(copy.count, 1)
        XCTAssertEqual(try scene.strip(copy.first!).start, tick(24))
        XCTAssertEqual(try scene.strip(copy.first!).sourceEnd, tick(24))
        _ = try scene.apply(.delete(copy))
        XCTAssertEqual(scene.layers[0].strips.count, 1)
        _ = try scene.apply(.mute([scene.waveID], true))
        XCTAssertEqual(scene.played(12...12)[0].map(\.clipID), [scene.walk.id])
        _ = try scene.apply(.mute([scene.waveID], false))
        _ = try scene.apply(.soloLayer(scene.top, true))
        XCTAssertEqual(scene.played(12...12)[0].map(\.clipID), [scene.wave.id])
        _ = try scene.apply(.soloLayer(scene.top, false))
        _ = try scene.apply(.muteLayer(scene.base, true))
        XCTAssertEqual(scene.played(12...12)[0].map(\.clipID), [scene.wave.id])
        // Without strips the clip plays its own keys again.
        _ = try scene.apply(.delete([scene.walkID, scene.waveID]))
        XCTAssertTrue(scene.layers.isEmpty)
    }

    func testAddingKeepsTheClipsOwnKeys() throws {
        var scene = try Scene()
        let next = try scene.doc.applying(.add(scene.wave.id, layer: nil, at: tick(6)), clipID: scene.walk.id)
        XCTAssertEqual(next.settings.layers.map { $0.strips.map(\.clipID) }, [[scene.walk.id], [scene.wave.id]])
        XCTAssertEqual(next.settings.layers[1].strips[0].start, tick(6))
        let added = try scene.apply(.add(scene.walk.id, layer: scene.top, at: tick(30)))
        XCTAssertEqual(scene.layers[1].strips.map(\.id).last, added.first)
    }

    func testEditKeysMapsThePlayheadBothWays() throws {
        var scene = try Scene()
        var strip = try scene.strip(scene.waveID)
        strip.repeats = 2
        _ = try scene.apply(.update(strip))
        _ = try scene.apply(.editKeys(strip.id))
        XCTAssertEqual(scene.doc.clips[scene.mix]?.openStrip?.id, strip.id)
        XCTAssertEqual(scene.played(11...11)[0].map(\.clipID), [scene.wave.id], "Only this strip plays")
        XCTAssertEqual(strip.sourceTick(at: tick(13)), tick(6))
        XCTAssertEqual(strip.sourceTick(at: tick(19)), tick(6), "The second repeat shows the same keys")
        XCTAssertEqual(strip.tick(atSource: tick(6)), tick(13))
        for frame in 10..<22 {
            let at = tick(frame), sample = try XCTUnwrap(scene.doc.clips[scene.mix]?.actionSamples(at: at).first)
            XCTAssertEqual(strip.sourceTick(at: at), sample.tick)
        }
        strip.reversed = true
        XCTAssertEqual(strip.tick(atSource: strip.sourceTick(at: tick(12))), tick(12))
        _ = try scene.apply(.delete([strip.id]))
        XCTAssertNil(scene.doc.clips[scene.mix]?.action?.tweakStripID)
    }

    func testDraggedTimesSnap() throws {
        let scene = try Scene(), clip = try XCTUnwrap(scene.doc.clips[scene.mix])
        let near = clip.stripSnap(tick(24) + 900, reach: tick(1))
        XCTAssertEqual(near.tick, tick(24))
        XCTAssertTrue(near.isEdge)
        let own = clip.stripSnap(tick(24) + 900, reach: tick(1), ignoring: [scene.walkID])
        XCTAssertEqual(own.tick, tick(24))
        XCTAssertFalse(own.isEdge, "Only a whole frame, not the strip's own end")
        XCTAssertEqual(clip.stripSnap(tick(40) + tick(1) / 3, reach: tick(1)).tick, tick(40))
        XCTAssertEqual(clip.stripSnap(tick(41) + 5, reach: 10, also: [tick(41) + 9]).tick, tick(41) + 9)
    }

    func testADragIsOneUndoStepAndEscapeRestores() throws {
        let scene = try Scene()
        let history = TransactionHistory(initialSnapshot: scene.doc)
        func drag(_ frames: [Int]) throws {
            try history.beginPreview(label: "Move Strip").get()
            for frame in frames {
                let edit = StripEdit.move([scene.waveID], ticks: tick(frame), layers: 0)
                _ = try history.updatePreview(command: history.currentSnapshot.command(for: edit, clipID: scene.mix).command).get()
            }
        }
        try drag([1, 2, 3])
        XCTAssertEqual(history.effectiveSnapshot.clips[scene.mix]?.strip(scene.waveID)?.start, tick(13), "Steps never add up")
        history.cancelPreview()
        XCTAssertEqual(history.effectiveSnapshot.clips, scene.doc.clips)
        XCTAssertFalse(history.canUndo)
        try drag([4, 7])
        _ = history.commitPreview()
        XCTAssertEqual(history.currentSnapshot.clips[scene.mix]?.strip(scene.waveID)?.start, tick(17))
        XCTAssertEqual(try history.undo().get(), "Move Strip")
        XCTAssertEqual(history.currentSnapshot.clips, scene.doc.clips)
        XCTAssertFalse(history.canUndo)
    }
}
