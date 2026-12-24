import Metal
@testable import PolyMetal
import simd
import XCTest

final class FilmStripsTests: XCTestCase {
    private let width = 80, height = 200

    override func setUpWithError() throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "Needs a graphics device.")
    }

    /// Noise, strays, bright lamps and changing surfaces everywhere, so any difference at a strip's edge would show.
    private func half(seed: UInt64) -> FilmHalf {
        var state = seed
        func random() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Float(state >> 40) / Float(1 << 24)
        }
        var result = FilmHalf(color: [], albedo: [], normal: [], depth: [])
        for y in 0..<height { for x in 0..<width {
            let stripe: Float = (x / 5 + y / 7) % 3 == 0 ? 0.15 : 0.8
            var light = (0.05 + Float(y) / 40) * (0.6 + 0.8 * random())
            if x % 31 < 3, y % 23 < 3 { light = 900 }
            if random() > 0.995 { light *= 60 }
            result.color.append([stripe * light, stripe * light * 0.8, stripe * light * 0.5, 0.5 + random() / 2])
            result.albedo.append([stripe, stripe * 0.8, stripe * 0.5, 1])
            result.normal.append(simd_normalize([Float(x % 20) - 10, Float(y % 30) - 15, 9, 0]))
            result.depth.append(x < 6 ? 0 : 2 + Float(y) / 9 + random() / 50)
        } }
        return result
    }

    private func rows(_ half: FilmHalf, _ range: Range<Int>) -> FilmHalf {
        let part = range.lowerBound * width..<range.upperBound * width
        return FilmHalf(color: Array(half.color[part]), albedo: Array(half.albedo[part]),
                        normal: Array(half.normal[part]), depth: Array(half.depth[part]))
    }

    func testStripsMatchTheWholePicture() throws {
        let a = half(seed: 1), b = half(seed: 2), scale = FilmScale(a, b), denoiser = try FilmDenoiser()
        var wide = FilmDenoiserSettings()
        wide.windowRadius = 7
        wide.patchRadius = 3
        for settings in [FilmDenoiserSettings(), wide] {
            let whole = try denoiser.denoise(a, b, width: width, height: height, settings: settings)
            for size in [1, 13, 64, height] {
                var result = [SIMD4<Float>]()
                let strips = try FilmStrips(denoiser: denoiser, width: width, height: height, scale: scale,
                                            settings: settings, pixelsAtOnce: size == 64 ? 1_500_000 : 1) { row, pixels in
                    XCTAssertEqual(row * self.width, result.count)
                    result += pixels
                }
                for row in stride(from: 0, to: height, by: size) {
                    let part = row..<min(row + size, height)
                    try strips.append(rows(a, part), rows(b, part))
                }
                XCTAssertTrue(strips.isFinished)
                XCTAssertEqual(result.count, whole.count)
                let different = zip(result, whole).filter { $0 != $1 }.count
                XCTAssertEqual(different, 0, "Strips of \(size) rows differ in \(different) pixels.")
            }
        }
    }

    /// Set MACPOLY_STRIP_MEMORY=1 to measure the widest picture. It needs several hundred megabytes.
    func testWidestPictureStaysWithinMemory() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MACPOLY_STRIP_MEMORY"] == nil, "Only on request.")
        let wide = 16384, rows = 128, count = wide * rows
        func half(_ shift: Int) -> FilmHalf {
            FilmHalf(color: (0..<count).map { [Float(($0 + shift) % 97) / 97, 0.4, 0.3, 1] },
                     albedo: .init(repeating: [0.5, 0.5, 0.5, 1], count: count),
                     normal: .init(repeating: [0, 0, 1, 0], count: count), depth: .init(repeating: 3, count: count))
        }
        func used() -> Int {
            var info = task_vm_info_data_t()
            var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
                }
            }
            return Int(info.phys_footprint)
        }
        let before = used(), peak = Peak()
        let watch = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        watch.setEventHandler { peak.raise(used()) }
        watch.schedule(deadline: .now(), repeating: .milliseconds(5))
        watch.resume()
        let start = Date()
        var done = 0
        let strips = try FilmStrips(denoiser: FilmDenoiser(), width: wide, height: 16384,
                                    scale: .init(gain: 1, distance: 3)) { _, pixels in done += pixels.count }
        for shift in 0..<2 { try autoreleasepool { try strips.append(half(shift), half(shift + 50)) } }
        watch.cancel()
        let megabytes = (peak.value - before) >> 20
        print("STRIPS peak \(megabytes) MB, \(done / 1_000_000) megapixels in \(Date().timeIntervalSince(start)) s")
        XCTAssertLessThan(megabytes, 1024)
    }

    private final class Peak: @unchecked Sendable {
        private let lock = NSLock()
        private var most = 0
        var value: Int { lock.withLock { most } }
        func raise(_ bytes: Int) { lock.withLock { most = max(most, bytes) } }
    }

    /// A strip that measured its own brightness and distance would show its edge. This proves that the test above can fail.
    func testPartsNeedOneScale() throws {
        let a = half(seed: 1), b = half(seed: 2), denoiser = try FilmDenoiser()
        let whole = try denoiser.denoise(a, b, width: width, height: height)
        let top = 0..<80, reach = FilmDenoiserSettings().reach
        let alone = try denoiser.denoise(rows(a, top), rows(b, top), width: width, height: top.count)
        let safe = (top.count - reach) * width
        XCTAssertNotEqual(Array(alone[..<safe]), Array(whole[..<safe]))
    }

    func testRejectsPartRowsAndTooManyRows() throws {
        let a = half(seed: 1), b = half(seed: 2)
        let strips = try FilmStrips(denoiser: FilmDenoiser(), width: width, height: 100, scale: FilmScale(a, b)) { _, _ in }
        XCTAssertThrowsError(try strips.append(rows(a, 0..<101), rows(b, 0..<101)))
        XCTAssertThrowsError(try strips.append(rows(a, 0..<2), rows(b, 0..<3)))
        var short = rows(a, 0..<2)
        short.color.removeLast()
        XCTAssertThrowsError(try strips.append(short, rows(b, 0..<2)))
        try strips.append(rows(a, 0..<100), rows(b, 0..<100))
        XCTAssertTrue(strips.isFinished)
    }
}
