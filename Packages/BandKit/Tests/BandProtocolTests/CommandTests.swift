import Testing
@testable import BandProtocol

@Suite struct CommandTests {
    @Test func aCommandFrameHasTheCommandNumberAfterTheSequence() {
        let frame = Command.getBatteryLevel.frame(sequence: 9)
        #expect(frame == Frame(packetType: 35, sequence: 9, content: [26, 0]))
    }

    @Test(arguments: [BandFamily.generation4, .generation5])
    func decodesAResponse(family: BandFamily) throws {
        // Response frame sequence 200, to command 26 with request sequence 9: success, body 0x55.
        let sent = Frame(packetType: 36, sequence: 200, content: [26, 9, 1, 0x55]).encoded(for: family)
        let frame = try #require(Frame(bytes: sent, family: family))
        let response = try #require(CommandResponse(frame))
        #expect(response.commandNumber == 26)
        #expect(response.requestSequence == 9)
        #expect(response.result == .success)
        #expect(response.body.first == 0x55)
    }

    @Test func anEventFrameIsNotAResponse() {
        #expect(CommandResponse(Frame(packetType: 48, sequence: 1, content: [14, 0, 0, 0, 0, 0])) == nil)
    }
}
