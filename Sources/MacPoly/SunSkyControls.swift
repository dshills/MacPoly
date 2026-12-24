import PolyCore
import simd
import SwiftUI

/// A real sun and sky. Drag the sun across its sky, or let a place and a time put it there.
struct SunSkyControls: View {
    let editor: DocumentEditorState

    private struct City: Identifiable {
        let name: String, latitude: Double, longitude: Double, zone: String
        var id: String { name }
    }
    private static let cities = [
        City(name: "Cairo", latitude: 30.04, longitude: 31.24, zone: "Africa/Cairo"), City(name: "Cape Town", latitude: -33.92, longitude: 18.42, zone: "Africa/Johannesburg"),
        City(name: "Chicago", latitude: 41.88, longitude: -87.63, zone: "America/Chicago"), City(name: "Honolulu", latitude: 21.31, longitude: -157.86, zone: "Pacific/Honolulu"),
        City(name: "London", latitude: 51.51, longitude: -0.13, zone: "Europe/London"), City(name: "Los Angeles", latitude: 34.05, longitude: -118.24, zone: "America/Los_Angeles"),
        City(name: "Mumbai", latitude: 19.08, longitude: 72.88, zone: "Asia/Kolkata"), City(name: "New York", latitude: 40.71, longitude: -74.01, zone: "America/New_York"),
        City(name: "Paris", latitude: 48.86, longitude: 2.35, zone: "Europe/Paris"), City(name: "Reykjavík", latitude: 64.15, longitude: -21.94, zone: "Atlantic/Reykjavik"),
        City(name: "São Paulo", latitude: -23.55, longitude: -46.63, zone: "America/Sao_Paulo"), City(name: "Singapore", latitude: 1.35, longitude: 103.82, zone: "Asia/Singapore"),
        City(name: "Sydney", latitude: -33.87, longitude: 151.21, zone: "Australia/Sydney"), City(name: "Tokyo", latitude: 35.68, longitude: 139.69, zone: "Asia/Tokyo")
    ]
    private static let looks: [(title: String, elevation: Double, haze: Double)] = [
        ("Noon", 60, 0.15), ("Afternoon", 28, 0.25), ("Golden Hour", 6, 0.35), ("Sunset", 1, 0.3), ("Dusk", -4, 0.2)
    ]

