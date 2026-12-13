import Testing
@testable import BandProtocol

@Suite struct ReassemblerTests {
    @Test(arguments: [BandFamily.generation4, .generation5])
    func joinsFragmentsAndSeparatesFrames(family: BandFamily) {
        let first = Frame(packetType: 40, sequence: 1, content: Array(1...30)).encoded(for: family)
        let second = Frame(packetType: 48, sequence: 2, content: [14, 0]).encoded(for: family)
        let stream = first + second

        var reassembler = Reassembler(family: family)
        var frames: [[UInt8]] = []
        for start in stride(from: 0, to: stream.count, by: 5) {
            frames += reassembler.feed(Array(stream[start..<min(start + 5, stream.count)]))
        }
        #expect(frames == [first, second])
    }

    @Test(arguments: [BandFamily.generation4, .generation5])
    func discardsBytesBeforeTheStartByte(family: BandFamily) {
        let frame = Frame(packetType: 36, sequence: 3, content: [26, 3, 1]).encoded(for: family)
        var reassembler = Reassembler(family: family)
        #expect(reassembler.feed([0x01, 0x02, 0x03] + frame) == [frame])
    }

    @Test(arguments: [BandFamily.generation4, .generation5])
    func continuesAfterAStartByteThatIsNotAFrame(family: BandFamily) {
        let frame = Frame(packetType: 36, sequence: 3, content: [26, 3, 1]).encoded(for: family)
        var reassembler = Reassembler(family: family)
        // A start byte followed by a declared length that is too small.
        #expect(reassembler.feed([0xAA, 0x00, 0x00, 0x00] + frame) == [frame])
    }
}
