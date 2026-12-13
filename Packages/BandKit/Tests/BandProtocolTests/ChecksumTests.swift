import Testing
@testable import BandProtocol

/// The standard check values for the ASCII text "123456789".
@Suite struct ChecksumTests {
    let checkText = Array("123456789".utf8)

    @Test func crc8() { #expect(Checksum.crc8(checkText) == 0xF4) }
    @Test func crc16Modbus() { #expect(Checksum.crc16Modbus(checkText) == 0x4B37) }
    @Test func crc32() { #expect(Checksum.crc32(checkText) == 0xCBF4_3926) }
}
