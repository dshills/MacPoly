import Foundation
import PolyCore
import PolyEvaluation

/// The light groups that a final picture records, so that their strength and color can be changed afterwards.
/// Each group is one linear pass, and one more pass holds all other light. Together they are exactly the full picture.
public struct LightGroupPasses: Sendable, Equatable {
    /// Lights of further groups are part of the other light.
    public static let limit = 8
    /// The start of a pass name. Blender names its light group passes the same way.
    public static let prefix = "Combined_"
    /// Sky, glowing surfaces, fog and lights without a group.
    public static let other = "Other Light"

    /// Group names in alphabetical order.
    public let names: [String]

    /// Reads all lights, also hidden ones, so that every frame of a movie has the same passes.
    init(packet: RenderPacket, enabled: Bool) {
        guard enabled else { names = []; return }
        let found = Set(packet.lights.compactMap { $0.shaping.group.map(Self.label) }).subtracting([Self.other])
        names = Array(found.sorted().prefix(Self.limit))
    }

    /// Pass names in the order that the tracers write them.
    var passes: [String] { names.isEmpty ? [] : (names + [Self.other]).map { Self.prefix + $0 } }

    func index(of light: EvaluatedLight) -> Int? {
        light.shaping.group.flatMap { names.firstIndex(of: Self.label($0)) }
    }

    /// A film separates layer, pass and channel with dots.
    public static func label(_ group: String) -> String {
        String(group.map { $0 == "." || $0.isNewline || $0.unicodeScalars.contains { $0.value < 32 } ? "_" : $0 })
    }
}
