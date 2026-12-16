import Foundation
import Testing
@testable import Scoring

@Suite struct HeartRateVariabilityTests {
    @Test func rmssdOfAlternatingIntervalsIsTheirDifference() {
        let intervals = (0..<40).map { $0.isMultiple(of: 2) ? 800 : 850 }
        #expect(HeartRateVariability.rmssd(intervals) == 50)
    }

    @Test func needs20GoodIntervals() {
        #expect(HeartRateVariability.rmssd(Array(repeating: 800, count: 19)) == nil)
    }

    @Test func removesAnIntervalThatIsFarFromItsNeighbours() {
        var intervals = Array(repeating: 800, count: 30)
        intervals[10] = 1400
        intervals[20] = 100
        #expect(HeartRateVariability.cleaned(intervals) == Array(repeating: 800, count: 28))
    }

    @Test func findsTheBreathingRate() throws {
        // A breath each 4 seconds: 15 each minute.
        var time = 0.0
        var intervals: [Int] = []
        while time < 300 {
            let interval = 1000 + 60 * sin(time * 2 * .pi / 4)
            intervals.append(Int(interval))
            time += interval / 1000
        }
        let rate = try #require(HeartRateVariability.respiratoryRate(intervals))
        #expect(abs(rate - 15) < 1.5)
    }
}

@Suite struct StrainTests {
    @Test func noLoadIsZero() {
        #expect(Strain.score(zoneSeconds: [0, 0, 0, 0, 0]) == 0)
    }

    @Test func aDayInTheTopZoneIs21() {
        #expect(abs(Strain.score(zoneSeconds: [0, 0, 0, 0, 86400]) - 21) < 0.0001)
    }

    @Test(arguments: [(100.0, 0), (125.0, 1), (139.0, 2), (150.0, 3), (165.0, 4), (180.0, 5)])
    func zonesAreSharesOfTheReserve(heartRate: Double, zone: Int) {
        // Resting 50 and maximum 190: the reserve is 140.
        #expect(Strain.zone(heartRate: heartRate, resting: 50, maximum: 190) == zone)
    }

    @Test func energyAtRestIsTheRestingRate() {
        let profile = Profile(age: 40, isMale: true, heightCentimetres: 180, weightKilograms: 80)
        let perDay = 88.362 + 13.397 * 80 + 4.799 * 180 - 5.677 * 40
        let rate = Energy.kilocaloriesPerMinute(heartRate: 55, resting: 50, profile: profile)
        #expect(abs(rate - perDay / 1440) < 0.0001)
    }

    @Test func energyIncreasesWithHeartRate() {
        let profile = Profile()
        let easy = Energy.kilocaloriesPerMinute(heartRate: 120, resting: 50, profile: profile)
        let hard = Energy.kilocaloriesPerMinute(heartRate: 170, resting: 50, profile: profile)
        #expect(hard > easy)
        #expect(easy > Energy.kilocaloriesPerMinute(heartRate: 60, resting: 50, profile: profile))
    }
}

@Suite struct RecoveryTests {
    func history(nights: Int) -> [DayMetrics] {
        (0..<nights).map { night in
            var metrics = DayMetrics()
            metrics.heartRateVariability = 60 + Double(night % 3) * 5
            metrics.restingHeartRate = 50 + Double(night % 2)
            return metrics
        }
    }

    @Test func thereIsNoScoreBeforeFourNights() {
        let baselines = Recovery.Baselines(history: history(nights: 3))
        #expect(Recovery.score(heartRateVariability: 60, restingHeartRate: 50, sleepPerformance: 85,
                               respiratoryRate: nil, skinTemperature: nil, baselines: baselines) == nil)
    }

    @Test func normalValuesGiveAbout58() throws {
        let baselines = Recovery.Baselines(history: history(nights: 12))
        let mean = try #require(baselines.heartRateVariability?.mean)
        let resting = try #require(baselines.restingHeartRate?.mean)
        let score = try #require(Recovery.score(
            heartRateVariability: mean, restingHeartRate: resting, sleepPerformance: 85,
            respiratoryRate: nil, skinTemperature: nil, baselines: baselines))
        #expect(abs(score - 58) < 1)
    }

    @Test func higherVariabilityGivesAHigherScore() throws {
        let baselines = Recovery.Baselines(history: history(nights: 12))
        func score(_ variability: Double) -> Double? {
            Recovery.score(heartRateVariability: variability, restingHeartRate: 50, sleepPerformance: 85,
                           respiratoryRate: nil, skinTemperature: nil, baselines: baselines)
        }
        let low = try #require(score(45)), high = try #require(score(80))
        #expect(low < 34)
        #expect(high > 67)
    }
}

