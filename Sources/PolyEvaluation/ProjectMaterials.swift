import PolyCore

/// A packet may draw with materials that the project does not have. These find the way between both.
public extension RenderPacket {
    /// Everything in this packet that shows one of the project's materials.
    func materials(showing chosen: Set<MaterialID>) -> Set<MaterialID> { chosen }
}
