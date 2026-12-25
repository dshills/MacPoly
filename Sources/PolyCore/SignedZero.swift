import Foundation

extension Data {
    /// JSON in which every number that is minus zero is written as zero. Text in quotes stays as it is.
    func withoutSignedZeros() -> Data {
        let minus = UInt8(ascii: "-"), quote = UInt8(ascii: "\""), slash = UInt8(ascii: "\\"), zero = UInt8(ascii: "0"), dot = UInt8(ascii: ".")
        guard contains(minus) else { return self }
        let bytes = [UInt8](self)
        var result = [UInt8](), isText = false, i = 0
        result.reserveCapacity(bytes.count)
        while i < bytes.count {
            let byte = bytes[i]
            if isText, byte == slash, i + 1 < bytes.count {
                result += [byte, bytes[i + 1]]
                i += 2
                continue
            }
            if byte == quote { isText.toggle() }
            if !isText, byte == minus, i == 0 || bytes[i - 1] != UInt8(ascii: "e") && bytes[i - 1] != UInt8(ascii: "E") {
                var end = i + 1
                while end < bytes.count, bytes[end] == zero || bytes[end] == dot { end += 1 }
                let isNumberOver = end == bytes.count || !(bytes[end] >= zero && bytes[end] <= UInt8(ascii: "9") || bytes[end] == UInt8(ascii: "e") || bytes[end] == UInt8(ascii: "E"))
                if end > i + 1, isNumberOver { i += 1; continue }
            }
            result.append(byte)
            i += 1
        }
        return Data(result)
    }
}
