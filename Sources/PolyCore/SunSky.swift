import Foundation
import simd

/// A clear sky with its sun. The sky picture and the linked sun light both take their direction from here.
public struct SunSky: Sendable, Hashable, Codable {
    /// Where the sun stands.
    public enum Placement: Sendable, Hashable, Codable {
        /// Degrees above the horizon, and degrees clockwise from north.
        case angles(elevation: Double, azimuth: Double)
        case moment(SunMoment)
    }

    public static let hazeRange = 0.0...1.0

    public var placement: Placement
    /// Turns north, and the sun with it, clockwise from -Z. East is +X when this is zero.
    public var northDegrees: Double
    /// 0 is mountain air and 1 is a milky summer day.
    public var haze: Double
    /// The sun light that follows this sky. The light keeps its own brightness, color and softness.
    public var sunLightID: ObjectID?
    /// Shows stars, a full moon and a blue glow once the sun is well below the horizon. Projects from before this keep their dark night.
    public var starryNight: Bool

    /// A new sky at night is a starry one, unless told otherwise.
    public init(placement: Placement = .angles(elevation: 35, azimuth: 135), northDegrees: Double = 0, haze: Double = 0.25, sunLightID: ObjectID? = nil,
                starryNight: Bool? = nil) {
        self.placement = placement
        self.northDegrees = northDegrees
        self.haze = haze
        self.sunLightID = sunLightID
        self.starryNight = false
        self.starryNight = starryNight ?? isNight
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(placement: try c.decode(Placement.self, forKey: .placement), northDegrees: try c.decode(Double.self, forKey: .northDegrees),
                  haze: try c.decode(Double.self, forKey: .haze), sunLightID: try c.decodeIfPresent(ObjectID.self, forKey: .sunLightID),
                  starryNight: try c.decodeIfPresent(Bool.self, forKey: .starryNight) ?? false)
    }

    /// Degrees above the horizon, and degrees clockwise from north.
    public var sunAngles: (elevation: Double, azimuth: Double) {
        switch placement {
        case .angles(let elevation, let azimuth): (elevation, azimuth)
        case .moment(let moment): moment.sunAngles
        }
    }

    /// Unit vector from the scene to the sun.
    public var directionToSun: SIMD3<Double> {
        let (elevation, azimuth) = sunAngles
        let up = elevation * .pi / 180, turn = (azimuth + northDegrees) * .pi / 180
        return SIMD3(cos(up) * sin(turn), sin(up), -cos(up) * cos(turn))
    }

    public func validate() throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        guard Self.hazeRange.contains(haze) else { throw fail("Haze must be 0 to 1.") }
        guard (-360.0...360).contains(northDegrees) else { throw fail("North must be -360 to 360 degrees.") }
        switch placement {
        case .angles(let elevation, let azimuth):
            guard (-90.0...90).contains(elevation), (-360.0...360).contains(azimuth) else {
                throw fail("The sun must stand -90 to 90 degrees high, in a direction of -360 to 360 degrees.")
            }
        case .moment(let moment): try moment.validate()
        }
    }

    /// Stable text for the document hash and for picture caches.
    public var fingerprint: String {
        let place: String
        switch placement {
        case .angles(let elevation, let azimuth): place = "angles|\(elevation.bitPattern)|\(azimuth.bitPattern)"
        case .moment(let m):
            place = "moment|\(m.latitude.bitPattern)|\(m.longitude.bitPattern)|\(m.utcOffsetHours.bitPattern)|\(m.year)|\(m.month)|\(m.day)|\(m.hour.bitPattern)"
        }
        let night = starryNight ? "|starry" : ""
        return "\(place)|\(northDegrees.bitPattern)|\(haze.bitPattern)|\(sunLightID?.uuidString ?? "none")\(night)"
    }
}

public extension EnvironmentSettings {
    /// What to call a sky that hides the painted one. Nil while the painted sky shows.
    var ownSkyTitle: String? { sunSky != nil ? "Sun and Sky" : hdriImageID != nil ? "Sky Picture" : nil }

    /// What the renderers read. A calculated sky stands in for the preset, the picture and their rotation.
    var forRendering: EnvironmentSettings {
        guard let sunSky else {
            guard showsSoftAurora else { return self }
            var next = self
            next.ambientIntensity = nightGlow(1)
            return next
        }
        var next = self
        next.ambientIntensity = nightGlow(sunSky.nightAmount)
        let height = sunSky.sunAngles.elevation
        // The live view takes its simple fill colors from a preset, so choose the closest one.
        next.preset = height > 10 ? .daylight : height > -4 ? .sunset : .imperialTwilight
        next.hdriImageID = nil
        next.hdriRotationDegrees = 0
        return next
    }

    /// How much more of a night sky's light matte surfaces get than mirrors do. In a deep night at the usual setting this is
    /// four times as much, so that shapes and colors can be made out. 1 for every other sky.
    var nightLift: Double {
        let night = sunSky?.nightAmount ?? (showsSoftAurora ? 1 : 0)
        guard night > 0, ambientIntensity > 0 else { return 1 }
        return 1 + (min(4, max(1, 3.5 / ambientIntensity)) - 1) * night
    }

