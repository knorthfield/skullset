import SwiftData
import SwiftUI

struct WorkoutView: View {
    @Environment(\.modelContext) private var context
    @Environment(HealthStore.self) private var health
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("unit") private var unit: WeightUnit = .kg
    @AppStorage("restStartedAt") private var restStartedAt: Double = 0
    @AppStorage("plates.kg") private var kilogramPlates = ""
    @AppStorage("plates.lb") private var poundPlates = ""
    @AppStorage(DailySteps.targetKey, store: DailySteps.defaults) private var stepTarget = DailySteps.defaultTarget
    @Query(sort: \Workout.startedAt, order: .reverse) private var workouts: [Workout]
    @State private var isShowingSettings = false

    private var current: Workout? { workouts.first { $0.finishedAt == nil } }

    private var finished: [Workout] { workouts.filter { $0.finishedAt != nil } }

    private var isResting: Binding<Bool> {
        Binding(get: { restStartedAt > 0 }, set: { if !$0 { stopRestTimer() } })
    }

    private func plates(for unit: WeightUnit) -> [Double] {
        unit.selectedPlates(from: unit == .kg ? kilogramPlates : poundPlates)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let current {
                    List {
                        ForEach(current.orderedEntries) { entry in
                            Section {
                                LiftCard(
                                    entry: entry,
                                    unit: current.unit,
                                    plates: plates(for: current.unit),
                                    bodyweightKilograms: health.latestBodyweightKilograms,
                                    onSetLogged: { setLogged(in: current) }
                                )
                            }
                        }
                        Section {
                            Button("Finish Workout") { finish(current) }
                                .frame(maxWidth: .infinity)
                                .fontWeight(.semibold)
                                .disabled(!hasLoggedSets(current))
                        }
                    }
                    .navigationTitle("Workout \(current.day.rawValue)")
                } else {
                    Color.clear
                }
            }
            .fullScreenCover(isPresented: isResting) {
                RestTimerSheet(startedAt: Date(timeIntervalSince1970: restStartedAt), onSkip: stopRestTimer)
            }
            .toolbar {
                if let steps = health.todaySteps {
                    ToolbarItem(placement: .topBarLeading) {
                        HStack {
                            Image(systemName: "figure.walk")
                            Text("\(steps.formatted()) / \(stepTarget.formatted())")
                        }
                        .monospacedDigit()
                        .fixedSize()
                            .padding(.horizontal, 8)
                    }
                }
                ToolbarItem {
                    Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
                }
            }
            .sheet(isPresented: $isShowingSettings) { SettingsView() }
        }
        .task {
            ensureCurrentWorkout()
            replanAfterBreak()
            await health.refresh()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                replanAfterBreak()
                Task { await health.refresh() }
            }
        }
        .onChange(of: unit) { replanUnstartedWorkout() }
        .onChange(of: kilogramPlates) { replanUnstartedWorkout() }
        .onChange(of: poundPlates) { replanUnstartedWorkout() }
    }

    private func hasLoggedSets(_ workout: Workout) -> Bool {
        workout.entries.contains { $0.reps.contains { $0 != nil } }
    }

    private func replanUnstartedWorkout() {
        guard let current, !hasLoggedSets(current) else { return }
        current.unit = unit
        for entry in current.entries {
            entry.weight = plannedWeight(for: entry.lift)
        }
        try? context.save()
    }

    /// There is always one unfinished workout, so the next session is ready to log.
    private func ensureCurrentWorkout() {
        guard current == nil else { return }
        let day = Progression.nextDay(after: finished.first?.day)
        let workout = Workout(day: day, unit: unit)
        context.insert(workout)
        for (order, lift) in day.lifts.enumerated() {
            workout.entries.append(LiftEntry(lift: lift, order: order, weight: plannedWeight(for: lift)))
        }
        try? context.save()
    }

    private func plannedWeight(for lift: Lift) -> Double {
        for workout in finished {
            if let entry = workout.entries.first(where: { $0.lift == lift }) {
                return Progression.nextWeight(
                    for: lift,
                    lastWeight: entry.weight,
                    lastReps: entry.reps,
                    lastUnit: workout.unit,
                    unit: unit,
                    plates: plates(for: unit),
                    daysSinceLastSession: daysSince(workout)
                )
            }
        }
        return Progression.startingWeight(for: lift, unit: unit)
    }

    private func daysSince(_ workout: Workout) -> Int {
        Calendar.current.dateComponents([.day], from: workout.finishedAt ?? workout.startedAt, to: .now).day ?? 0
    }

    /// The next workout is planned when the last one finishes, so plan it again after a break.
    private func replanAfterBreak() {
        guard let last = finished.first, daysSince(last) >= 14 else { return }
        replanUnstartedWorkout()
    }

    private func setLogged(in workout: Workout) {
        let loggedSets = workout.entries.flatMap(\.reps).compactMap { $0 }.count
        if loggedSets == 1 { workout.startedAt = .now }
        restStartedAt = Date.now.timeIntervalSince1970
        Task { await RestTimer.scheduleNotification() }
    }

    private func stopRestTimer() {
        restStartedAt = 0
        RestTimer.cancelNotification()
    }

    private func finish(_ workout: Workout) {
        workout.finishedAt = .now
        if let kilograms = health.latestBodyweightKilograms {
            workout.bodyweight = WeightUnit.kg.convert(kilograms, to: workout.unit)
        }
        try? context.save()
        stopRestTimer()
        let (startedAt, finishedAt, day) = (workout.startedAt, workout.finishedAt!, workout.day)
        Task { await health.save(startedAt: startedAt, finishedAt: finishedAt, day: day) }
        // A workout that the band detected at the same time must go from Apple Health.
        BandHealthExport.shared.notePending(from: Int(startedAt.timeIntervalSince1970))
        Task { await BandHealthExport.shared.exportPending() }
        ensureCurrentWorkout()
        WorkoutReminder.schedule(for: Progression.nextDay(after: day), after: finishedAt)
    }
}
