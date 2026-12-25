import Foundation

/// How strongly a lamp shines in each direction, measured by its maker or drawn here.
/// The strongest direction has the value 1, so a profile changes where light goes and not how bright its lamp can get.
public struct LightProfile: Sendable, Hashable, Codable {
    /// From straight ahead to straight behind, one step each degree.
    public static let rows = 181
    /// Around the axis, one step each 10 degrees, or 1 for lamps that are the same all around.
    public static let fullColumns = 36
    public static let fileSizeLimit = 8 << 20

    public let name: String
    public let columns: Int
    /// Rows after each other. A profile this short is kept in the light itself.
    public let levels: [UInt16]

    public init(name: String, columns: Int, levels: [UInt16]) throws {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isNewline }.prefix(80))
        guard columns == 1 || columns == Self.fullColumns, levels.count == columns * Self.rows, levels.contains(where: { $0 > 0 }) else {
            throw PolyCoreError.invalidOperation("This light profile is damaged.")
        }
        self.name = name.isEmpty ? "Light Profile" : name
        self.columns = columns
        self.levels = levels
    }

    private enum Keys: String, CodingKey { case name, columns, levels }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        try self.init(name: c.decode(String.self, forKey: .name), columns: c.decode(Int.self, forKey: .columns), levels: c.decode([UInt16].self, forKey: .levels))
    }

    /// `ahead` and `around` in degrees.
    private init(_ name: String, symmetric: Bool = true, _ strength: (_ ahead: Double, _ around: Double) -> Double) {
        let columns = symmetric ? 1 : Self.fullColumns
        let raw = (0..<Self.rows).flatMap { row in (0..<columns).map { max(0, strength(Double(row), Double($0) * 360 / Double(columns))) } }
        let peak = raw.max() ?? 1
        self.name = name
        self.columns = columns
        levels = raw.map { UInt16(($0 / peak * 65535).rounded()) }
    }

    /// Strength from 0 to 1. Angles in degrees.
    public func strength(ahead: Double, around: Double) -> Double {
        let y = min(180, max(0, ahead)), row = min(Self.rows - 2, Int(y)), down = y - Double(row)
        let turn = (around / 360 - (around / 360).rounded(.down)) * Double(columns)
        let column = Int(turn) % columns, across = columns == 1 ? 0 : turn - turn.rounded(.down)
        func at(_ r: Int, _ c: Int) -> Double { Double(levels[r * columns + c % columns]) / 65535 }
        let top = at(row, column) * (1 - across) + at(row, column + 1) * across
        let bottom = at(row + 1, column) * (1 - across) + at(row + 1, column + 1) * across
        return top * (1 - down) + bottom * down
    }

    /// Ready to use without a file.
    public static let builtIn: [LightProfile] = {
        func bell(_ x: Double, _ width: Double) -> Double { exp(-0.5 * (x / width) * (x / width)) }
        func edge(_ x: Double, _ end: Double, _ soft: Double) -> Double { 1 / (1 + exp((x - end) / soft)) }
        return [
            LightProfile("Pin Spot") { a, _ in bell(a, 4) + 0.05 * bell(a, 14) },
            LightProfile("Downlight") { a, _ in edge(a, 38, 3.5) * (0.75 + 0.25 * bell(a, 18)) + 0.06 * edge(a, 66, 4) },
            LightProfile("Scalloped") { a, _ in 0.55 * bell(a, 9) + bell(a - 27, 5) + 0.35 * bell(a - 44, 5) + 0.08 * edge(a, 70, 5) },
            LightProfile("Wide Batwing") { a, _ in (0.4 + 0.6 * bell(a - 55, 16)) * edge(a, 78, 3) },
            LightProfile("Up and Down") { a, _ in bell(a, 17) + 0.7 * bell(180 - a, 17) + 0.02 },
            LightProfile("Wall Washer", symmetric: false) { a, turn in
                let toward = 0.5 + 0.5 * cos(turn * .pi / 180)
                return (0.12 + 0.88 * toward * toward) * bell(a - 38 * toward, 22) * edge(a, 82, 3)
            }
        ]
    }()

    /// Reads the IES files that lamp makers offer (LM-63 of 1986 to 2019, photometry of type C).
    public init(ies data: Data, name: String) throws {
        func fail(_ message: String) -> PolyCoreError { .invalidOperation(message) }
        guard data.count <= Self.fileSizeLimit else { throw fail("This light profile is larger than 8 MB.") }
        let text = String(decoding: data, as: UTF8.self)
        let lines = text.split(whereSeparator: \.isNewline)
        guard let tilt = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("TILT=") }) else {
            throw fail("This is not an IES light profile. Its TILT line is missing.")
        }
        var numbers = [Double]()
        for line in lines[(tilt + 1)...] {
            for word in line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }) {
                guard let number = Double(word), number.isFinite else { throw fail("This light profile has '\(word.prefix(20))' where a number belongs.") }
                numbers.append(number)
            }
        }
        var place = 0
        func take(_ count: Int) throws -> [Double] {
            guard count >= 0, count <= numbers.count - place else { throw fail("This light profile ends too early.") }
            defer { place += count }
            return Array(numbers[place..<(place + count)])
        }
        func count(_ value: Double, _ limit: Int) throws -> Int {
            guard value >= 1, value <= Double(limit), value == value.rounded() else { throw fail("This light profile has an invalid number of angles.") }
            return Int(value)
        }
        if lines[tilt].trimmingCharacters(in: .whitespaces).uppercased() == "TILT=INCLUDE" {
            // The strength of a tilted lamp. MacPoly shows lamps as they were measured.
            let pairs = try count(try take(2)[1], 1000)
            _ = try take(pairs * 2)
        }
        let header = try take(13)
        let verticals = try count(header[3], 4000), horizontals = try count(header[4], 1500)
        guard header[5] == 1 else { throw fail("This light profile uses photometry of type \(header[5] == 2 ? "B" : "A"). Choose a file of type C.") }
        let down = try take(verticals), turn = try take(horizontals)
        let table = try take(verticals * horizontals)
        for list in [down, turn] where zip(list, list.dropFirst()).contains(where: { $0 >= $1 }) {
            throw fail("The angles of this light profile are not in order.")
        }
        guard down[0] >= 0, down[verticals - 1] <= 180, turn[0] >= 0, turn[horizontals - 1] <= 360 else { throw fail("The angles of this light profile are out of range.") }

        func find(_ list: [Double], _ value: Double) -> (Int, Double) {
            guard list.count > 1 else { return (0, 0) }
            let next = min(list.count - 1, max(1, list.firstIndex { $0 >= value } ?? list.count - 1))
            return (next - 1, min(1, max(0, (value - list[next - 1]) / (list[next] - list[next - 1]))))
        }
        let first = turn[0], last = turn[horizontals - 1]
        let columns = horizontals == 1 ? 1 : Self.fullColumns
        var raw = [Double]()
        raw.reserveCapacity(columns * Self.rows)
        for row in 0..<Self.rows {
            for column in 0..<columns {
                let a = Double(row)
                guard a >= down[0] - 0.5, a <= down[verticals - 1] + 0.5 else { raw.append(0); continue }
                let (v, dv) = find(down, a)
                // Makers leave out the sides that mirror measured ones.
                var side = Double(column) * 360 / Double(columns), wraps: (Int, Int, Double)?
                if last <= 90 { side = side > 180 ? 360 - side : side; side = side > 90 ? 180 - side : side }
                else if first >= 90, last <= 270 { side = side < 90 ? 180 - side : side > 270 ? 540 - side : side }
                else if last <= 180 { side = side > 180 ? 360 - side : side }
                else if side > last { wraps = (horizontals - 1, 0, (side - last) / (first + 360 - last)) }
                let (h, dh) = find(turn, side)
                let (left, right, mix) = wraps ?? (h, min(horizontals - 1, h + 1), dh)
                func at(_ h: Int) -> Double { table[h * verticals + v] * (1 - dv) + table[h * verticals + min(verticals - 1, v + 1)] * dv }
                raw.append(max(0, at(left) * (1 - mix) + at(right) * mix))
            }
        }
        guard let peak = raw.max(), peak > 0 else { throw fail("This light profile gives no light.") }
        try self.init(name: name, columns: columns, levels: raw.map { UInt16(($0 / peak * 65535).rounded()) })
    }

    public init(contentsOf url: URL) throws {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= Self.fileSizeLimit else { throw PolyCoreError.invalidOperation("This light profile is larger than 8 MB.") }
        try self.init(ies: Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
    }

    /// Two bytes for each level, for saving.
    public var packed: Data { Data(levels.flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }) }

    public init(name: String, columns: Int, packed: Data) throws {
        let bytes = [UInt8](packed)
        guard bytes.count % 2 == 0 else { throw PolyCoreError.invalidOperation("This light profile is damaged.") }
        try self.init(name: name, columns: columns, levels: stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 })
    }
}

/// What shapes the light of one lamp.
public enum LightPattern: Sendable, Hashable, Codable {
    case profile(LightProfile)
    /// A spot light projects the picture. An area light glows with it.
    case picture(ImageID)

    public var pictureID: ImageID? { if case .picture(let id) = self { id } else { nil } }
}