    /// Eyes that are used to the dark see more of the glow of a night sky, so it lights objects up to two and a half times as strongly.
    /// It never gets brighter on them than the sky itself, a stronger setting stays, and the visible sky does not change.
    private func nightGlow(_ night: Double) -> Double {
        ambientIntensity + (max(ambientIntensity, min(1, ambientIntensity * 2.5)) - ambientIntensity) * night
    }
}

public extension DocumentSnapshot {
    /// Loads a sky picture and shows it, as one step. It has no earlier look to keep, so it gives all its sunlight in older projects too.
    func commandToUse(picture: ImageResource) -> DocumentCommand {
        var next = environment
        next.hdriImageID = picture.id
        next.hdriVisibleInBackground = true
        next.fullSkyLight = true
        // Like a painted sky, it takes the place of a calculated one, which would hide it.
        next.sunSky = nil
        return .batch(commands: [.addImage(image: picture), .updateEnvironment(next)], label: "Use Sky Picture")
    }

    /// Shows this sky behind the scene. The first one takes over a sun light from the scene, or brings its own.
    func commandToUse(_ sky: SunSky) -> DocumentCommand {
        var sky = sky, next = environment, commands = [DocumentCommand]()
        let isFirst = environment.sunSky == nil
        if isFirst, sky.sunLightID == nil {
            if let sun = objectOrder.first(where: { id in
                guard case .directional? = objects[id]?.kind.lightData?.kind else { return false }
                return effectiveRenderVisible(objectID: id)
            }) {
                sky.sunLightID = sun
            } else {
                let names = Set(objects.values.map(\.name))
                let name = names.contains("Sun") ? (2...).lazy.map { "Sun \($0)" }.first { !names.contains($0) }! : "Sun"
                let sun = SceneObject(name: name, collectionID: rootCollectionID, transform: Transform(translation: [0, 6, 0]),
                                      kind: .light(LightData(kind: .directional, intensity: 4.5, shaping: .init(sunAngleDegrees: LightShaping.realSunAngle))))
                commands.append(.addObject(object: sun))
                sky.sunLightID = sun.id
            }
        }
        next.sunSky = sky
        if isFirst { next.hdriVisibleInBackground = true }
        commands.append(.updateEnvironment(next))
        return commands.count == 1 ? commands[0] : .batch(commands: commands, label: "Use Sun and Sky")
    }
}

/// A place on Earth and a time on its clocks.
public struct SunMoment: Sendable, Hashable, Codable {
    /// Degrees, positive to the north.
    public var latitude: Double
    /// Degrees, positive to the east.
    public var longitude: Double
    /// Hours that the clocks there are ahead of UTC, with daylight saving time.
    public var utcOffsetHours: Double
    public var year: Int
    public var month: Int
    public var day: Int
    /// 13.5 is half past one in the afternoon.
    public var hour: Double

    public init(latitude: Double, longitude: Double, utcOffsetHours: Double, year: Int, month: Int, day: Int, hour: Double) {
        self.latitude = latitude
        self.longitude = longitude
        self.utcOffsetHours = utcOffsetHours
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
    }

    public func validate() throws {
        guard (-90.0...90).contains(latitude), (-180.0...180).contains(longitude), (-12.0...14).contains(utcOffsetHours) else {
            throw PolyCoreError.invalidOperation("Give a latitude of -90 to 90, a longitude of -180 to 180 and a time zone of -12 to 14 hours.")
        }
        guard (1900...2100).contains(year), (1...12).contains(month), (1...Self.days(in: month, of: year)).contains(day), (0.0..<24).contains(hour) else {
            throw PolyCoreError.invalidOperation("Give a real date from 1900 to 2100 and a time from 0:00 to 23:59.")
        }
    }

    public static func days(in month: Int, of year: Int) -> Int {
        switch month {
        case 2: (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Low precision solar coordinates from the Astronomical Almanac, good to about 0.01 degree from 1950 to 2050.
    public var sunAngles: (elevation: Double, azimuth: Double) {
        let shift = (month - 14) / 12
        let julian = 1461 * (year + 4800 + shift) / 4 + 367 * (month - 2 - 12 * shift) / 12 - 3 * ((year + 4900 + shift) / 100) / 4 + day - 32075
        let utc = hour - utcOffsetHours
        let n = Double(julian) - 0.5 + utc / 24 - 2_451_545
        let radians = Double.pi / 180
        let anomaly = (357.528 + 0.9856003 * n) * radians
        let longitudeOfSun = (280.460 + 0.9856474 * n + 1.915 * sin(anomaly) + 0.020 * sin(2 * anomaly)) * radians
        let tilt = (23.439 - 0.0000004 * n) * radians
        let ascension = atan2(cos(tilt) * sin(longitudeOfSun), cos(longitudeOfSun))
        let declination = asin(sin(tilt) * sin(longitudeOfSun))
        let sidereal = (18.697374558 + 24.06570982441908 * n) * 15 * radians + longitude * radians
        let turn = sidereal - ascension, place = latitude * radians
        let elevation = asin(min(1, max(-1, sin(place) * sin(declination) + cos(place) * cos(declination) * cos(turn))))
        let azimuth = atan2(-sin(turn) * cos(declination), sin(declination) * cos(place) - cos(declination) * sin(place) * cos(turn))
        return (elevation / radians, (azimuth / radians + 360).truncatingRemainder(dividingBy: 360))
    }
}
