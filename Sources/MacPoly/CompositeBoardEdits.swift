import Foundation
import PolyCore

extension [CompositeOperation] {
    /// Operations for the menu, by purpose. The best matches of a search come first.
    func matching(_ text: String) -> [(category: CompositeCategory, operations: [CompositeOperation])] {
        let words = text.lowercased().split(separator: " ")
        func leads(_ item: CompositeOperation) -> Bool { !words.isEmpty && item.info.title.lowercased().hasPrefix(words[0]) }
        return CompositeCategory.allCases.compactMap { category in
            let found = filter { item in
                let info = item.info
                guard info.category == category else { return false }
                let whole = "\(info.title) \(info.help) \(category.rawValue)".lowercased()
                return words.allSatisfy { whole.contains($0) }
            }
            return found.isEmpty ? nil : (category, found.filter(leads) + found.filter { !leads($0) })
        }
    }
}

// The ramp and curve editors were made for material nodes. Both store the same numbers.
extension CompositeEffect {
    var materialRamp: ShaderColorRamp {
        get { ShaderColorRamp(stops: stops.map { .init($0.position, $0.color) }) }
        set { stops = newValue.stops.map { Stop($0.position, $0.color) } }
    }

    var materialCurves: ShaderColorCurves {
        get {
            var curves = ShaderColorCurves()
            for channel in ShaderColorCurves.Channel.allCases { curves[channel] = self[curve: Channel(rawValue: channel.rawValue) ?? .combined] }
            return curves
        }
        set { for channel in ShaderColorCurves.Channel.allCases { self[curve: Channel(rawValue: channel.rawValue) ?? .combined] = newValue[channel] } }
    }
}
