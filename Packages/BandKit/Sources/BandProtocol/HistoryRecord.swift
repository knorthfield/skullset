/// One stored record from the band's history (type 47). The band stores about one each second.
public struct HistoryRecord: Equatable, Sendable {
    /// Seconds since 1970, from the band's clock.
    public var timestamp: UInt32
    /// Beats per minute. Zero if the band had no reading.
    public var heartRate: UInt8
    /// The times between heartbeats, in milliseconds.
    public var rrIntervals: [UInt16]
    /// The direction of gravity in the band's axes, in g. Its change shows movement.
    public var gravity: SIMD3<Float>?
    /// Degrees Celsius. generation 5 only.
    public var skinTemperature: Double?
    /// A counter that increases with each step and does not start again each day.
    /// Generation 5, and generation 4 with layout 24.
    public var stepCounter: UInt16?

    /// Decodes the record layouts that the app knows. Returns nil for all other layouts.
    public init?(_ frame: Frame, family: BandFamily) {
        guard frame.packetType == PacketType.historicalData else { return nil }
        let content = frame.content
        // The frame's sequence byte is the record layout.
        switch (family, frame.sequence) {
        case (.generation4, 12), (.generation4, 24):
            guard let timestamp = content.u32(at: 5), let heartRate = content.u8(at: 15),
                  let count = content.u8(at: 16), content.count >= 46 else { return nil }
            self.timestamp = timestamp
            self.heartRate = heartRate
            rrIntervals = readRRIntervals(content, at: 17, count: min(Int(count), 4), family: family)
            gravity = Self.vector(content, at: 34)
            // Seen on layout 24 with a content of 94 bytes (firmware 41.17.6.0). Other layouts have no known step field.
            if frame.sequence == 24, content.count == 94 { stepCounter = content.u16(at: 86) }
        case (.generation5, 18):
            guard let timestamp = content.u32(at: 5), let heartRate = content.u8(at: 12),
                  let count = content.u8(at: 13), content.count >= 72 else { return nil }
            self.timestamp = timestamp
            self.heartRate = heartRate
            rrIntervals = readRRIntervals(content, at: 14, count: min(Int(count), 4), family: family)
            gravity = Self.vector(content, at: 35)
            stepCounter = content.u16(at: 47)
            if let raw = content.u16(at: 63) {
                let celsius = Double(raw) / 100
                skinTemperature = (5...45).contains(celsius) ? celsius : nil
            }
        default:
            return nil
        }
    }

    private static func vector(_ bytes: [UInt8], at offset: Int) -> SIMD3<Float>? {
        guard let x = bytes.float(at: offset), let y = bytes.float(at: offset + 4),
              let z = bytes.float(at: offset + 8), x.isFinite, y.isFinite, z.isFinite else { return nil }
        return SIMD3(x, y, z)
    }
}

/// A marker in the history transfer (type 49).
public enum HistoryMarker: Equatable, Sendable {
    case start
    /// The end of a chunk. Save the chunk, then send `Command.historyResult` with this block.
    case chunkEnd(acknowledgementBlock: [UInt8])
    case complete

    public init?(_ frame: Frame) {
        guard frame.packetType == PacketType.metadata, let kind = frame.content.first else { return nil }
        switch kind {
        case 1: self = .start
        case 2:
            // Time (6 bytes) and 4 unused bytes come before the block.
            guard frame.content.count >= 19 else { return nil }
            self = .chunkEnd(acknowledgementBlock: Array(frame.content[11..<19]))
        case 3: self = .complete
        default: return nil
        }
    }
}

/// Reads R-R intervals and converts them to milliseconds. Zero is a placeholder and is omitted.
/// Generation 4 sends milliseconds. Generation 5 sends ticks of 1/1024 second.
func readRRIntervals(_ bytes: [UInt8], at offset: Int, count: Int, family: BandFamily) -> [UInt16] {
    (0..<count).compactMap { index in
        guard let raw = bytes.u16(at: offset + 2 * index), raw > 0 else { return nil }
        switch family {
        case .generation4: return raw
        case .generation5: return UInt16((UInt32(raw) * 1000 + 512) / 1024)
        }
    }
}
