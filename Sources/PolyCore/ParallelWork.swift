import Dispatch

/// Race-free data-parallel helpers.
///
/// Each result is initialized exactly once into its own slot of a freshly allocated array, so no
/// two threads ever mutate shared Swift collection storage.
public enum ParallelWork {
    /// Evaluates `body` for every index in `0..<count` concurrently and returns the results in index order.
    public static func map<T: Sendable>(count: Int, _ body: @Sendable (Int) -> T) -> [T] {
        guard count > 0 else { return [] }
        return [T](unsafeUninitializedCapacity: count) { buffer, initializedCount in
            let slots = ResultSlots(base: buffer.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: count) { index in
                (slots.base + index).initialize(to: body(index))
            }
            initializedCount = count
        }
    }
}

/// Each worker initializes only its own slot. concurrentPerform joins all
/// workers before the caller publishes the array or releases the buffer.
private struct ResultSlots<T: Sendable>: @unchecked Sendable {
    let base: UnsafeMutablePointer<T>
}
