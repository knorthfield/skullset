import BandProtocol
import Foundation
import Observation
import Scoring

/// Moves the band's stored history into the database, then starts the export to Apple Health.
///
/// The band erases a chunk of history after the app acknowledges it. So the app acknowledges a chunk
/// only after the chunk is in the database.
@MainActor
@Observable
final class HistorySync {
    static let shared = HistorySync(connection: .shared, store: .shared, export: .shared)

    private(set) var isSyncing = false
    /// The number of history records that the band sent in the current sync.
    private(set) var receivedRecordCount = 0
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "band.lastSync") as? Date
    /// True if the band sent records in a layout that the app cannot read. The app then leaves
    /// the history on the band.
    private(set) var hasUnknownRecords = false

    @ObservationIgnored private let connection: BandConnection
    @ObservationIgnored private let store: BandStore
    @ObservationIgnored private let export: BandHealthExport
    @ObservationIgnored private var chunk: [Sample] = []
    @ObservationIgnored private var unreadableInChunk = 0
    @ObservationIgnored private var earliestNewSample: Int?
    @ObservationIgnored private var lastFrameTime = ContinuousClock.now

    private static let syncInterval: TimeInterval = 900

    init(connection: BandConnection, store: BandStore, export: BandHealthExport) {
        self.connection = connection
        self.store = store
        self.export = export
    }

    /// Starts a sync each time the band connects.
    func start() {
        connection.onFrame = { [weak self] frame in self?.handle(frame) }
        connection.onReady = { [weak self] in self?.sync() }
    }

    func sync() {
        guard let band = connection.pairedBand, connection.status == .connected else {
            isSyncing = false
            return
        }
        // A transfer with no data for one minute has stopped.
        if isSyncing, ContinuousClock.now - lastFrameTime < .seconds(60) { return }
        isSyncing = true
        receivedRecordCount = 0
        chunk = []
        unreadableInChunk = 0
        lastFrameTime = .now
        Task {
            await connection.refreshBattery()
            if band.family == .generation5 { _ = try? await connection.send(.getDataRange) }
            if (try? await connection.send(.sendHistory)) == nil { isSyncing = false }
        }
    }

    private func handle(_ frame: Frame) {
        guard let band = connection.pairedBand else { return }
        guard isSyncing else {
            // The system does not run timers while the app is in the background. A frame from the
            // band wakes the app, so use it to start the next sync.
            if Date.now.timeIntervalSince(lastSync ?? .distantPast) > Self.syncInterval { sync() }
            return
        }
        if frame.packetType == PacketType.historicalData {
            lastFrameTime = .now
            receivedRecordCount += 1
            if let record = HistoryRecord(frame, family: band.family) {
                // A record from before 2020 has no correct time.
                if record.timestamp > 1_577_836_800 { chunk.append(Sample(record)) }
            } else {
                unreadableInChunk += 1
            }
            return
        }
        switch HistoryMarker(frame) {
        case .start:
            lastFrameTime = .now
        case .chunkEnd(let block):
            lastFrameTime = .now
            finishChunk(acknowledgementBlock: block)
        case .complete:
            finish()
        case nil:
            break
        }
    }

    private func finishChunk(acknowledgementBlock: [UInt8]) {
        let samples = chunk
        let unreadable = unreadableInChunk
        chunk = []
        unreadableInChunk = 0
        if samples.isEmpty, unreadable > 0 {
            // Do not let the band erase data that the app could not read.
            hasUnknownRecords = true
            Task { _ = try? await connection.send(.abortHistory) }
            finish()
            return
        }
        do {
            try store.insert(samples)
        } catch {
            finish()
            return
        }
        if let first = samples.map(\.time).min() {
            earliestNewSample = min(earliestNewSample ?? first, first)
        }
        Task { _ = try? await connection.send(.historyResult(acknowledgementBlock: acknowledgementBlock)) }
    }

    private func finish() {
        isSyncing = false
        lastSync = .now
        UserDefaults.standard.set(lastSync, forKey: "band.lastSync")
        if let earliest = earliestNewSample {
            earliestNewSample = nil
            export.notePending(from: earliest)
        }
        Task { await export.exportPending() }
    }
}
