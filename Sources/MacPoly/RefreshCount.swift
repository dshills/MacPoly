/// How often parts of the interface were worked out again. Only the interface checks read it.
@MainActor
enum RefreshCount {
#if DEBUG
    static var counts: [String: Int] = [:]
#endif

    static func add(_ part: String) {
#if DEBUG
        counts[part, default: 0] += 1
#endif
    }
}
