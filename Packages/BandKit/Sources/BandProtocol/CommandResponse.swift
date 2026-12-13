/// The band's reply to a command. The layout after the frame sequence is the same in both families:
/// command, sequence of the request, result, body.
public struct CommandResponse: Equatable, Sendable {
    public enum Result: Equatable, Sendable {
        case failure, success, pending, unsupported
        case unknown(UInt8)

        init(_ value: UInt8) {
            switch value {
            case 0: self = .failure
            case 1: self = .success
            case 2: self = .pending
            case 3: self = .unsupported
            default: self = .unknown(value)
            }
        }
    }

    public var commandNumber: UInt8
    /// The sequence number of the request that this reply answers.
    public var requestSequence: UInt8
    public var result: Result
    /// For generation 5 this can end with padding zeros.
    public var body: [UInt8]

    public init?(_ frame: Frame) {
        guard frame.packetType == PacketType.commandResponse, frame.content.count >= 3 else { return nil }
        commandNumber = frame.content[0]
        requestSequence = frame.content[1]
        result = Result(frame.content[2])
        body = Array(frame.content.dropFirst(3))
    }
}
