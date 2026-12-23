import Foundation

extension Sequence where Element == UInt8 {
    /// Lowercase hexadecimal text, two digits per byte. Cache keys and content
    /// hashes are built for every object in every frame, so this avoids Foundation formatting.
    public var hexText: String {
        let bytes = Array(self)
        return String(unsafeUninitializedCapacity: bytes.count * 2) { text in
            func digit(_ value: UInt8) -> UInt8 { value < 10 ? 48 + value : 87 + value }
            for (i, byte) in bytes.enumerated() {
                text[2 * i] = digit(byte >> 4)
                text[2 * i + 1] = digit(byte & 15)
            }
            return bytes.count * 2
        }
    }
}
