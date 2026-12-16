import Foundation
import HealthKit
import Observation
import Scoring
import SwiftData
import UIKit

/// Calculates the results of the band's samples and puts them in Apple Health.
///
/// A day is always replaced as a whole, so a second export of the same day makes no duplicates.
@MainActor
@Observable
final class BandHealthExport {
    static let shared = BandHealthExport(store: .shared)

    /// Increases after each export. Views read it to load the detected workouts again.
    private(set) var revision = 0
    /// Skullset's lifting sessions come from here. A detected workout that overlaps one is not exported.
    @ObservationIgnored var modelContainer: ModelContainer?

    @ObservationIgnored private let store: BandStore
    @ObservationIgnored private let healthStore = HKHealthStore()
    @ObservationIgnored private var isExporting = false
    /// Increases each time new data arrives, so that an export in progress knows that it is not the last one.
    @ObservationIgnored private var pendingChanges = 0

    private static let pendingKey = "band.pendingExportFrom"
    private static let sampleLifetime = 14 * 86400

    init(store: BandStore) {
        self.store = store
    }

    /// The earliest time whose results are not in Apple Health. Nil if all are there.
    private var pendingFrom: Int? {
        get { UserDefaults.standard.object(forKey: Self.pendingKey) as? Int }
        set { UserDefaults.standard.set(newValue, forKey: Self.pendingKey) }
    }

