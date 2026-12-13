import HealthKit
import SwiftUI

/// The "Bluetooth band" section of Settings.
struct BandSettingsSection: View {
    @State private var connection = BandConnection.shared
    @State private var sync = HistorySync.shared
    @State private var isShowingPairing = false

    var body: some View {
        Section {
            if let band = connection.pairedBand {
                LabeledContent(band.name, value: statusText)
                if let battery = connection.batteryPercent {
                    LabeledContent("Battery", value: (battery / 100).formatted(.percent.precision(.fractionLength(0))))
                }
                LabeledContent("Last sync") {
                    if sync.isSyncing {
                        ProgressView()
                    } else if let lastSync = sync.lastSync {
                        Text(lastSync, format: .relative(presentation: .named))
                    } else {
                        Text("Never")
                    }
                }
                if sync.hasUnknownRecords {
                    Text("The band sent data that Skullset cannot read. That data stays on the band.")
                        .foregroundStyle(.secondary)
                }
                Button("Sync now") { sync.sync() }
                    .disabled(connection.status != .connected || sync.isSyncing)
                NavigationLink("Detected workouts") { DetectedWorkoutsView() }
                Button("Forget band", role: .destructive) { connection.forget() }
            } else {
                Button("Pair band") { isShowingPairing = true }
            }
            #if DEBUG
            if connection.pairedBand == nil {
                NavigationLink("Detected workouts") { DetectedWorkoutsView() }
            }
            Button("Load sample data") {
                Task {
                    await BandHealthExport.shared.requestAuthorization()
                    await BandHealthExport.shared.loadSampleData()
                }
            }
            #endif
        } header: {
            Text("Bluetooth band")
        } footer: {
            Text("Skullset saves the band's sleep, heart rate, steps and workouts to Apple Health. The band connects to one device at a time, so close its other app.")
        }
        .sheet(isPresented: $isShowingPairing) { PairBandSheet() }
    }

    private var statusText: String {
        switch connection.status {
        case .bluetoothUnavailable: "Bluetooth is off"
        case .notPaired, .searching: "Not in range"
        case .connected: "Connected"
        }
    }
}

private struct PairBandSheet: View {
    @State private var connection = BandConnection.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(connection.discoveredBands) { band in
                        Button(band.name) {
                            connection.pair(band)
                            Task { await BandHealthExport.shared.requestAuthorization() }
                            dismiss()
                        }
                    }
                    if connection.discoveredBands.isEmpty {
                        if connection.status == .bluetoothUnavailable {
                            Text("Bluetooth is not available. Turn on Bluetooth and allow Skullset to use it in Settings.")
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView("Searching…")
                        }
                    }
                } footer: {
                    Text("Put the band near your iPhone. Close the band's other app, because the band connects to one device at a time.")
                }
            }
            .navigationTitle("Pair band")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .onAppear { connection.startScan() }
        .onDisappear { connection.stopScan() }
    }
}

/// The workouts that the band found. The band cannot tell the type, so the user can select it.
private struct DetectedWorkoutsView: View {
    @State private var export = BandHealthExport.shared
    @State private var workouts: [DetectedWorkout] = []

    var body: some View {
        List(workouts) { workout in
            Picker(selection: activityType(of: workout)) {
                ForEach(BandWorkoutType.all, id: \.type) { Text($0.name).tag($0.type) }
            } label: {
                let start = Date(timeIntervalSince1970: TimeInterval(workout.start))
                Text(start, format: .dateTime.weekday().day().month().hour().minute())
                Text(Duration.seconds(workout.end - workout.start), format: .units(allowed: [.hours, .minutes]))
            }
        }
        .overlay {
            if workouts.isEmpty {
                ContentUnavailableView("No workouts", systemImage: "figure.run",
                                       description: Text("Workouts from the last 14 days show here."))
            }
        }
        .navigationTitle("Detected workouts")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: export.revision) { workouts = export.recentDetectedWorkouts() }
    }

    private func activityType(of workout: DetectedWorkout) -> Binding<HKWorkoutActivityType> {
        Binding {
            HKWorkoutActivityType(rawValue: UInt(workout.activityType)) ?? .other
        } set: { type in
            Task { await export.setActivityType(type, of: workout) }
        }
    }
}
