import Foundation

public enum RecordAccessRequest {
    /// Count all stored records (opcode 0x04, operator 0x01 All Records).
    public static func countAll() -> Data { Data([0x04, 0x01]) }

    /// Report all stored records (opcode 0x01, operator 0x01 All Records).
    public static func reportAll() -> Data { Data([0x01, 0x01]) }

    /// Report stored records with sequence number >= minSequence
    /// (opcode 0x01, operator 0x03 Greater than or equal to, filter type 0x01 Sequence number).
    public static func reportFromSequence(_ minSequence: UInt16) -> Data {
        Data([0x01, 0x03, 0x01, UInt8(minSequence & 0xFF), UInt8(minSequence >> 8)])
    }
}

public enum RecordAccessResponse: Equatable {
    case count(Int)
    case result(UInt8)

    /// Decode only a response corresponding to the active request.
    public static func parse(_ data: Data, requestOpcode: UInt8) throws -> Self {
        let b = Array(data)
        guard b.count == 4, b[1] == 0 else { throw MeasurementError.invalid("Malformed RACP response") }
        if b[0] == 5, requestOpcode == 4 {
            return .count(Int(b[2]) | Int(b[3]) << 8)
        }
        guard b[0] == 6, b[2] == requestOpcode, (1...9).contains(b[3]) else {
            throw MeasurementError.invalid("RACP response does not match active request")
        }
        return .result(b[3])
    }
}
