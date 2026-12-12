//
//  Daylight.swift
//  rain
//
//  How light it is outside right now, worked out from the clock alone.
//

import Foundation

/// Which light the scene behind the glass is seen in.
enum RainTimeOfDay: Int {
    case auto, day, night
}

enum Daylight {
    /// `day`: 0 (night) … 1 (full daylight). `dusk`: 0 … 1, peaking while the sun is on the horizon.
    struct Level { var day: Float; var dusk: Float }

    static func level(for mode: RainTimeOfDay, at date: Date = Date(), in zone: TimeZone = .current) -> Level {
        switch mode {
        case .day: return Level(day: 1, dusk: 0)
        case .night: return Level(day: 0, dusk: 0)
        case .auto:
            let el = sunElevation(at: date, in: zone)
            let x = min(max((el + 6) / 12, 0), 1)                // civil twilight: -6° … +6°
            return Level(day: Float(x * x * (3 - 2 * x)), dusk: Float(max(0, 1 - abs(el) / 8)))
        }
    }

    /// The sun's height above the horizon in degrees. The screen saver has no access to the
    /// location, so this assumes a mid latitude (40°, south of the equator for time zones that
    /// are) and takes the local clock, without daylight saving time, as solar time. Sunrise and
    /// sunset follow the seasons and land within the hour of the real ones in most places.
    static func sunElevation(at date: Date, in zone: TimeZone) -> Double {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let standard = date.addingTimeInterval(-zone.daylightSavingTimeOffset(for: date))
        let c = cal.dateComponents([.hour, .minute, .second], from: standard)
        let hours = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
        let dayOfYear = Double(cal.ordinality(of: .day, in: .year, for: standard) ?? 1)
        let rad = Double.pi / 180
        let declination = -23.44 * cos(2 * .pi * (dayOfYear + 10) / 365) * rad
        let latitude = (isSouthern(zone) ? -40.0 : 40.0) * rad
        let hourAngle = (hours - 12) * 15 * rad
        let s = sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hourAngle)
        return asin(min(max(s, -1), 1)) / rad
    }

    private static func isSouthern(_ zone: TimeZone) -> Bool {
        let id = zone.identifier
        return ["Australia/", "Antarctica/", "Pacific/Auckland", "Pacific/Chatham", "Pacific/Fiji",
                "America/Sao_Paulo", "America/Argentina/", "America/Buenos_Aires", "America/Santiago",
                "America/Montevideo", "America/Asuncion", "America/La_Paz", "America/Lima",
                "Africa/Johannesburg", "Africa/Maputo", "Africa/Harare", "Africa/Windhoek",
                "Africa/Lusaka", "Africa/Gaborone", "Indian/Mauritius", "Indian/Reunion"]
            .contains { id.hasPrefix($0) }
    }
}
