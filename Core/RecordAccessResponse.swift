import Foundation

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
