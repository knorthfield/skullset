/// One complete frame: a start byte, a checked header, a body and a CRC32 trailer.
///
/// The body is the same in both families: packet type, sequence number, then the content.
/// Generation 4: `aa | length:u16 | crc8 | body | crc32`, length = body + 4.
/// Generation 5: `aa | 01 | length:u16 | flags:u16 | crc16 | body | crc32`, length = body + 4,
///                 and the body is padded with zeros to a multiple of four bytes.
public struct Frame: Equatable, Sendable {
    public static let startByte: UInt8 = 0xAA
    /// The largest complete frame that the app accepts.
    public static let maximumSize = 8192

    public var packetType: UInt8
    public var sequence: UInt8
    /// The bytes after the sequence number. For generation 5 this can end with padding zeros.
    public var content: [UInt8]

    public init(packetType: UInt8, sequence: UInt8, content: [UInt8]) {
        self.packetType = packetType
        self.sequence = sequence
        self.content = content
    }

    /// The complete frame, as bytes to write to the band.
    public func encoded(for family: BandFamily) -> [UInt8] {
        var body = [packetType, sequence] + content
        switch family {
        case .generation4:
            let length = UInt16(body.count + 4).littleEndianBytes
            return [Self.startByte] + length + [Checksum.crc8(length)]
                + body + Checksum.crc32(body).littleEndianBytes
        case .generation5:
            while body.count % 4 != 0 { body.append(0) }
            let header = [Self.startByte, 0x01] + UInt16(body.count + 4).littleEndianBytes + [0x00, 0x01]
            return header + Checksum.crc16Modbus(header).littleEndianBytes
                + body + Checksum.crc32(body).littleEndianBytes
        }
    }

    /// Decodes one complete frame. Returns nil if the size or a checksum is wrong.
    public init?(bytes: [UInt8], family: BandFamily) {
        guard bytes.first == Self.startByte,
              let size = Self.declaredSize(of: bytes, family: family), size == bytes.count,
              size >= family.minimumFrameSize else { return nil }
        let headerSize = family.headerSize
        switch family {
        case .generation4:
            guard Checksum.crc8(bytes[1...2]) == bytes[3] else { return nil }
        case .generation5:
            guard bytes[1] == 0x01, (size - headerSize - 4) % 4 == 0,
                  Checksum.crc16Modbus(bytes[0..<6]).littleEndianBytes == Array(bytes[6...7])
            else { return nil }
        }
        let body = Array(bytes[headerSize..<(size - 4)])
        guard Checksum.crc32(body).littleEndianBytes == Array(bytes[(size - 4)...]) else { return nil }
        self.init(packetType: body[0], sequence: body[1], content: Array(body.dropFirst(2)))
    }

    /// The complete size that the header declares, or nil if the header is not complete.
    static func declaredSize(of bytes: [UInt8], family: BandFamily) -> Int? {
        let lengthOffset = family == .generation4 ? 1 : 2
        guard bytes.count >= lengthOffset + 2 else { return nil }
        let length = Int(bytes[lengthOffset]) | Int(bytes[lengthOffset + 1]) << 8
        return length + family.headerSize
    }
}

extension BandFamily {
    /// The bytes before the body.
    var headerSize: Int {
        switch self {
        case .generation4: 4
        case .generation5: 8
        }
    }

    /// The smallest complete frame: a header, a body of type, sequence and one more byte, and a CRC32.
    var minimumFrameSize: Int {
        switch self {
        case .generation4: 11
        case .generation5: 16
        }
    }
}
