import SwiftData
import SwiftUI

@main
struct SkullsetApp: App {
    @State private var health = HealthStore()
    @Environment(\.scenePhase) private var scenePhase
    private let modelContainer: ModelContainer

    init() {
        modelContainer = try! ModelContainer(for: Workout.self)
        // The system can start the app in the background when the band comes into range.
        BandHealthExport.shared.modelContainer = modelContainer
        HistorySync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                Tab("Workout", systemImage: "dumbbell.fill") { WorkoutView() }
                Tab("History", systemImage: "clock.arrow.circlepath") { HistoryView() }
                Tab("Progress", systemImage: "chart.xyaxis.line") { ProgressChartsView() }
            }
            .environment(health)
        }
        .modelContainer(modelContainer)
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                HistorySync.shared.sync()
                Task { await BandHealthExport.shared.exportPending() }
            }
        }
    }
}
