import Metal

/// How much one graphics command may do. It starts small, as if every scene were heavy, and follows the measured time.
///
/// Long commands freeze the whole screen, and very long ones make macOS reset the graphics chip. So a light scene gets large commands,
/// which are quicker, and a heavy one keeps small ones. The size changes no picture, because every pixel and sample has its own address.
final class TraceWork {
    /// Seconds. Two refreshes of a 60 Hz screen are about 33 ms.
    static let short = 0.012, long = 0.030
    static let most = 1920 * 1080 * 8

    private let least: Int, limit: Int
    /// Pixels times samples.
    private(set) var size: Int

    /// `fixed` work never grows, for smoke, whose time jumps from one part of the picture to the next.
    init(start: Int, fixed: Bool = false) {
        size = max(1, start)
        least = max(1, start / 4)
        limit = fixed ? size : max(size, Self.most)
    }

    /// `amount` is what the finished command really had to do. The last strip of a picture is often much smaller.
    func measured(seconds: Double, amount: Int) {
        guard seconds > 0, seconds.isFinite, limit > least else { return }
        if seconds > Self.long {
            size = max(least, min(size, Int(Double(amount) * Self.long * 0.7 / seconds)))
        } else if seconds < Self.short, amount * 2 > size {
            size = min(limit, size * 2)
        }
    }

    func rows(width: Int, samples: Int, left: Int) -> Int {
        min(left, max(1, size / max(1, width * samples)))
    }
}