    var body: some View {
        let sky = editor.snapshot.environment.sunSky
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                StudioCaption("Sun and Sky")
                Spacer()
                Toggle("Sun and Sky", isOn: Binding(get: { sky != nil }, set: { on in on ? use(Self.start) : putAway() }))
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
                    .accessibilityIdentifier("macpoly.sky.on")
            }
            if let sky { controls(sky) } else { StudioHint("A real sky with a sun you can drag, or set by place and time.") }
        }
    }

    private static let start = SunSky(placement: .angles(elevation: 6, azimuth: 235), haze: 0.35)

    private func use(_ sky: SunSky) { _ = editor.commit(editor.snapshot.commandToUse(sky)) }

    private func edit(_ change: (inout SunSky) -> Void) {
        guard let sky = editor.snapshot.environment.sunSky else { return }
        var next = sky
        change(&next)
        if next != sky { use(next) }
    }

    private func putAway() {
        var next = editor.snapshot.environment
        next.sunSky = nil
        _ = editor.commit(.updateEnvironment(next))
    }

    @ViewBuilder private func controls(_ sky: SunSky) -> some View {
        let sun = sky.sunAngles
        SkyDome(sky: sky) { elevation, azimuth in edit { $0.placement = .angles(elevation: elevation, azimuth: azimuth) } }
        HStack(spacing: 5) {
            ForEach(Self.looks, id: \.title) { look in
                Button(look.title) { edit { $0.placement = .angles(elevation: look.elevation, azimuth: sun.azimuth); $0.haze = look.haze } }
                    .controlSize(.small).fixedSize()
            }
        }
        if case .moment(let moment) = sky.placement {
            StudioSlider(title: "Time", value: moment.hour, range: 0...23.98, format: Self.clock) { value in
                edit { $0.placement = .moment(with(moment) { $0.hour = (value * 60).rounded() / 60 }) }
            }
            .accessibilityIdentifier("macpoly.sky.time")
            HStack {
                DatePicker("Date", selection: Binding(get: { Self.date(moment) }, set: { value in
                    let day = Self.calendar.dateComponents([.year, .month, .day], from: value)
                    edit { $0.placement = .moment(self.zoned(with(moment) {
                        $0.year = min(2100, max(1900, day.year ?? $0.year)); $0.month = day.month ?? $0.month; $0.day = day.day ?? $0.day
                    })) }
                }), displayedComponents: .date)
                .environment(\.calendar, Self.calendar).environment(\.timeZone, Self.calendar.timeZone)
                .font(.system(size: 12)).controlSize(.small).fixedSize()
                Spacer()
                cityMenu(moment.latitude, moment.longitude) { city in edit { $0.placement = .moment(self.moment(in: city, like: moment)) } }
            }
            HStack(spacing: 8) {
                StudioHint("Sun \(Self.height(sun.elevation)), \(Self.compass(sun.azimuth))")
                Spacer()
                Button("Place by Hand") { edit { $0.placement = .angles(elevation: sun.elevation, azimuth: sun.azimuth) } }.controlSize(.small)
            }
        } else {
            HStack(spacing: 8) {
                StudioHint("Sun \(Self.height(sun.elevation)), \(Self.compass(sun.azimuth))")
                Spacer()
                cityMenu(nil, nil) { city in edit { $0.placement = .moment(self.moment(in: city, like: nil)) } }
            }
        }
        StudioSlider(title: "Haze", value: sky.haze, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }) { value in edit { $0.haze = value } }
        StudioSlider(title: "Turn north", value: sky.northDegrees, range: -180...180, format: { "\(Int($0.rounded()))°" }) { value in edit { $0.northDegrees = value } }
            .help("Turns the whole sky around the scene, with its sun")
    }

    private func cityMenu(_ latitude: Double?, _ longitude: Double?, choose: @escaping (City) -> Void) -> some View {
        let now = Self.cities.first { $0.latitude == latitude && $0.longitude == longitude }?.name
        return Menu(now ?? (latitude == nil ? "Set by Place and Time" : "Another Place")) {
            ForEach(Self.cities) { city in Button(city.name) { choose(city) } }
        }
        .controlSize(.small).fixedSize()
        .accessibilityIdentifier("macpoly.sky.place")
    }

    private func with(_ moment: SunMoment, _ change: (inout SunMoment) -> Void) -> SunMoment {
        var next = moment
        change(&next)
        return next
    }

    /// Keeps the date and the time on the clock. Starts on a summer evening.
    private func moment(in city: City, like old: SunMoment?) -> SunMoment {
        let today = Self.calendar.dateComponents([.year], from: .now).year ?? 2026
        var next = old ?? SunMoment(latitude: 0, longitude: 0, utcOffsetHours: 0, year: today, month: city.latitude < 0 ? 12 : 6, day: 21, hour: 19)
        (next.latitude, next.longitude) = (city.latitude, city.longitude)
        return zoned(next)
    }

    /// Follows daylight saving time in the cities of the menu. Other places keep their time zone.
    private func zoned(_ moment: SunMoment) -> SunMoment {
        guard let city = Self.cities.first(where: { $0.latitude == moment.latitude && $0.longitude == moment.longitude }),
              let zone = TimeZone(identifier: city.zone) else { return moment }
        return with(moment) { $0.utcOffsetHours = Double(zone.secondsFromGMT(for: Self.date(moment))) / 3600 }
    }

    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private static func date(_ m: SunMoment) -> Date { calendar.date(from: DateComponents(year: m.year, month: m.month, day: m.day, hour: 12)) ?? .now }

    private static func clock(_ hour: Double) -> String {
        let minutes = Int((hour * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private static func height(_ degrees: Double) -> String {
        degrees < -0.8 ? "\(Int(-degrees.rounded()))° below the horizon" : "\(Int(degrees.rounded()))° high"
    }

    private static func compass(_ azimuth: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        return "in the " + names[((Int((azimuth / 45).rounded()) % 8) + 8) % 8]
    }
}

/// The whole sky as a strip, with south in the middle. The sun can be dragged to anywhere in it.
struct SkyDome: View {
    let sky: SunSky
    let place: (Double, Double) -> Void
    private static let low = -12.0, columns = 96, rows = 40

    /// Heights near the horizon matter most, so they get more room.
    private static func position(_ elevation: Double) -> Double { ((max(elevation, low) - low) / (90 - low)).squareRoot() }
    private static func elevation(_ position: Double) -> Double { low + position * position * (90 - low) }

    var body: some View {
        let sun = sky.sunAngles, picture = Self.paint(sky)
        GeometryReader { space in
            let size = space.size
            let azimuth = (sun.azimuth.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
            let spot = CGPoint(x: azimuth / 360 * size.width, y: (1 - Self.position(sun.elevation)) * size.height)
            ZStack(alignment: .topLeading) {
                if let picture { Image(decorative: picture, scale: 1).resizable().interpolation(.high) }
                HStack {
                    ForEach(["N", "E", "S", "W", "N"].indices, id: \.self) { index in
                        Text(["N", "E", "S", "W", "N"][index]).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                        if index < 4 { Spacer() }
                    }
                }
                .padding(.horizontal, 7).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 4)
                Circle().fill(.white).frame(width: 13, height: 13)
                    .overlay(Circle().strokeBorder(.black.opacity(0.25)))
                    .shadow(color: .white.opacity(sun.elevation > -1 ? 0.9 : 0), radius: 9)
                    .opacity(sun.elevation > -1 ? 1 : 0.55)
                    .position(x: min(size.width - 7, max(7, spot.x)), y: min(size.height - 7, max(7, spot.y)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let x = min(1, max(0, drag.location.x / size.width)), y = min(1, max(0, 1 - drag.location.y / size.height))
                place((Self.elevation(y) * 10).rounded() / 10, (x * 3600).rounded() / 10)
            })
        }
        .frame(height: 116)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .help("Drag the sun. Lower is warmer.")
        .accessibilityElement()
        .accessibilityLabel("Sun, \(Int(sun.elevation.rounded())) degrees high")
        .accessibilityIdentifier("macpoly.sky.dome")
        .accessibilityAdjustableAction { direction in
            place(min(90, max(Self.low, sun.elevation + (direction == .increment ? 2 : -2))), sun.azimuth)
        }
    }

    private static func paint(_ sky: SunSky) -> CGImage? {
        var level = sky
        level.northDegrees = 0
        let light = SkyLight(level)
        var pixels = [UInt8](repeating: 255, count: columns * rows * 4)
        for row in 0..<rows {
            let up = elevation(1 - (Double(row) + 0.5) / Double(rows)) * .pi / 180
            for column in 0..<columns {
                let turn = (Double(column) + 0.5) / Double(columns) * 2 * .pi
                let rgb = light.color(SIMD3(cos(up) * sin(turn), sin(up), -cos(up) * cos(turn)))
                for channel in 0..<3 {
                    let v = rgb[channel] * 0.8, shown = min(1, max(0, v * (2.51 * v + 0.03) / (v * (2.43 * v + 0.59) + 0.14)))
                    pixels[(row * columns + column) * 4 + channel] = UInt8((pow(shown, 1 / 2.2) * 255).rounded())
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: columns * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: data, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }
}
