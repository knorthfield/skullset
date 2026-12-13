import Foundation

/// Makes samples that look like a real day. For tests and for the app's sample data only.
public enum Simulation {
    /// One day of samples, one each second, from 12 hours before `dayStart` to the end of the day:
    /// sleep from 23:00 to 07:00, a normal day, and a 40-minute workout at 18:00.
    /// - Parameter fitness: moves the sleeping heart rate variability, to make days different.
    public static func day(startingAt dayStart: Int, seed: UInt64 = 1, fitness: Double = 1) -> [Sample] {
        var random = Generator(state: seed &* 6364136223846793005 &+ 1442695040888963407)
        var samples: [Sample] = []
        var gravity = SIMD3<Float>(0, 0, 1)
        var steps = 0
        var beatClock = 0.0
        let sleepEnd = dayStart + 7 * 3600
        let sleepStart = dayStart - 3600
        let workout = (dayStart + 18 * 3600)..<(dayStart + 18 * 3600 + 40 * 60)

        for time in (dayStart - 12 * 3600)..<(dayStart + 24 * 3600) {
            var heartRate: Double
            var variability: Double
            var isMoving: Bool
            if (sleepStart..<sleepEnd).contains(time) {
                // Cycles of 90 minutes: deep sleep first, then REM sleep.
                let cyclePart = Double((time - sleepStart) % 5400) / 5400
                if cyclePart < 0.35 {
                    heartRate = 47
                    variability = 70 * fitness
                } else if cyclePart > 0.75 {
                    heartRate = 58 + 4 * sin(Double(time) / 40)
                    variability = 30 * fitness
                } else {
                    heartRate = 52
                    variability = 45 * fitness
                }
                isMoving = random.next() < 0.004
            } else if workout.contains(time) {
                heartRate = 150 + 8 * sin(Double(time) / 120)
                variability = 5
                isMoving = true
            } else {
                heartRate = 72 + 6 * sin(Double(time) / 900)
                variability = 25
                isMoving = random.next() < 0.3
            }
            heartRate += (random.next() - 0.5) * 2

            // Heartbeats, with the rise and fall of breathing 15 times each minute.
            var intervals: [Int] = []
            while beatClock < Double(time + 1) {
                let breathing = sin(beatClock * 2 * .pi / 4) * variability
                let interval = 60000 / heartRate + breathing + (random.next() - 0.5) * variability * 0.5
                intervals.append(Int(interval))
                beatClock = max(beatClock, Double(time)) + interval / 1000
            }
            if isMoving {
                gravity = SIMD3(Float(random.next()), Float(random.next()), Float(random.next()))
                if workout.contains(time) || random.next() < 0.3 { steps = (steps + 2) % 65536 }
            }
            samples.append(Sample(time: time, heartRate: Int(heartRate.rounded()), rrIntervals: intervals,
                                  gravity: gravity, skinTemperature: 33.5 + (random.next() - 0.5) * 0.2,
                                  stepCounter: steps))
        }
        return samples
    }

    /// A small random number generator that gives the same numbers for the same seed.
    struct Generator {
        var state: UInt64

        /// A number from 0 to 1.
        mutating func next() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53)
        }
    }
}
