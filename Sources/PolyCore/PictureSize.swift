/// Picture sizes that people know by name.
public enum PictureSize: String, CaseIterable, Sendable {
    case hd = "HD", uhd4K = "4K", uhd8K = "8K", uhd16K = "16K"

    /// Accepts any letter case.
    public init?(name: String) {
        guard let size = Self.allCases.first(where: { $0.rawValue == name.uppercased() }) else { return nil }
        self = size
    }

    public var width: Int { height / 9 * 16 }

    public var height: Int {
        switch self {
        case .hd: 1080
        case .uhd4K: 2160
        case .uhd8K: 4320
        case .uhd16K: 8640
        }
    }
}