@Suite struct DayScorerTests {
    let dayStart = 1_700_006_400  // A multiple of 86400.
    var result: DayScorer.Result {
        DayScorer.score(dayStart: dayStart, dayEnd: dayStart + 86400,
                        samples: Simulation.day(startingAt: dayStart), history: [], profile: Profile())
    }

    @Test func findsTheNight() throws {
        let sleep = try #require(result.sleeps.first)
        #expect(result.sleeps.count == 1)
        #expect(abs(sleep.start - (dayStart - 3600)) < 20 * 60)
        #expect(abs(sleep.end - (dayStart + 7 * 3600)) < 20 * 60)
        #expect(sleep.efficiency > 0.85)
        #expect(sleep.seconds(in: .deep) > 30 * 60)
        #expect(sleep.seconds(in: .rem) > 30 * 60)
        #expect(sleep.stages.first?.start == sleep.start)
        #expect(sleep.stages.last?.end == sleep.end)
        #expect(try #require(sleep.heartRateVariabilitySDNN) > 0)
        #expect(result.minutes.allSatisfy { (dayStart..<(dayStart + 86400)).contains($0.start) })
        #expect(result.minutes.count > 1000)
    }

    @Test func measuresTheNight() throws {
        let metrics = result.metrics
        let resting = try #require(metrics.restingHeartRate)
        #expect((45...50).contains(resting))
        let variability = try #require(metrics.heartRateVariability)
        #expect((20...120).contains(variability))
        let breathing = try #require(metrics.respiratoryRate)
        #expect(abs(breathing - 15) < 2)
        let temperature = try #require(metrics.skinTemperature)
        #expect(abs(temperature - 33.5) < 0.1)
        let performance = try #require(metrics.sleepPerformance)
        #expect(performance > 85)
        #expect(metrics.recovery == nil)
    }

    @Test func findsTheWorkoutAndTheStrain() throws {
        let workout = try #require(result.workouts.first)
        #expect(result.workouts.count == 1)
        #expect(abs(workout.start - (dayStart + 18 * 3600)) <= 120)
        #expect(abs((workout.end - workout.start) - 40 * 60) <= 240)
        #expect(workout.averageHeartRate > 140)
        #expect(!workout.isManual)
        let strain = try #require(result.metrics.strain)
        #expect((6...16).contains(strain))
        #expect(try #require(result.metrics.steps) > 1000)
        #expect(try #require(result.metrics.kilocalories) > 1500)
    }

    @Test func givesARecoveryWhenThereIsAHistory() throws {
        var history: [DayMetrics] = []
        for night in 0..<5 {
            let start = dayStart + night * 86400
            history.append(DayScorer.score(dayStart: start, dayEnd: start + 86400,
                                           samples: Simulation.day(startingAt: start, seed: UInt64(night + 1)),
                                           history: history, profile: Profile()).metrics)
        }
        #expect(history[3].recovery == nil)
        let recovery = try #require(history[4].recovery)
        #expect((20...95).contains(recovery))
    }

    @Test func aBandThatIsNotWornGivesNoSleep() {
        let samples = (0..<(20 * 3600)).map { Sample(time: dayStart - 12 * 3600 + $0, heartRate: 0, gravity: SIMD3(0, 0, 1)) }
        let result = DayScorer.score(dayStart: dayStart, dayEnd: dayStart + 86400, samples: samples,
                                     history: [], profile: Profile())
        #expect(result.sleeps.isEmpty)
        #expect(result.metrics.strain == nil)
    }

