import Foundation

/// One stored reading from the band, about one each second.
public struct Sample: Sendable, Equatable {
    /// Seconds since 1970.
    public var time: Int
    /// Beats per minute. Zero if the band had no reading (for example, not worn).
    public var heartRate: Int
    /// Milliseconds between heartbeats.
    public var rrIntervals: [Int]
    /// The direction of gravity in the band's axes, in g.
    public var gravity: SIMD3<Float>?
    /// Degrees Celsius.
    public var skinTemperature: Double?
    /// A counter that increases with each step.
    public var stepCounter: Int?

    public init(time: Int, heartRate: Int, rrIntervals: [Int] = [], gravity: SIMD3<Float>? = nil,
                skinTemperature: Double? = nil, stepCounter: Int? = nil) {
        self.time = time
        self.heartRate = heartRate
        self.rrIntervals = rrIntervals
        self.gravity = gravity
        self.skinTemperature = skinTemperature
        self.stepCounter = stepCounter
    }
}

/// What the scores need to know about the person.
public struct Profile: Sendable, Equatable, Codable {
    public var age: Int
    public var isMale: Bool
    public var heightCentimetres: Double
    public var weightKilograms: Double
    /// Nil to estimate it from the age.
    public var maximumHeartRate: Int?

    public init(age: Int = 35, isMale: Bool = true, heightCentimetres: Double = 175,
                weightKilograms: Double = 75, maximumHeartRate: Int? = nil) {
        self.age = age
        self.isMale = isMale
        self.heightCentimetres = heightCentimetres
        self.weightKilograms = weightKilograms
        self.maximumHeartRate = maximumHeartRate
    }

    /// The given value, or the Tanaka estimate: 208 − 0.7 × age.
    public var effectiveMaximumHeartRate: Double {
        maximumHeartRate.map(Double.init) ?? 208 - 0.7 * Double(age)
    }
}

public enum SleepStage: String, Sendable, Codable, CaseIterable {
    case awake, light, deep, rem
}

public struct StageSegment: Sendable, Equatable, Codable {
    public var start: Int
    public var end: Int
    public var stage: SleepStage

    public init(start: Int, end: Int, stage: SleepStage) {
        self.start = start
        self.end = end
        self.stage = stage
    }
}

/// One period in bed, from sleep onset to the last wake.
public struct SleepSession: Sendable, Equatable, Codable {
    public var start: Int
    public var end: Int
    public var stages: [StageSegment]
    /// The lowest 5-minute mean heart rate of the session.
    public var restingHeartRate: Double?
    /// RMSSD in milliseconds, the mean of 5-minute windows.
    public var heartRateVariability: Double?
    /// SDNN in milliseconds, the mean of 5-minute windows.
    public var heartRateVariabilitySDNN: Double?
    /// Breaths per minute.
    public var respiratoryRate: Double?
    public var skinTemperature: Double?

    public init(start: Int, end: Int, stages: [StageSegment] = [], restingHeartRate: Double? = nil,
                heartRateVariability: Double? = nil, respiratoryRate: Double? = nil,
                skinTemperature: Double? = nil) {
        self.start = start
        self.end = end
        self.stages = stages
        self.restingHeartRate = restingHeartRate
        self.heartRateVariability = heartRateVariability
        self.respiratoryRate = respiratoryRate
        self.skinTemperature = skinTemperature
    }

    public func seconds(in stage: SleepStage) -> Int {
        stages.filter { $0.stage == stage }.reduce(0) { $0 + $1.end - $1.start }
    }

    public var secondsInBed: Int { end - start }
    public var secondsAsleep: Int { secondsInBed - seconds(in: .awake) }
    /// Time asleep divided by time in bed, 0 to 1.
    public var efficiency: Double {
        secondsInBed > 0 ? Double(secondsAsleep) / Double(secondsInBed) : 0
    }
}

public struct Workout: Sendable, Equatable, Codable {
    public var start: Int
    public var end: Int
    public var averageHeartRate: Double
    public var maximumHeartRate: Int
    /// 0 to 21.
    public var strain: Double
    public var kilocalories: Double
    /// Seconds in each of the five heart rate zones.
    public var zoneSeconds: [Int]
    /// True if the user started and stopped it.
    public var isManual: Bool

    public init(start: Int, end: Int, averageHeartRate: Double, maximumHeartRate: Int, strain: Double,
                kilocalories: Double, zoneSeconds: [Int], isManual: Bool = false) {
        self.start = start
        self.end = end
        self.averageHeartRate = averageHeartRate
        self.maximumHeartRate = maximumHeartRate
        self.strain = strain
        self.kilocalories = kilocalories
        self.zoneSeconds = zoneSeconds
        self.isManual = isManual
    }
}

/// The results for one calendar day. Each value is nil if there is not sufficient data.
public struct DayMetrics: Sendable, Equatable, Codable {
    /// 0 to 100.
    public var recovery: Double?
    /// Time asleep divided by sleep need, 0 to 100.
    public var sleepPerformance: Double?
    public var secondsAsleep: Int?
    public var sleepNeedSeconds: Int?
    public var heartRateVariability: Double?
    public var restingHeartRate: Double?
    public var respiratoryRate: Double?
    public var skinTemperature: Double?
    /// Percent. The band does not give this value. Skullset does not use it.
    public var bloodOxygen: Double?
    /// 0 to 21.
    public var strain: Double?
    public var kilocalories: Double?
    public var steps: Int?
    public var averageHeartRate: Double?
    public var maximumHeartRate: Int?
    public var zoneSeconds: [Int]?
    /// 0 to 3, the mean of the waking hours.
    public var stress: Double?

    public init() {}
}
