import Foundation
import HealthKit
import Scoring
import Testing
@testable import Skullset

struct BandHealthSamplesTests {
    private let dayStart = 1_700_006_400  // A multiple of 86400.

    private func result(manualWorkouts: [Range<Int>] = []) -> DayScorer.Result {
        DayScorer.score(dayStart: dayStart, dayEnd: dayStart + 86400, samples: Simulation.day(startingAt: dayStart),
                        history: [], profile: Profile(), manualWorkouts: manualWorkouts)
    }

    private func samples(of identifier: HKQuantityTypeIdentifier, in samples: [HKSample]) -> [HKQuantitySample] {
        samples.compactMap { $0 as? HKQuantitySample }.filter { $0.quantityType == HKQuantityType(identifier) }
    }

    @Test func eachSampleHasTheDayKey() {
        let samples = BandHealthSamples.samples(for: result(), day: "2023-11-15")
        #expect(!samples.isEmpty)
        #expect(samples.allSatisfy { $0.metadata?[BandHealthSamples.dayMetadataKey] as? String == "2023-11-15" })
    }

    @Test func sleepHasOneInBedSampleAndStagesThatFillIt() throws {
        let result = result()
        let session = try #require(result.sleeps.first)
        let sleep = BandHealthSamples.samples(for: result, day: "day").compactMap { $0 as? HKCategorySample }

        let inBed = sleep.filter { $0.value == HKCategoryValueSleepAnalysis.inBed.rawValue }
        #expect(inBed.map(\.startDate) == [BandHealthSamples.date(session.start)])
        #expect(inBed.map(\.endDate) == [BandHealthSamples.date(session.end)])

        let stages = sleep.filter { $0.value != HKCategoryValueSleepAnalysis.inBed.rawValue }
        #expect(stages.count == session.stages.count)
        #expect(stages.reduce(0) { $0 + $1.endDate.timeIntervalSince($1.startDate) } == TimeInterval(session.secondsInBed))
        #expect(stages.contains { $0.value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue })
        #expect(stages.contains { $0.value == HKCategoryValueSleepAnalysis.asleepREM.rawValue })
    }

    @Test func stepsAddUpToTheDayTotal() throws {
        let result = result()
        let steps = samples(of: .stepCount, in: BandHealthSamples.samples(for: result, day: "day"))
        let total = steps.reduce(0) { $0 + $1.quantity.doubleValue(for: .count()) }
        #expect(total == Double(try #require(result.metrics.steps)))
        #expect(total > 0)
    }

    @Test func heartRateIsOneSampleForEachMinuteWithAReading() {
        let result = result()
        let heartRates = samples(of: .heartRate, in: BandHealthSamples.samples(for: result, day: "day"))
        #expect(heartRates.count == result.minutes.filter { $0.heartRate != nil }.count)
        #expect(heartRates.allSatisfy { $0.endDate.timeIntervalSince($0.startDate) == 60 })
    }

    @Test func theNightGivesRestingHeartRateVariabilityAndRespiratoryRate() {
        let all = BandHealthSamples.samples(for: result(), day: "day")
        #expect(samples(of: .restingHeartRate, in: all).count == 1)
        #expect(samples(of: .heartRateVariabilitySDNN, in: all).count == 1)
        #expect(samples(of: .respiratoryRate, in: all).count <= 1)
    }

    @Test func aLiftingSessionReplacesTheDetectedWorkout() throws {
        let detected = try #require(result().workouts.first)
        #expect(!detected.isManual)

        let withLifting = result(manualWorkouts: [(detected.start + 300)..<(detected.end - 300)])
        #expect(withLifting.workouts.filter { !$0.isManual }.isEmpty)
    }

    @Test func theEnergySampleCoversTheWorkout() throws {
        let result = result()
        let workout = try #require(result.workouts.first)
        let energy = BandHealthSamples.energySample(for: workout, minutes: result.minutes, day: "day")
        #expect(energy.startDate == BandHealthSamples.date(workout.start))
        #expect(energy.endDate == BandHealthSamples.date(workout.end))
        let kilocalories = energy.quantity.doubleValue(for: .kilocalorie())
        #expect(kilocalories > 0)
        #expect(kilocalories < workout.kilocalories)
    }

    private func kilocalories(_ samples: [HKQuantitySample]) -> Double {
        samples.reduce(0) { $0 + $1.quantity.doubleValue(for: .kilocalorie()) }
    }

    @Test func restingAndActiveEnergyAddUpToTheDayTotal() throws {
        let result = result()
        let all = BandHealthSamples.samples(for: result, day: "day")
        let total = kilocalories(samples(of: .basalEnergyBurned, in: all)) + kilocalories(samples(of: .activeEnergyBurned, in: all))
        #expect(abs(total - (try #require(result.metrics.kilocalories))) < 0.001)
        #expect(samples(of: .basalEnergyBurned, in: all).count == result.minutes.count)
    }

    @Test func theActiveEnergyOfAWorkoutIsNotCountedTwice() throws {
        let result = result()
        let workout = try #require(result.workouts.first)
        let all = samples(of: .activeEnergyBurned, in: BandHealthSamples.samples(for: result, day: "day"))
        let withoutWorkout = samples(of: .activeEnergyBurned, in: BandHealthSamples.samples(
            for: result, day: "day", omittingActiveEnergyOf: [workout]))
        let ofWorkout = BandHealthSamples.energySample(for: workout, minutes: result.minutes, day: "day")
        #expect(abs(kilocalories(withoutWorkout) + kilocalories([ofWorkout]) - kilocalories(all)) < 0.001)
        #expect(withoutWorkout.count < all.count)
    }

    @Test(arguments: [(0.0, 1.0), (2.1, 1.0), (10.5, 5.0), (14.0, 7.0), (21.0, 10.0)])
    func strainBecomesAnEffortScoreFrom1To10(strain: Double, effort: Double) {
        #expect(BandHealthSamples.effortScore(forStrain: strain) == effort)
    }

    @Test func theEffortSampleCoversTheWorkout() throws {
        let workout = try #require(result().workouts.first)
        let effort = BandHealthSamples.effortSample(for: workout, day: "day")
        #expect(effort.startDate == BandHealthSamples.date(workout.start))
        #expect(effort.endDate == BandHealthSamples.date(workout.end))
        #expect((1...10).contains(effort.quantity.doubleValue(for: .appleEffortScore())))
        #expect(effort.metadata?[BandHealthSamples.dayMetadataKey] as? String == "day")
    }
}
