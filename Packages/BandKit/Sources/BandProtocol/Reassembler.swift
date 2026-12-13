/// Joins Bluetooth notification fragments into complete frames.
///
/// It finds frame boundaries only. `Frame.init(bytes:family:)` does the checksum checks.
public struct Reassembler: Sendable {
    public let family: BandFamily
    private var buffer: [UInt8] = []

    public init(family: BandFamily) {
        self.family = family
    }

    /// Adds received bytes and returns each frame that is now complete.
    public mutating func feed(_ bytes: [UInt8]) -> [[UInt8]] {
        buffer += bytes
        var frames: [[UInt8]] = []
        while true {
            guard let start = buffer.firstIndex(of: Frame.startByte) else {
                buffer.removeAll()
                return frames
            }
            buffer.removeFirst(start)
            guard let size = Frame.declaredSize(of: buffer, family: family) else { return frames }
            guard (family.minimumFrameSize...Frame.maximumSize).contains(size) else {
                // Not a real frame start. Look for the next start byte.
                buffer.removeFirst()
                continue
            }
            guard buffer.count >= size else { return frames }
            frames.append(Array(buffer.prefix(size)))
            buffer.removeFirst(size)
        }
    }
}
