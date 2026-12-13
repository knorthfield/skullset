import BandProtocol
import CoreBluetooth
import Foundation
import Observation

/// The band that the user paired. Stored in UserDefaults.
struct PairedBand: Codable, Equatable {
    var identifier: UUID
    var name: String
    var isGeneration5: Bool

    var family: BandFamily { isGeneration5 ? .generation5 : .generation4 }
}

struct DiscoveredBand: Identifiable, Equatable {
    var id: UUID
    var name: String
    var family: BandFamily
}

enum BandError: Error {
    case notPaired, notInRange, noReply
}

/// The Bluetooth connection to one band.
///
/// The app asks for Bluetooth permission only when the user starts to pair a band.
@MainActor
@Observable
final class BandConnection: NSObject {
    enum Status: Equatable {
        case bluetoothUnavailable, notPaired, searching, connected
    }

    private(set) var status: Status = .notPaired
    private(set) var pairedBand: PairedBand? = PairedBand.load()
    private(set) var discoveredBands: [DiscoveredBand] = []
    private(set) var batteryPercent: Double?

    /// Each complete, checked frame that is not a command response.
    @ObservationIgnored var onFrame: ((Frame) -> Void)?
    /// Called each time the band is ready for commands.
    @ObservationIgnored var onReady: (() -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private var scanResults: [UUID: CBPeripheral] = [:]
    @ObservationIgnored private var commandCharacteristic: CBCharacteristic?
    @ObservationIgnored private var reassemblers: [CBUUID: Reassembler] = [:]
    @ObservationIgnored private var nextSequence: UInt8 = 1
    @ObservationIgnored private var pendingReplies: [UInt8: CheckedContinuation<CommandResponse, Error>] = [:]
    @ObservationIgnored private var isScanRequested = false

    static let shared = BandConnection()

    private override init() {
        super.init()
        if pairedBand != nil { startBluetooth() }
    }

    /// Makes the Bluetooth manager. The first time, the system asks the user for permission.
    private func startBluetooth() {
        guard central == nil else { return }
        // The restore identifier lets the system start the app again when the band comes into range.
        central = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "band"])
    }

    // MARK: Pairing

    func startScan() {
        discoveredBands = []
        scanResults = [:]
        isScanRequested = true
        startBluetooth()
        scanIfPossible()
    }

    func stopScan() {
        isScanRequested = false
        if let central, central.state == .poweredOn { central.stopScan() }
    }

    func pair(_ band: DiscoveredBand) {
        stopScan()
        pairedBand = PairedBand(identifier: band.id, name: band.name, isGeneration5: band.family == .generation5)
        pairedBand?.save()
        connectToPairedBand()
    }

    func forget() {
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        PairedBand.remove()
        pairedBand = nil
        peripheral = nil
        batteryPercent = nil
        resetConnectionState()
        status = central?.state == .poweredOn ? .notPaired : .bluetoothUnavailable
    }

    private func scanIfPossible() {
        guard isScanRequested, let central, central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: [BandUUID.generation4Service, BandUUID.generation5Service])
    }

    // MARK: Commands

    /// Sends a command and waits for the band's final reply.
    func send(_ command: Command) async throws -> CommandResponse {
        guard let band = pairedBand else { throw BandError.notPaired }
        guard status == .connected, let peripheral, let commandCharacteristic else { throw BandError.notInRange }
        let sequence = nextSequence
        nextSequence = nextSequence == 255 ? 1 : nextSequence + 1
        let bytes = command.frame(sequence: sequence).encoded(for: band.family)

        let timeout = Task {
            try? await Task.sleep(for: .seconds(8))
            pendingReplies.removeValue(forKey: sequence)?.resume(throwing: BandError.noReply)
        }
        defer { timeout.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pendingReplies[sequence] = continuation
            peripheral.writeValue(Data(bytes), for: commandCharacteristic, type: .withResponse)
        }
    }

    func refreshBattery() async {
        guard let band = pairedBand, let reply = try? await send(.getBatteryLevel) else { return }
        batteryPercent = reply.batteryPercent(family: band.family) ?? batteryPercent
    }

    // MARK: Connection

    private func connectToPairedBand() {
        guard let central, central.state == .poweredOn else {
            status = .bluetoothUnavailable
            return
        }
        guard let band = pairedBand else {
            status = .notPaired
            return
        }
        let known = scanResults[band.identifier] ?? peripheral
            ?? central.retrievePeripherals(withIdentifiers: [band.identifier]).first
        guard let known else {
            status = .notPaired
            return
        }
        peripheral = known
        known.delegate = self
        status = .searching
        if known.state == .connected {
            // The system kept the connection while the app did not run.
            discoverServices(of: known)
        } else {
            // This request has no time limit. The system connects when the band comes into range.
            central.connect(known)
        }
    }

    private func discoverServices(of peripheral: CBPeripheral) {
        peripheral.discoverServices([BandUUID.generation4Service, BandUUID.generation5Service])
    }

    private func resetConnectionState() {
        commandCharacteristic = nil
        reassemblers = [:]
        for continuation in pendingReplies.values { continuation.resume(throwing: BandError.notInRange) }
        pendingReplies = [:]
    }

    /// The steps after the command channel opens. They run one time for each connection.
    private func runHandshake() async {
        guard let band = pairedBand else { return }
        // The band can refuse one of these steps and still work, so each step is independent.
        if band.family == .generation4 {
            // On generation 4 the first acknowledged write starts the bond. The system can show a pairing dialog.
            _ = try? await send(.getBatteryLevel)
        }
        _ = try? await send(.hello(family: band.family))
        _ = try? await send(.setClock(to: .now, family: band.family))
        if band.family == .generation4 { _ = try? await send(.stopRawStream) }
        guard status == .connected else { return }
        onReady?()
    }

    private func handle(_ frame: Frame) {
        if let response = CommandResponse(frame) {
            // A pending reply is not the final reply.
            guard response.result != .pending else { return }
            pendingReplies.removeValue(forKey: response.requestSequence)?.resume(returning: response)
            return
        }
        onFrame?(frame)
    }
}

