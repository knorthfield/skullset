import Foundation
import Scoring
import Testing
@testable import Skullset

struct BandStoreTests {
    @Test func samplesComeBackAsTheyWentIn() throws {
        let store = try BandStore(url: nil)
        let samples = [
            Sample(time: 100, heartRate: 60, rrIntervals: [1000, 990], gravity: SIMD3(0, 0.5, 1),
                   skinTemperature: 33.5, stepCounter: 12),
            Sample(time: 101, heartRate: 0),
        ]
        try store.insert(samples)
        try store.insert(samples)  // A second insert of the same seconds changes nothing.
        #expect(try store.samples(in: 0..<1000) == samples)
        #expect(try store.samples(in: 101..<102) == [samples[1]])
        #expect(try store.hasSamples(in: 0..<100) == false)
    }

    @Test func deletesOldSamples() throws {
        let store = try BandStore(url: nil)
        try store.insert([Sample(time: 100, heartRate: 60), Sample(time: 200, heartRate: 61)])
        try store.deleteSamples(before: 200)
        #expect(try store.samples(in: 0..<1000).map(\.time) == [200])
    }

    @Test func aMovedWorkoutKeepsItsType() throws {
        let store = try BandStore(url: nil)
        try store.replaceDetectedWorkouts(in: 0..<86400, with: [1000..<2000, 5000..<6000])
        try store.setActivityType(37, ofWorkoutStartingAt: 1000)

        let replaced = try store.replaceDetectedWorkouts(in: 0..<86400, with: [940..<2060, 7000..<8000])

        #expect(replaced == [
            DetectedWorkout(start: 940, end: 2060, activityType: 37),
            DetectedWorkout(start: 7000, end: 8000, activityType: DetectedWorkout.defaultActivityType),
        ])
        #expect(try store.detectedWorkouts(in: 0..<86400) == replaced)
    }

    @Test func replaceDoesNotChangeOtherDays() throws {
        let store = try BandStore(url: nil)
        try store.replaceDetectedWorkouts(in: 0..<86400, with: [1000..<2000])
        try store.replaceDetectedWorkouts(in: 86400..<172800, with: [])
        #expect(try store.detectedWorkouts(in: 0..<172800).map(\.start) == [1000])
    }
}