    @Test func aManualWorkoutIsKept() throws {
        let manual = (dayStart + 10 * 3600)..<(dayStart + 10 * 3600 + 1800)
        let result = DayScorer.score(dayStart: dayStart, dayEnd: dayStart + 86400,
                                     samples: Simulation.day(startingAt: dayStart), history: [],
                                     profile: Profile(), manualWorkouts: [manual])
        #expect(result.workouts.count == 2)
        #expect(result.workouts[0].isManual)
        #expect(result.workouts[0].start == manual.lowerBound)
    }
}

@Suite struct StepTests {
    private func steps(_ samples: [Sample]) -> Int {
        Minute.minutes(from: samples).reduce(0) { $0 + $1.steps }
    }

    @Test func stepsAreTheSumOfTheCounterDifferences() {
        #expect(steps([Sample(time: 0, heartRate: 60, stepCounter: 5336), Sample(time: 1, heartRate: 60, stepCounter: 5338),
                       Sample(time: 2, heartRate: 60, stepCounter: 5362)]) == 26)
    }

    @Test func stepsAcrossAGapGoToTheMinuteOfTheLaterSample() {
        let minutes = Minute.minutes(from: [Sample(time: 0, heartRate: 60, stepCounter: 100),
                                            Sample(time: 7200, heartRate: 60, stepCounter: 500)])
        #expect(minutes.map(\.steps) == [0, 400])
    }

    @Test func theCounterCanStartAgainFromZero() {
        #expect(steps([Sample(time: 0, heartRate: 60, stepCounter: 65530), Sample(time: 1, heartRate: 60, stepCounter: 4)]) == 10)
    }

    @Test func aDifferenceOf512OrMoreIsIgnored() {
        #expect(steps([Sample(time: 0, heartRate: 60, stepCounter: 9000), Sample(time: 1, heartRate: 60, stepCounter: 20),
                       Sample(time: 2, heartRate: 60, stepCounter: 25)]) == 5)
    }

    @Test func aSampleWithNoCounterDoesNotLoseSteps() {
        #expect(steps([Sample(time: 0, heartRate: 60, stepCounter: 100), Sample(time: 1, heartRate: 60),
                       Sample(time: 2, heartRate: 60, stepCounter: 130)]) == 30)
    }
}

@Suite struct EnergyAndHeartbeatTests {
    let dayStart = 1_700_006_400
    var result: DayScorer.Result {
        DayScorer.score(dayStart: dayStart, dayEnd: dayStart + 86400,
                        samples: Simulation.day(startingAt: dayStart), history: [], profile: Profile())
    }

    @Test func eachMinuteHasRestingAndActiveEnergyThatAddUpToTheDayTotal() throws {
        let result = result
        let resting = Energy.restingKilocaloriesPerMinute(profile: Profile())
        #expect(result.minutes.allSatisfy { $0.restingKilocalories == resting && $0.activeKilocalories >= 0 })
        let total = result.minutes.reduce(0) { $0 + $1.restingKilocalories + $1.activeKilocalories }
        #expect(abs(total - (try #require(result.metrics.kilocalories))) < 0.001)
        #expect(result.minutes.contains { $0.activeKilocalories > 0 })
    }

    @Test func eachSleepHasHeartbeatsInTimeOrder() throws {
        let result = result
        let sleep = try #require(result.sleeps.first)
        let beats = try #require(result.sleepHeartbeats.first)
        #expect(result.sleepHeartbeats.count == result.sleeps.count)
        #expect(beats.count > 10_000)
        #expect(beats.first?.precededByGap == false)
        #expect(zip(beats, beats.dropFirst()).allSatisfy { $0.time < $1.time })
        #expect(try #require(beats.last).time <= Double(sleep.end - sleep.start) + 60)
    }

    @Test func aBadIntervalAndAnEmptyMinuteMakeAGap() {
        let samples = [
            Sample(time: 0, heartRate: 60, rrIntervals: [1000, 1000, 5000, 1000]),
            Sample(time: 120, heartRate: 60, rrIntervals: [1000]),
        ]
        let minutes = DayScorer.score(dayStart: 0, dayEnd: 600, samples: samples, history: [], profile: Profile()).minutes
        let beats = HeartRateVariability.heartbeats(in: minutes, from: 0)
        #expect(beats.map(\.time) == [1, 2, 8, 121])
        #expect(beats.map(\.precededByGap) == [false, false, true, true])
    }
}
