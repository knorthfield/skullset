import Foundation

/// A personal normal value: the mean and spread of the last nights.
public struct Baseline: Sendable, Equatable {
    public var mean: Double
    public var standardDeviation: Double

    /// The number of nights before a baseline is usable.
    public static let minimumNights = 4

    /// - Parameters:
    ///   - values: one value for each night, the most recent 30 are used.
    ///   - minimumSpread: the smallest spread, so that a very regular person does not get extreme scores.
    public init?(values: [Double], minimumSpread: Double) {
        let recent = Array(values.suffix(30))
        guard recent.count >= Self.minimumNights, let mean = recent.mean else { return nil }
        let variance = recent.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(recent.count - 1)
        self.mean = mean
        standardDeviation = max(minimumSpread, variance.squareRoot())
    }

    public var normalRange: ClosedRange<Double> {
        (mean - standardDeviation)...(mean + standardDeviation)
    }

    func deviations(of value: Double) -> Double {
        (value - mean) / standardDeviation
    }
}

/// Recovery from 0 to 100: how ready the body is, compared with the person's own normal values.
///
/// Heart rate variability has the most weight. This is an open estimate. It is not the formula of the band's maker.
public enum Recovery {
    public struct Baselines: Sendable {
        public var heartRateVariability: Baseline?
        public var restingHeartRate: Baseline?
        public var respiratoryRate: Baseline?
        public var skinTemperature: Baseline?

        public init(history: [DayMetrics]) {
            heartRateVariability = Baseline(values: history.compactMap(\.heartRateVariability), minimumSpread: 5)
            restingHeartRate = Baseline(values: history.compactMap(\.restingHeartRate), minimumSpread: 2)
            respiratoryRate = Baseline(values: history.compactMap(\.respiratoryRate), minimumSpread: 0.5)
            skinTemperature = Baseline(values: history.compactMap(\.skinTemperature), minimumSpread: 0.3)
        }
    }

    /// Nil until there is a heart rate variability baseline (4 nights).
    public static func score(heartRateVariability: Double?, restingHeartRate: Double?, sleepPerformance: Double?,
                             respiratoryRate: Double?, skinTemperature: Double?, baselines: Baselines) -> Double? {
        guard let heartRateVariability, let variabilityBaseline = baselines.heartRateVariability else { return nil }
        var terms: [(weight: Double, value: Double)] = [(0.55, variabilityBaseline.deviations(of: heartRateVariability))]
        if let restingHeartRate, let baseline = baselines.restingHeartRate {
            terms.append((0.20, -baseline.deviations(of: restingHeartRate)))
        }
        if let sleepPerformance {
            terms.append((0.15, (sleepPerformance / 100 - 0.85) / 0.12))
        }
        if let respiratoryRate, let baseline = baselines.respiratoryRate {
            terms.append((0.05, -baseline.deviations(of: respiratoryRate)))
        }
        if let skinTemperature, let baseline = baselines.skinTemperature {
            terms.append((0.05, -abs(baseline.deviations(of: skinTemperature))))
        }
        let total = terms.reduce(0) { $0 + $1.weight }
        let combined = terms.reduce(0) { $0 + $1.weight * $1.value } / total
        // A person at their normal values gets about 58.
        return 100 / (1 + exp(-1.6 * (combined + 0.2)))
    }
}