    func requestAuthorization() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share = Set(BandHealthSamples.sampleTypes + [HKObjectType.workoutType()])
        let read: Set<HKObjectType> = [
            HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex),
            HKQuantityType(.height), HKQuantityType(.bodyMass),
        ]
        try? await healthStore.requestAuthorization(toShare: share, read: read)
        await exportPending()
    }

    /// Tells the export that the results from `time` must be calculated again.
    func notePending(from time: Int) {
        pendingFrom = min(pendingFrom ?? time, time)
        pendingChanges += 1
    }

    /// Exports each day from the pending time to today. If it cannot (for example, the phone is
    /// locked), the days stay pending and the next call does them.
    func exportPending() async {
        // Apple Health cannot delete while the phone is locked.
        guard !isExporting, HKHealthStore.isHealthDataAvailable(), UIApplication.shared.isProtectedDataAvailable else { return }
        isExporting = true
        let backgroundTask = UIApplication.shared.beginBackgroundTask()
        defer {
            isExporting = false
            UIApplication.shared.endBackgroundTask(backgroundTask)
            revision += 1
        }
        while let from = pendingFrom {
            let changes = pendingChanges
            do {
                try await export(from: from)
            } catch {
                return
            }
            if changes == pendingChanges { pendingFrom = nil }
        }
        try? store.deleteSamples(before: Int(Date.now.timeIntervalSince1970) - Self.sampleLifetime)
    }

    private func export(from time: Int) async throws {
        let calendar = Calendar.current
        var day = calendar.startOfDay(for: BandHealthSamples.date(time))
        let lastDay = calendar.startOfDay(for: .now)
        let profile = await profile()
        let liftingSessions = liftingSessions(since: day)
        let store = store
        while day <= lastDay {
            let next = calendar.date(byAdding: .day, value: 1, to: day)!
            let dayRange = Int(day.timeIntervalSince1970)..<Int(next.timeIntervalSince1970)
            if try store.hasSamples(in: dayRange) {
                let result = try await Task.detached {
                    DayScorer.score(
                        dayStart: dayRange.lowerBound, dayEnd: dayRange.upperBound,
                        // The samples start 12 hours before the day, so that the night is complete.
                        samples: try store.samples(in: (dayRange.lowerBound - 12 * 3600)..<dayRange.upperBound),
                        history: [], profile: profile,
                        manualWorkouts: liftingSessions.filter { $0.overlaps(dayRange) })
                }.value
                let detected = result.workouts.filter { !$0.isManual }
                let labels = try store.replaceDetectedWorkouts(in: dayRange, with: detected.map { $0.start..<$0.end })
                try await replace(day: DayKey.string(for: day, calendar: calendar), with: result,
                                  workouts: Array(zip(detected, labels)))
            }
            day = next
        }
    }

    /// Removes what the band gave for this day, then saves the new results.
    private func replace(day: String, with result: DayScorer.Result,
                         workouts: [(workout: Scoring.Workout, label: DetectedWorkout)]) async throws {
        let ofThisDay = HKQuery.predicateForObjects(withMetadataKey: BandHealthSamples.dayMetadataKey,
                                                    operatorType: .equalTo, value: day)
        let canSaveWorkouts = canSave(.workoutType())
        for type in BandHealthSamples.sampleTypes + [HKObjectType.workoutType()] where canSave(type) {
            do {
                try await healthStore.deleteObjects(of: type, predicate: ofThisDay)
            } catch let error as HKError where error.code == .errorNoData {
                // There was nothing to delete.
            }
        }
        // The user can refuse a type. Save the types that the user permitted.
        let samples = BandHealthSamples.samples(
            for: result, day: day, omittingActiveEnergyOf: canSaveWorkouts ? workouts.map(\.workout) : []
        ).filter { canSave($0.sampleType) }
        if !samples.isEmpty { try await healthStore.save(samples) }

        if canSave(HKSeriesType.heartbeat()) {
            for (sleep, heartbeats) in zip(result.sleeps, result.sleepHeartbeats) {
                try await saveHeartbeatSeries(heartbeats, from: BandHealthSamples.date(sleep.start), day: day)
            }
        }

        guard canSaveWorkouts else { return }
        for (workout, label) in workouts {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = HKWorkoutActivityType(rawValue: UInt(label.activityType)) ?? .other
            let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: configuration, device: nil)
            do {
                try await builder.beginCollection(at: BandHealthSamples.date(workout.start))
                if canSave(HKQuantityType(.activeEnergyBurned)) {
                    try await builder.addSamples([BandHealthSamples.energySample(for: workout, minutes: result.minutes, day: day)])
                }
                try await builder.addMetadata([BandHealthSamples.dayMetadataKey: day])
                try await builder.endCollection(at: BandHealthSamples.date(workout.end))
                if let saved = try await builder.finishWorkout(), canSave(HKQuantityType(.estimatedWorkoutEffortScore)) {
                    try await healthStore.relateWorkoutEffortSample(
                        BandHealthSamples.effortSample(for: workout, day: day), with: saved, activity: nil)
                }
            } catch {
                builder.discardWorkout()
                throw error
            }
        }
    }

    /// Apple Health limits the number of heartbeats in a series, so a night becomes many series.
    /// Each series starts at the last heartbeat of the series before it.
    private func saveHeartbeatSeries(_ heartbeats: [Heartbeat], from start: Date, day: String) async throws {
        let maximumCount = HKHeartbeatSeriesBuilder.maximumCount
        var seriesStart = 0.0
        for first in stride(from: 0, to: heartbeats.count, by: maximumCount) {
            let series = heartbeats[first..<min(first + maximumCount, heartbeats.count)]
            let builder = HKHeartbeatSeriesBuilder(healthStore: healthStore, device: nil,
                                                   start: start.addingTimeInterval(seriesStart))
            do {
                for heartbeat in series {
                    try await builder.addHeartbeat(at: heartbeat.time - seriesStart, precededByGap: heartbeat.precededByGap)
                }
                try await builder.addMetadata([BandHealthSamples.dayMetadataKey: day])
                _ = try await builder.finishSeries()
            } catch {
                builder.discard()
                throw error
            }
            seriesStart = series[series.endIndex - 1].time
        }
    }

    private func canSave(_ type: HKObjectType) -> Bool {
        healthStore.authorizationStatus(for: type) == .sharingAuthorized
    }

    /// The person's values from Apple Health, for the energy and heart rate zone estimates.
    /// A value that Apple Health does not give stays at its default.
    private func profile() async -> Profile {
        var profile = Profile()
        if let birthday = try? healthStore.dateOfBirthComponents().date,
           let age = Calendar.current.dateComponents([.year], from: birthday, to: .now).year, age > 0 {
            profile.age = age
        }
        if let sex = try? healthStore.biologicalSex().biologicalSex, sex != .notSet {
            profile.isMale = sex != .female
        }
        if let height = await latest(.height, unit: .meterUnit(with: .centi)) { profile.heightCentimetres = height }
        if let weight = await latest(.bodyMass, unit: .gramUnit(with: .kilo)) { profile.weightKilograms = weight }
        return profile
    }

    private func latest(_ identifier: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1)
        return (try? await query.result(for: healthStore))?.first?.quantity.doubleValue(for: unit)
    }

    private func liftingSessions(since date: Date) -> [Range<Int>] {
        guard let modelContainer else { return [] }
        let descriptor = FetchDescriptor<Skullset.Workout>(predicate: #Predicate { $0.startedAt >= date })
        let workouts = (try? modelContainer.mainContext.fetch(descriptor)) ?? []
        return workouts.compactMap { workout in
            guard let finishedAt = workout.finishedAt, finishedAt > workout.startedAt else { return nil }
            return Int(workout.startedAt.timeIntervalSince1970)..<Int(finishedAt.timeIntervalSince1970)
        }
    }

    // MARK: Detected workouts

    /// The detected workouts of the last 14 days, newest first.
    func recentDetectedWorkouts() -> [DetectedWorkout] {
        let now = Int(Date.now.timeIntervalSince1970)
        return ((try? store.detectedWorkouts(in: (now - Self.sampleLifetime)..<now)) ?? []).reversed()
    }

    /// Gives a detected workout a type, and puts it in Apple Health again with that type.
    func setActivityType(_ type: HKWorkoutActivityType, of workout: DetectedWorkout) async {
        try? store.setActivityType(Int(type.rawValue), ofWorkoutStartingAt: workout.start)
        notePending(from: workout.start)
        await exportPending()
    }

    #if DEBUG
    /// Fills the database with 3 simulated days, to test the export without a band.
    func loadSampleData() async {
        let store = store
        let today = Int(Calendar.current.startOfDay(for: .now).timeIntervalSince1970)
        await Task.detached {
            for daysBack in (0..<3).reversed() {
                // Each simulated day has its own evening before it. Keep one hour of that, for the sleep onset.
                let dayStart = today - daysBack * 86400
                try? store.insert(Simulation.day(startingAt: dayStart, seed: UInt64(daysBack + 1))
                    .filter { (dayStart - 3600..<min(dayStart + 23 * 3600, Int(Date.now.timeIntervalSince1970))).contains($0.time) })
            }
        }.value
        notePending(from: today - 2 * 86400)
        await exportPending()
    }
    #endif
}