// MARK: - CBCentralManagerDelegate

extension BandConnection: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if pairedBand != nil { connectToPairedBand() } else { status = .notPaired }
            scanIfPossible()
        } else {
            resetConnectionState()
            status = .bluetoothUnavailable
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? []
        peripheral = restored.first { $0.identifier == pairedBand?.identifier }
        peripheral?.delegate = self
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let family: BandFamily = services.contains(BandUUID.generation5Service) ? .generation5 : .generation4
        scanResults[peripheral.identifier] = peripheral
        guard !discoveredBands.contains(where: { $0.id == peripheral.identifier }) else { return }
        discoveredBands.append(DiscoveredBand(id: peripheral.identifier,
                                              name: BandName.display(forAdvertisedName: peripheral.name),
                                              family: family))
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        discoverServices(of: peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        connectToPairedBand()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        resetConnectionState()
        if pairedBand != nil { connectToPairedBand() }
    }
}

// MARK: - CBPeripheralDelegate

extension BandConnection: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let band = pairedBand else { return }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == BandUUID.commandCharacteristic(for: band.family) {
                commandCharacteristic = characteristic
            } else if characteristic.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        guard service.uuid == BandUUID.service(for: band.family), commandCharacteristic != nil else { return }
        status = .connected
        Task { await runHandshake() }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let band = pairedBand, let data = characteristic.value else { return }
        let frames = reassemblers[characteristic.uuid, default: Reassembler(family: band.family)].feed(Array(data))
        for bytes in frames {
            if let frame = Frame(bytes: bytes, family: band.family) { handle(frame) }
        }
    }
}

// MARK: - Identifiers, names and storage

@MainActor
enum BandUUID {
    static let generation4Service = CBUUID(string: "61080001-8D6D-82B8-614A-1C8CB0F8DCC6")
    static let generation5Service = CBUUID(string: "FD4B0001-CCE1-4033-93CE-002D5875F58A")

    static func service(for family: BandFamily) -> CBUUID {
        family == .generation4 ? generation4Service : generation5Service
    }

    static func commandCharacteristic(for family: BandFamily) -> CBUUID {
        switch family {
        case .generation4: CBUUID(string: "61080002-8D6D-82B8-614A-1C8CB0F8DCC6")
        case .generation5: CBUUID(string: "FD4B0002-CCE1-4033-93CE-002D5875F58A")
        }
    }
}

enum BandName {
    /// The band advertises a name with its maker's brand. The app shows only the last 4 characters,
    /// which are different for each band.
    static func display(forAdvertisedName name: String?) -> String {
        let suffix = (name ?? "").filter { $0.isLetter || $0.isNumber }.suffix(4)
        return suffix.isEmpty ? "Bluetooth band" : "Bluetooth band \(suffix)"
    }
}

extension PairedBand {
    private static let defaultsKey = "band.paired"

    static func load() -> PairedBand? {
        UserDefaults.standard.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode(PairedBand.self, from: $0) }
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.defaultsKey)
    }

    static func remove() {
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
