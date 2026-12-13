import Foundation

/// Bounds-checked little-endian reads. Each returns nil if the bytes are not all there.
extension Array where Element == UInt8 {
    func u8(at offset: Int) -> UInt8? {
        indices.contains(offset) ? self[offset] : nil
    }

    func u16(at offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= count else { return nil }
        return UInt16(self[offset]) | UInt16(self[offset + 1]) << 8
    }

    func u32(at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= count else { return nil }
        return (0..<4).reduce(0) { $0 | UInt32(self[offset + $1]) << (8 * UInt32($1)) }
    }

    func float(at offset: Int) -> Float? {
        u32(at: offset).map(Float.init(bitPattern:))
    }

    /// Text in a field of fixed width, up to the first NUL. Nil if it is empty or not printable ASCII.
    func text(at offset: Int, width: Int) -> String? {
        guard offset >= 0, offset + width <= count else { return nil }
        let field = self[offset..<(offset + width)].prefix { $0 != 0 }
        guard !field.isEmpty, field.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
        return String(decoding: field, as: UTF8.self)
    }
}
