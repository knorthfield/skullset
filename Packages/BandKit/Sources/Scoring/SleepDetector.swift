import Foundation

/// Finds sleep in the minutes of a day and gives each minute an approximate stage.
///
/// The stages are an estimate from movement, heart rate and heart rate variability. They are not
/// a medical measurement. Light and deep sleep are the least certain.
enum SleepDetector {
    static let minimumSleepMinutes = 60
    static let maximumGapMinutes = 20

    static func sessions(in minutes: [Minute]) -> [SleepSession] {
        let worn = minutes.filter { $0.heartRate != nil }
        guard let medianHeartRate = worn.compactMap(\.heartRate).percentile(0.5) else { return [] }
        let isRestful = restfulFlags(worn)

        // Runs of restful minutes with no large gap in the data.
        var runs: [Range<Int>] = []
        var runStart: Int?
        for index in worn.indices {
            let gapBefore = index > 0 && worn[index].start - worn[index - 1].start > maximumGapMinutes * 60
            if let start = runStart, !isRestful[index] || gapBefore {
                runs.append(start..<index)
                runStart = nil
            }
            if isRestful[index], runStart == nil { runStart = index }
        }
        if let start = runStart { runs.append(start..<worn.count) }

        return runs.compactMap { run in
            let night = Array(worn[run])
            guard night.count >= minimumSleepMinutes,
                  let meanHeartRate = night.compactMap(\.heartRate).mean,
                  meanHeartRate <= 1.05 * medianHeartRate else { return nil }
            return session(from: night)
        }
    }

    /// A minute is restful if the wrist was still for at least 70 % of the 15 minutes around it.
    private static func restfulFlags(_ minutes: [Minute]) -> [Bool] {
        minutes.indices.map { index in
            let window = minutes[max(0, index - 7)...min(minutes.count - 1, index + 7)]
            let still = window.filter { $0.movement < 0.15 }.count
            return Double(still) >= 0.7 * Double(window.count)
        }
    }

    private static func session(from night: [Minute]) -> SleepSession {
        let heartRates = night.compactMap(\.heartRate)
        let windows = fiveMinuteWindows(night)
        let variabilities = windows.compactMap(\.rmssd)
        let lowHeartRate = heartRates.percentile(0.25) ?? 0
        let highHeartRate = heartRates.percentile(0.6) ?? .infinity
        let highVariability = variabilities.percentile(0.7) ?? .infinity
        let highSpread = windows.map(\.heartRateSpread).percentile(0.65) ?? .infinity

        var stages: [SleepStage] = night.indices.map { index in
            let window = windows[index / 5]
            let heartRate = night[index].heartRate ?? 0
            let isStill = night[index].movement <= 0.10
            if night[index].movement >= 0.15, heartRate >= highHeartRate { return .awake }
            if isStill, heartRate <= lowHeartRate, (window.rmssd ?? 0) >= highVariability { return .deep }
            if isStill, heartRate >= highHeartRate, window.heartRateSpread >= highSpread { return .rem }
            return .light
        }
        stages = smoothed(stages)
        // REM sleep does not occur in the first 15 minutes.
        for index in stages.indices.prefix(15) where stages[index] == .rem { stages[index] = .light }

        var session = SleepSession(start: night[0].start, end: night[night.count - 1].start + 60)
        for (index, stage) in stages.enumerated() {
            let start = night[index].start
            if let last = session.stages.last, last.stage == stage, last.end == start {
                session.stages[session.stages.count - 1].end = start + 60
            } else {
                session.stages.append(StageSegment(start: start, end: start + 60, stage: stage))
            }
        }
        session.restingHeartRate = windows.compactMap(\.heartRate).min()
        session.heartRateVariability = variabilities.mean
        session.heartRateVariabilitySDNN = windows.compactMap { HeartRateVariability.sdnn($0.rrIntervals) }.mean
        session.respiratoryRate = windows.compactMap { HeartRateVariability.respiratoryRate($0.rrIntervals) }
            .percentile(0.5)
        session.skinTemperature = night.compactMap(\.skinTemperature).mean
        return session
    }

    private struct Window {
        var heartRate: Double?
        var heartRateSpread: Double
        var rrIntervals: [Int]
        var rmssd: Double?
    }

    private static func fiveMinuteWindows(_ night: [Minute]) -> [Window] {
        stride(from: 0, to: night.count, by: 5).map { start in
            let minutes = night[start..<min(start + 5, night.count)]
            let heartRates = minutes.compactMap(\.heartRate)
            let mean = heartRates.mean
            let spread = mean.map { mean in
                (heartRates.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(heartRates.count)).squareRoot()
            } ?? 0
            let intervals = minutes.flatMap(\.rrIntervals)
            return Window(heartRate: heartRates.count >= 3 ? mean : nil, heartRateSpread: spread,
                          rrIntervals: intervals, rmssd: HeartRateVariability.rmssd(intervals))
        }
    }

    /// Replaces each stage with the most frequent stage of the five minutes around it.
    private static func smoothed(_ stages: [SleepStage]) -> [SleepStage] {
        stages.indices.map { index in
            let window = stages[max(0, index - 2)...min(stages.count - 1, index + 2)]
            let counts = Dictionary(grouping: window, by: { $0 }).mapValues(\.count)
            let best = counts.values.max() ?? 0
            return counts[stages[index]] == best ? stages[index]
                : SleepStage.allCases.first { counts[$0] == best } ?? stages[index]
        }
    }
}
