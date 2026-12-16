import Foundation

/// One heartbeat of a series.
public struct Heartbeat: Sendable, Equatable {
    /// Seconds after the start of the series.
    public var time: Double
    /// True if the time from the beat before this one is not known.
    public var precededByGap: Bool
}

/// Heart rate variability as RMSSD (Task Force 1996), after removal of bad intervals.
public enum HeartRateVariability {
    static let validRange = 300...2000
    static let minimumBeats = 20

    /// Removes intervals that cannot be real heartbeats: out of range, or more than 20 % from the
    /// median of the five intervals around them (the rule of Malik et al.).
    public static func cleaned(_ intervals: [Int]) -> [Int] {
        let inRange = intervals.filter(validRange.contains)
        return inRange.indices.compactMap { index in
            let window = inRange[max(0, index - 2)...min(inRange.count - 1, index + 2)]
            guard window.count == 5 else { return inRange[index] }
            let median = Double(window.sorted()[2])
            return abs(Double(inRange[index]) - median) <= 0.2 * median ? inRange[index] : nil
        }
    }

    /// The times of the heartbeats in the minutes (in time order), from their intervals.
    ///
    /// An interval that cannot be a real heartbeat, and a minute with no intervals, make a gap.
    /// - Parameter start: the start of the series, seconds since 1970.
    public static func heartbeats(in minutes: [Minute], from start: Int) -> [Heartbeat] {
        var beats: [Heartbeat] = []
        var time = 0.0
        var isAfterGap = false
        for minute in minutes {
            let minuteTime = Double(minute.start - start)
            // The intervals do not fill the time to this minute: some beats are missing.
            if minuteTime - time > 2 {
                time = minuteTime
                isAfterGap = true
            }
            for interval in minute.rrIntervals {
                time += Double(interval) / 1000
                if validRange.contains(interval) {
                    beats.append(Heartbeat(time: time, precededByGap: isAfterGap && !beats.isEmpty))
                    isAfterGap = false
                } else {
                    isAfterGap = true
                }
            }
        }
        return beats
    }

    /// RMSSD in milliseconds, or nil if there are fewer than 20 good intervals.
    public static func rmssd(_ intervals: [Int]) -> Double? {
        let clean = cleaned(intervals)
        guard clean.count >= minimumBeats else { return nil }
        let squares = zip(clean, clean.dropFirst()).map { pair in
            let difference = Double(pair.1 - pair.0)
            return difference * difference
        }
        return (squares.reduce(0, +) / Double(squares.count)).squareRoot()
    }

    /// SDNN in milliseconds: the standard deviation of the good intervals. Nil if there are fewer than 20.
    /// Apple Health stores heart rate variability as SDNN.
    public static func sdnn(_ intervals: [Int]) -> Double? {
        let clean = cleaned(intervals).map(Double.init)
        guard clean.count >= minimumBeats, let mean = clean.mean else { return nil }
        return (clean.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(clean.count - 1)).squareRoot()
    }

    /// Breaths per minute, from the rise and fall of the intervals with each breath.
    /// Nil if the intervals do not show a regular rhythm.
    public static func respiratoryRate(_ intervals: [Int]) -> Double? {
        let clean = cleaned(intervals).map(Double.init)
        guard clean.count >= 40 else { return nil }
        // Remove the slow drift, then find the peaks.
        let detrended = clean.indices.map { index in
            let window = clean[max(0, index - 7)...min(clean.count - 1, index + 7)]
            return clean[index] - window.reduce(0, +) / Double(window.count)
        }
        var beatTime = 0.0
        var peakTimes: [Double] = []
        for index in detrended.indices {
            beatTime += clean[index] / 1000
            guard index > 0, index < detrended.count - 1,
                  detrended[index] > detrended[index - 1], detrended[index] >= detrended[index + 1],
                  detrended[index] > 0 else { continue }
            if let last = peakTimes.last, beatTime - last < 2 { continue }
            peakTimes.append(beatTime)
        }
        let breaths = zip(peakTimes, peakTimes.dropFirst()).map { $1 - $0 }.filter { (2...10).contains($0) }
        guard breaths.count >= 5 else { return nil }
        return 60 / breaths.sorted()[breaths.count / 2]
    }
}
