import Foundation
import Testing
@testable import BandProtocol

/// Puts values at offsets of the complete frame, as the protocol documents give them.
struct FrameBuilder {
    let family: BandFamily
    var bytes: [UInt8]

    init(family: BandFamily, size: Int, packetType: UInt8, sequence: UInt8) {
        self.family = family
        bytes = Array(repeating: 0, count: size)
        bytes[family.headerSize] = packetType
        bytes[family.headerSize + 1] = sequence
    }

    mutating func set(_ value: some FixedWidthInteger, at frameOffset: Int) {
        bytes.replaceSubrange(frameOffset..<(frameOffset + MemoryLayout.size(ofValue: value)),
                              with: value.littleEndianBytes)
    }

    mutating func set(_ value: Float, at frameOffset: Int) {
        set(value.bitPattern, at: frameOffset)
    }

    var frame: Frame {
        let body = Array(bytes[family.headerSize..<(bytes.count - 4)])
        return Frame(packetType: body[0], sequence: body[1], content: Array(body.dropFirst(2)))
    }
}

@Suite struct RecordTests {
    @Test func decodesAGeneration4HistoryRecord() throws {
        var builder = FrameBuilder(family: .generation4, size: 96, packetType: 47, sequence: 24)
        builder.set(UInt32(1_700_000_100), at: 11)
        builder.set(UInt8(55), at: 21)
        builder.set(UInt8(1), at: 22)
        builder.set(UInt16(1090), at: 23)
        builder.set(Float(0), at: 40)
        builder.set(Float(0), at: 44)
        builder.set(Float(1), at: 48)
        let record = try #require(HistoryRecord(builder.frame, family: .generation4))
        #expect(record.timestamp == 1_700_000_100)
        #expect(record.heartRate == 55)
        #expect(record.rrIntervals == [1090])
        #expect(record.gravity == SIMD3(0, 0, 1))
        #expect(record.skinTemperature == nil)
    }

    @Test func decodesAGeneration5HistoryRecord() throws {
        var builder = FrameBuilder(family: .generation5, size: 124, packetType: 47, sequence: 18)
        builder.set(UInt32(1_700_000_200), at: 15)
        builder.set(UInt8(48), at: 22)
        builder.set(UInt8(1), at: 23)
        builder.set(UInt16(1280), at: 24)
        builder.set(Float(1), at: 45)
        builder.set(UInt16(4321), at: 57)
        builder.set(UInt16(3345), at: 73)
        let record = try #require(HistoryRecord(builder.frame, family: .generation5))
        #expect(record.timestamp == 1_700_000_200)
        #expect(record.heartRate == 48)
        #expect(record.rrIntervals == [1250])
        #expect(record.gravity == SIMD3(1, 0, 0))
        #expect(record.stepCounter == 4321)
        #expect(record.skinTemperature == 33.45)
    }

    @Test func decodesTheStepCounterOfAGeneration4Layout24Record() throws {
        var builder = FrameBuilder(family: .generation4, size: 104, packetType: 47, sequence: 24)
        builder.set(UInt32(1_700_000_100), at: 11)
        builder.set(UInt16(13547), at: 92)
        let record = try #require(HistoryRecord(builder.frame, family: .generation4))
        #expect(record.timestamp == 1_700_000_100)
        #expect(record.stepCounter == 13547)
    }

    @Test(arguments: [(UInt8(24), 96), (UInt8(12), 104)])
    func otherGeneration4LayoutsHaveNoStepCounter(layout: UInt8, size: Int) throws {
        var builder = FrameBuilder(family: .generation4, size: size, packetType: 47, sequence: layout)
        builder.set(UInt16(13547), at: 92 < size - 6 ? 92 : 60)
        let record = try #require(HistoryRecord(builder.frame, family: .generation4))
        #expect(record.stepCounter == nil)
    }

    @Test func doesNotDecodeAnUnknownLayout() {
        let builder = FrameBuilder(family: .generation4, size: 84, packetType: 47, sequence: 25)
        #expect(HistoryRecord(builder.frame, family: .generation4) == nil)
    }

    @Test(arguments: [BandFamily.generation4, .generation5])
    func decodesAChunkEndWithItsAcknowledgementBlock(family: BandFamily) throws {
        let blockOffset = family == .generation4 ? 17 : 21
        var builder = FrameBuilder(family: family, size: blockOffset + 8 + 4, packetType: 49, sequence: 1)
        builder.set(UInt8(2), at: family.headerSize + 2)
        builder.set(UInt32(22303), at: blockOffset)
        builder.set(UInt32(7), at: blockOffset + 4)
        let marker = try #require(HistoryMarker(builder.frame))
        #expect(marker == .chunkEnd(acknowledgementBlock: [0x1F, 0x57, 0, 0, 7, 0, 0, 0]))
    }

    @Test func decodesStartAndComplete() {
        #expect(HistoryMarker(Frame(packetType: 49, sequence: 1, content: [1])) == .start)
        #expect(HistoryMarker(Frame(packetType: 49, sequence: 1, content: [3])) == .complete)
    }
}

@Suite struct ResponseBodyTests {
    @Test func theGeneration5HelloFrameIsTheDocumentedFrame() {
        let encoded = Command.hello(family: .generation5).frame(sequence: 1).encoded(for: .generation5)
        #expect(encoded == bytes("AA 01 08 00 00 01 E6 71 23 01 91 01 36 3E 5C 8D"))
    }

    @Test func generation4BatteryIsInTenthsOfAPercent() throws {
        let response = try #require(CommandResponse(Frame(packetType: 36, sequence: 1, content: [26, 1, 1, 0x52, 0x03])))
        #expect(response.batteryPercent(family: .generation4) == 85)
    }

    @Test func generation5BatteryIsAWholePercent() throws {
        let response = try #require(CommandResponse(Frame(packetType: 36, sequence: 1, content: [26, 1, 1, 73, 0, 0, 0])))
        #expect(response.batteryPercent(family: .generation5) == 73)
    }

    @Test func aFailedBatteryReplyHasNoLevel() throws {
        let response = try #require(CommandResponse(Frame(packetType: 36, sequence: 1, content: [26, 1, 0, 0, 0, 0, 0])))
        #expect(response.batteryPercent(family: .generation5) == nil)
    }

    @Test func readsTheGeneration4SerialFieldOnly() throws {
        var body = [UInt8](repeating: 0x41, count: 131)
        body.replaceSubrange(14..<24, with: Array("4A1234567".utf8) + [0])
        let response = try #require(CommandResponse(Frame(packetType: 36, sequence: 1, content: [35, 1, 1] + body)))
        #expect(response.serialNumber(family: .generation4) == "4A1234567")
    }

    @Test func generation5ClockHasRevisionSecondsAndTicks() {
        let command = Command.setClock(to: Date(timeIntervalSince1970: 1_700_000_000.5), family: .generation5)
        #expect(command == Command(number: 146, payload: [1, 0x00, 0xF1, 0x53, 0x65, 0x00, 0x40]))
    }
}
