import Metal

/// How much one graphics command may do. It starts small, as if every scene were heavy, and follows the measured time.
///
/// Long commands freeze the whole screen, and very long ones make macOS reset the graphics chip. So a light scene gets large commands,
/// which are quicker, and a heavy one keeps small ones. The size changes no picture, because every pixel and sample has its own address.
final class TraceWork {
    /// Seconds. Two refreshes of a 60 Hz screen are about 33 ms.
    static let short = 0.012, long = 0.030
    static let most = 1920 * 1080 * 8
    /// Tests set this to cut a picture into pieces of one size, and compare.
    @TaskLocal static var onlySize: Int?

    private let least: Int, initial: Int
    private var limit: Int
    /// Pixels times samples.
    private(set) var size: Int

    /// `fixed` work never grows, for smoke, whose time jumps from one part of the picture to the next.
    init(start: Int, fixed: Bool = false) {
        let fixed = fixed || Self.onlySize != nil, start = max(1, Self.onlySize ?? start)
        size = start
        initial = start
        least = max(1, start / 4)
        limit = fixed ? start : max(start, Self.most)
    }

    /// `amount` is what the finished command really had to do. The last strip of a picture is often much smaller.
    func measured(seconds: Double, amount: Int) {
        guard seconds > 0, seconds.isFinite, limit > least, Self.onlySize == nil else { return }
        if seconds > Self.long {
            size = max(least, min(size, Int(Double(amount) * Self.long * 0.7 / seconds)))
        } else if seconds < Self.short, amount * 2 > size {
            size = min(limit, size * 2)
        }
    }

    /// Don't repeat a command that just lost the GPU at its old size.
    /// Retain the cap for this picture, even if the first rows replay quickly.
    func backOffAfterReset() {
        guard Self.onlySize == nil else { return }
        limit = max(least, min(initial, size / 2))
        size = limit
    }

    func rows(width: Int, samples: Int, left: Int) -> Int {
        min(left, max(1, size / max(1, width * samples)))
    }
}
