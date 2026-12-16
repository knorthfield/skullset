import Foundation

/// Cardiovascular load on a scale from 0 to 21.
///
/// Each minute adds a weight of 1 to 5 from its heart rate zone. The zones are parts of the heart
/// rate reserve (maximum minus resting): 50, 60, 70, 80 and 90 %. The sum goes on a logarithmic
/// scale, so that 24 hours in the top zone gives 21.
public enum Strain {
    public static let maximum = 21.0
    static let zoneLimits = [0.5, 0.6, 0.7, 0.8, 0.9]

    /// The zone of a heart rate: 0 below the first zone, then 1 to 5.
    public static func zone(heartRate: Double, resting: Double, maximum: Double) -> Int {
        guard maximum > resting else { return 0 }
        let reserve = (heartRate - resting) / (maximum - resting)
        return zoneLimits.filter { reserve >= $0 }.count
    }

    /// The strain for a number of seconds in each of the five zones.
    public static func score(zoneSeconds: [Int]) -> Double {
        let load = zip(zoneSeconds, 1...5).reduce(0.0) { $0 + Double($1.0) / 60 * Double($1.1) }
        return maximum * log(load + 1) / log(7201)
    }

    static func zoneSeconds(of minutes: [Minute], resting: Double, maximum: Double) -> [Int] {
        var seconds = [0, 0, 0, 0, 0]
        for minute in minutes {
            guard let heartRate = minute.heartRate else { continue }
            let zone = zone(heartRate: heartRate, resting: resting, maximum: maximum)
            if zone > 0 { seconds[zone - 1] += 60 }
        }
        return seconds
    }
}

/// Energy use from heart rate: Keytel et al. (2005) when active, and the revised Harris-Benedict
/// resting rate when not. An estimate only.
public enum Energy {
    /// Kilocalories that the body uses at rest in one minute.
    public static func restingKilocaloriesPerMinute(profile: Profile) -> Double {
        let weight = profile.weightKilograms, height = profile.heightCentimetres, age = Double(profile.age)
        let restingPerDay = profile.isMale
            ? 88.362 + 13.397 * weight + 4.799 * height - 5.677 * age
            : 447.593 + 9.247 * weight + 3.098 * height - 4.330 * age
        return restingPerDay / 1440
    }

    /// Kilocalories for one minute, resting energy included.
    public static func kilocaloriesPerMinute(heartRate: Double?, resting: Double, profile: Profile) -> Double {
        let weight = profile.weightKilograms, age = Double(profile.age)
        let restingRate = restingKilocaloriesPerMinute(profile: profile)
        let activeLimit = resting + 0.3 * (profile.effectiveMaximumHeartRate - resting)
        guard let heartRate, heartRate >= activeLimit else { return restingRate }
        let activeRate = profile.isMale
            ? (-55.0969 + 0.6309 * heartRate + 0.1988 * weight + 0.2017 * age) / 4.184
            : (-20.4022 + 0.4472 * heartRate - 0.1263 * weight + 0.074 * age) / 4.184
        return max(restingRate, activeRate)
    }
}
