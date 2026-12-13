import Foundation
import HealthKit
import Scoring

/// Makes the Apple Health samples for one day of band results.
enum BandHealthSamples {
    /// Each object that comes from the band has this metadata key, with the day's key as its value.
    /// The export uses it to replace a day.
    static let dayMetadataKey = "SkullsetBandDay"

    static let beatsPerMinute = HKUnit.count().unitDivided(by: .minute())

    /// The quantity and category types that the band's data goes to. Workouts are separate.
    static let sampleTypes: [HKSampleType] = [
        HKCategoryType(.sleepAnalysis), HKQuantityType(.heartRate), HKQuantityType(.stepCount),
        HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN),
        HKQuantityType(.respiratoryRate), HKQuantityType(.activeEnergyBurned),
    ]

    /// All samples of the day but the workouts.
    static func samples(for result: DayScorer.Result, day: String) -> [HKSample] {
        let metadata = [dayMetadataKey: day]
        var samples: [HKSample] = []

        func quantity(_ identifier: HKQuantityTypeIdentifier, _ value: Double, _ unit: HKUnit, from start: Int, to end: Int) {
            samples.append(HKQuantitySample(type: HKQuantityType(identifier), quantity: HKQuantity(unit: unit, doubleValue: value),
                                            start: date(start), end: date(end), metadata: metadata))
        }
        func sleep(_ value: HKCategoryValueSleepAnalysis, from start: Int, to end: Int) {
            samples.append(HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: value.rawValue,
                                            start: date(start), end: date(end), metadata: metadata))
        }

        for session in result.sleeps {
            sleep(.inBed, from: session.start, to: session.end)
            for segment in session.stages {
                sleep(sleepValue(for: segment.stage), from: segment.start, to: segment.end)
            }
            if let variability = session.heartRateVariabilitySDNN {
                quantity(.heartRateVariabilitySDNN, variability, .secondUnit(with: .milli), from: session.start, to: session.end)
            }
            if let rate = session.respiratoryRate {
                quantity(.respiratoryRate, rate, beatsPerMinute, from: session.start, to: session.end)
            }
        }
        // The resting heart rate of the day is that of the longest sleep.
        if let mainSleep = result.sleeps.max(by: { $0.secondsAsleep < $1.secondsAsleep }),
           let resting = mainSleep.restingHeartRate {
            quantity(.restingHeartRate, resting, beatsPerMinute, from: mainSleep.start, to: mainSleep.end)
        }
        for minute in result.minutes {
            if let heartRate = minute.heartRate {
                quantity(.heartRate, heartRate.rounded(), beatsPerMinute, from: minute.start, to: minute.start + 60)
            }
            if minute.steps > 0 {
                quantity(.stepCount, Double(minute.steps), .count(), from: minute.start, to: minute.start + 60)
            }
        }
        return samples
    }

    /// The energy sample that goes into a detected workout.
    static func energySample(for workout: Scoring.Workout, day: String) -> HKQuantitySample {
        HKQuantitySample(type: HKQuantityType(.activeEnergyBurned),
                         quantity: HKQuantity(unit: .kilocalorie(), doubleValue: workout.kilocalories),
                         start: date(workout.start), end: date(workout.end), metadata: [dayMetadataKey: day])
    }

    static func sleepValue(for stage: SleepStage) -> HKCategoryValueSleepAnalysis {
        switch stage {
        case .awake: .awake
        case .light: .asleepCore
        case .deep: .asleepDeep
        case .rem: .asleepREM
        }
    }

    static func date(_ seconds: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds))
    }
}

/// The workout types that the user can give to a detected workout.
enum BandWorkoutType {
    static let all: [(name: String, type: HKWorkoutActivityType)] = [
        ("Other", .other), ("Walking", .walking), ("Running", .running), ("Cycling", .cycling),
        ("Hiking", .hiking), ("Swimming", .swimming), ("Rowing", .rowing), ("Elliptical", .elliptical),
        ("Stair climbing", .stairClimbing), ("High-intensity interval training", .highIntensityIntervalTraining),
        ("Strength training", .traditionalStrengthTraining), ("Yoga", .yoga), ("Football", .soccer),
        ("Tennis", .tennis), ("Dance", .cardioDance),
    ]
}
