/// Decoders for the bodies of command responses.
extension CommandResponse {
    /// The battery level in percent, from a reply to `getBatteryLevel`.
    public func batteryPercent(family: BandFamily) -> Double? {
        guard commandNumber == Command.getBatteryLevel.number, result == .success else { return nil }
        let percent: Double? = switch family {
        case .generation4: body.u16(at: 0).map { Double($0) / 10 }
        case .generation5: body.u32(at: 0).map(Double.init)
        }
        return percent.flatMap { (0...100).contains($0) ? $0 : nil }
    }

    /// The band's serial number, from a reply to `hello`.
    ///
    /// The bytes after the serial field are key material. This function reads the serial field only.
    public func serialNumber(family: BandFamily) -> String? {
        guard commandNumber == Command.hello(family: family).number, result == .success else { return nil }
        return switch family {
        case .generation4: body.text(at: 14, width: 10)
        case .generation5: body.text(at: 14, width: 11)
        }
    }

    /// The firmware version of a generation 5 band, from a reply to `hello`. For example "50.42.1".
    public var generation5FirmwareVersion: String? {
        guard commandNumber == 145, result == .success,
              let major = body.u8(at: 91), let minor = body.u8(at: 92), let patch = body.u8(at: 93)
        else { return nil }
        return "\(major).\(minor).\(patch)"
    }
}
