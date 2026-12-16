import Foundation

/// The samples of one minute, reduced to what the scores use.
public struct Minute: Sendable {
    /// Seconds since 1970, a multiple of 60.
    public var start: Int
    /// Mean of the readings above zero. Nil if the band had no heart rate in this minute.
    public var heartRate: Double?
    var maximumHeartRate: Int = 0
    /// The part of the minute in which the wrist moved, 0 to 1.
    var movement: Double = 0
    var rrIntervals: [Int] = []
    var skinTemperature: Double?
    public var steps: Int = 0
    /// The energy that the body uses at rest in this minute.
    public var restingKilocalories: Double = 0
    /// The energy above the resting energy in this minute.
    public var activeKilocalories: Double = 0

    /// A change of the gravity direction below this, in g, is "still".
    static let stillThreshold: Float = 0.01
    static let maximumStepDifference = 512

    /// Groups samples (in time order) into minutes. Minutes with no samples are not in the result.
    static func minutes(from samples: [Sample]) -> [Minute] {
        var result: [Minute] = []
        var index = 0
        var previous: Sample?
        var previousStepCounter: Int?
        while index < samples.count {
            let start = samples[index].time / 60 * 60
            var minute = Minute(start: start)
            var heartRates: [Int] = []
            var moving = 0, compared = 0
            var temperatures: [Double] = []
            while index < samples.count, samples[index].time < start + 60 {
                let sample = samples[index]
                if sample.heartRate > 0 { heartRates.append(sample.heartRate) }
                minute.rrIntervals += sample.rrIntervals
                if let temperature = sample.skinTemperature { temperatures.append(temperature) }
                if let previous, sample.time - previous.time <= 5 {
                    if let now = sample.gravity, let before = previous.gravity {
                        compared += 1
                        let change = now - before
                        if (change * change).sum().squareRoot() >= stillThreshold { moving += 1 }
                    }
                }
                // Steps are counted across a gap in the samples too, and across samples with no counter: the band
                // counts while it is not in range. The steps go to the minute of the later sample.
                if let now = sample.stepCounter, let before = previousStepCounter {
                    // The counter is 16 bits and can start again from zero.
                    let steps = (now - before + 65536) % 65536
                    // A larger difference is a counter reset or bad data.
                    if steps < maximumStepDifference { minute.steps += steps }
                }
                previous = sample
                previousStepCounter = sample.stepCounter ?? previousStepCounter
                index += 1
            }
            if !heartRates.isEmpty {
                minute.heartRate = Double(heartRates.reduce(0, +)) / Double(heartRates.count)
                minute.maximumHeartRate = heartRates.max() ?? 0
            }
            minute.movement = compared > 0 ? Double(moving) / Double(compared) : 0
            if !temperatures.isEmpty {
                minute.skinTemperature = temperatures.reduce(0, +) / Double(temperatures.count)
            }
            result.append(minute)
        }
        return result
    }
}

extension Array where Element == Double {
    var mean: Double? { isEmpty ? nil : reduce(0, +) / Double(count) }

    /// The value at the given part of the sorted values, 0 to 1.
    func percentile(_ part: Double) -> Double? {
        guard !isEmpty else { return nil }
        let sorted = sorted()
        return sorted[Swift.min(count - 1, Int(part * Double(count)))]
    }
}
