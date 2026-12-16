import Foundation

/// Calculates all results of one calendar day from the band's samples.
public enum DayScorer {
    public struct Result: Sendable {
        /// The sleep sessions that ended on this day.
        public var sleeps: [SleepSession]
        public var workouts: [Workout]
        public var metrics: DayMetrics
        /// The minutes of this day that have samples.
        public var minutes: [Minute]
        /// The heartbeats of each sleep session, in the order of `sleeps`.
        public var sleepHeartbeats: [[Heartbeat]]
    }

    public static let defaultSleepNeedSeconds = 8 * 3600

    /// - Parameters:
    ///   - dayStart: the first second of the day, local time.
    ///   - dayEnd: the first second of the next day.
    ///   - samples: in time order. They must start at least 12 hours before `dayStart`, so that the
    ///     night is complete.
    ///   - history: the results of the days before this one, oldest first.
    ///   - manualWorkouts: the periods that the user recorded as a workout.
    public static func score(dayStart: Int, dayEnd: Int, samples: [Sample], history: [DayMetrics],
                             profile: Profile, manualWorkouts: [Range<Int>] = []) -> Result {
        let minutes = Minute.minutes(from: samples)
        var today = minutes.filter { (dayStart..<dayEnd).contains($0.start) }
        var metrics = DayMetrics()

        // Sleep.
        let sleeps = SleepDetector.sessions(in: minutes).filter { (dayStart..<dayEnd).contains($0.end) }
        let sleepHeartbeats = sleeps.map { sleep in
            HeartRateVariability.heartbeats(in: minutes.filter { (sleep.start..<sleep.end).contains($0.start) },
                                            from: sleep.start)
        }
        let mainSleep = sleeps.max { $0.secondsAsleep < $1.secondsAsleep }
        if let mainSleep {
            let asleep = sleeps.reduce(0) { $0 + $1.secondsAsleep }
            metrics.secondsAsleep = asleep
            metrics.sleepNeedSeconds = defaultSleepNeedSeconds
            metrics.sleepPerformance = min(100, 100 * Double(asleep) / Double(defaultSleepNeedSeconds))
            metrics.heartRateVariability = mainSleep.heartRateVariability
            metrics.restingHeartRate = mainSleep.restingHeartRate
            metrics.respiratoryRate = mainSleep.respiratoryRate
            metrics.skinTemperature = mainSleep.skinTemperature
            metrics.recovery = Recovery.score(
                heartRateVariability: mainSleep.heartRateVariability, restingHeartRate: mainSleep.restingHeartRate,
                sleepPerformance: metrics.sleepPerformance, respiratoryRate: mainSleep.respiratoryRate,
                skinTemperature: mainSleep.skinTemperature, baselines: Recovery.Baselines(history: history))
        }

        // Heart rate, strain and energy.
        let heartRates = today.compactMap(\.heartRate)
        guard !heartRates.isEmpty else {
            return Result(sleeps: sleeps, workouts: [], metrics: metrics, minutes: today, sleepHeartbeats: sleepHeartbeats)
        }
        let resting = metrics.restingHeartRate ?? history.compactMap(\.restingHeartRate).last
            ?? heartRates.percentile(0.05) ?? 60
        let maximum = max(profile.effectiveMaximumHeartRate, resting + 1)
        metrics.averageHeartRate = heartRates.mean
        metrics.maximumHeartRate = today.map(\.maximumHeartRate).max()
        let zoneSeconds = Strain.zoneSeconds(of: today, resting: resting, maximum: maximum)
        metrics.zoneSeconds = zoneSeconds
        metrics.strain = Strain.score(zoneSeconds: zoneSeconds)
        let restingEnergy = Energy.restingKilocaloriesPerMinute(profile: profile)
        for index in today.indices {
            today[index].restingKilocalories = restingEnergy
            today[index].activeKilocalories = Energy.kilocaloriesPerMinute(
                heartRate: today[index].heartRate, resting: resting, profile: profile) - restingEnergy
        }
        metrics.kilocalories = today.reduce(0) { $0 + $1.restingKilocalories + $1.activeKilocalories }
        if samples.contains(where: { $0.stepCounter != nil }) {
            metrics.steps = today.reduce(0) { $0 + $1.steps }
        }
        metrics.stress = stress(of: today, sleeps: sleeps, resting: resting, maximum: maximum)

        // Workouts.
        let asleep = sleeps.map { $0.start..<$0.end }
        var periods = manualWorkouts.map { (range: $0, isManual: true) }
        for range in detectedWorkouts(in: today, resting: resting, maximum: maximum)
        where !periods.contains(where: { $0.range.overlaps(range) }) && !asleep.contains(where: { $0.overlaps(range) }) {
            periods.append((range, false))
        }
        let workouts = periods.sorted { $0.range.lowerBound < $1.range.lowerBound }.compactMap { period in
            workout(in: period.range, isManual: period.isManual, minutes: today, resting: resting, maximum: maximum)
        }
        return Result(sleeps: sleeps, workouts: workouts, metrics: metrics, minutes: today, sleepHeartbeats: sleepHeartbeats)
    }

    /// Periods of 10 minutes or more with a raised heart rate and a moving wrist.
    private static func detectedWorkouts(in minutes: [Minute], resting: Double, maximum: Double) -> [Range<Int>] {
        let activeLimit = resting + 0.4 * (maximum - resting)
        var runs: [Range<Int>] = []
        for minute in minutes {
            guard let heartRate = minute.heartRate, heartRate >= activeLimit, minute.movement >= 0.5 else { continue }
            if let last = runs.last, minute.start - last.upperBound <= 180 {
                runs[runs.count - 1] = last.lowerBound..<(minute.start + 60)
            } else {
                runs.append(minute.start..<(minute.start + 60))
            }
        }
        return runs.filter { $0.count >= 600 }
    }

    private static func workout(in range: Range<Int>, isManual: Bool, minutes: [Minute], resting: Double,
                                maximum: Double) -> Workout? {
        let period = minutes.filter { range.contains($0.start) }
        guard let average = period.compactMap(\.heartRate).mean else { return nil }
        let zoneSeconds = Strain.zoneSeconds(of: period, resting: resting, maximum: maximum)
        return Workout(
            start: range.lowerBound, end: range.upperBound, averageHeartRate: average,
            maximumHeartRate: period.map(\.maximumHeartRate).max() ?? 0,
            strain: Strain.score(zoneSeconds: zoneSeconds),
            kilocalories: period.reduce(0) { $0 + $1.restingKilocalories + $1.activeKilocalories },
            zoneSeconds: zoneSeconds, isManual: isManual)
    }

    /// Stress from 0 to 3: a raised heart rate while the body is still and awake.
    private static func stress(of minutes: [Minute], sleeps: [SleepSession], resting: Double, maximum: Double) -> Double? {
        let levels: [Double] = minutes.compactMap { minute in
            guard let heartRate = minute.heartRate, minute.movement < 0.15,
                  !sleeps.contains(where: { ($0.start..<$0.end).contains(minute.start) }) else { return nil }
            // A still, awake body is usually about 10 % of the reserve above its resting rate.
            let raised = (heartRate - resting) / (maximum - resting) - 0.1
            return min(3, max(0, raised / 0.25 * 3))
        }
        return levels.count >= 30 ? levels.mean : nil
    }
}
