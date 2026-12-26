import PolyCore
import PolyEvaluation
import SwiftUI

/// Rain and snow over the whole scene, from one click.
struct WeatherControls: View {
    let editor: DocumentEditorState

    private static let kinds: [(title: String, symbol: String, weather: WeatherSettings?)] = [
        ("Fair", "sun.max", nil), ("Rain", "cloud.rain", WeatherSettings(kind: .rain)), ("Snow", "cloud.snow", WeatherSettings(kind: .snow)),
        ("Storm", "cloud.bolt.rain", WeatherSettings(kind: .rain, amount: 0.95, windSpeed: WeatherSettings.stormWind))
    ]

    var body: some View {
        let weather = editor.snapshot.environment.weather
        VStack(alignment: .leading, spacing: 8) {
            StudioCaption("Weather")
            HStack(spacing: 6) {
                ForEach(Self.kinds, id: \.title) { item in
                    let isOn = isOn(item.weather, now: weather)
                    Button { choose(item.weather) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.symbol).font(.system(size: 15)).frame(height: 18)
                            Text(item.title).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .foregroundStyle(isOn ? Color.accentColor : Color.primary)
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("macpoly.weather.\(item.title.lowercased())")
                }
            }
            if let weather {
                StudioSlider(title: "Amount", value: weather.amount, range: 0...1, labelWidth: 104, format: { "\(Int(($0 * 100).rounded())) %" }) { value in
                    change {
                        let usual = $0.wetness == WeatherSettings.usualWetness($0.kind, amount: $0.amount)
                        $0.amount = value
                        if usual { $0.wetness = WeatherSettings.usualWetness($0.kind, amount: value) }
                    }
                }
                StudioSlider(title: "Wind (m/s)", value: weather.windSpeed, range: 0...20, labelWidth: 104, format: { String(format: "%.1f", $0) }) { value in change { $0.windSpeed = value } }
                StudioSlider(title: "Wind direction", value: weather.windDirection, range: 0...360, labelWidth: 104, format: { "\(Int($0.rounded()))°" }) { value in
                    change { $0.windDirection = value }
                }
                .help("Where the wind blows to, seen from above. 90° is along the red axis.")
                Toggle("Wet ground", isOn: Binding(get: { weather.wetness > 0 }, set: { on in
                    change { $0.wetness = on ? WeatherSettings.usualWetness(.rain, amount: $0.amount) : 0 }
                }))
                .help("Darker, shinier ground with puddles wherever rain gets to. Your materials stay as they are.")
            } else {
                StudioHint("Rain or snow falls over the whole scene and stays outside of roofs.")
            }
        }
    }

    private func isOn(_ item: WeatherSettings?, now: WeatherSettings?) -> Bool {
        guard let item, let now else { return item == nil && now == nil }
        return item.kind == now.kind && item.isStorm == now.isStorm
    }

    private func choose(_ item: WeatherSettings?) {
        guard !isOn(item, now: editor.snapshot.environment.weather) else { return }
        guard var next = item else { return set(nil) }
        if let now = editor.snapshot.environment.weather {
            (next.windDirection, next.scale) = (now.windDirection, now.scale)
        } else {
            let bounds = SceneEvaluator().evaluate(snapshot: editor.snapshot).sceneBounds
            if bounds.isValid { next.scale = DocumentSnapshot.weatherScale(span: (bounds.max - bounds.min).max()) }
        }
        set(next)
    }

    private func change(_ edit: (inout WeatherSettings) -> Void) {
        guard var next = editor.snapshot.environment.weather else { return }
        edit(&next)
        set(next)
    }

    private func set(_ weather: WeatherSettings?) {
        if let command = editor.snapshot.commandToSet(weather: weather) { _ = editor.commit(command) }
    }
}
