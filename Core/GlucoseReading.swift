import Foundation

public struct GlucoseReading: Identifiable, Equatable, Sendable {
    public let id: String
    public let meter: String
    public let sequence: Int
    public let date: Date
    public let mgdL: Double
    public let timezone: String
    public var annotations: ReadingAnnotations
    public var version: Int
    public var existingHealthSample: Bool
    public var synced: Bool
    public init(meter: String, sequence: Int, date: Date, mgdL: Double, timezone: String, synced: Bool = false, annotations: ReadingAnnotations = .init(), version: Int = 1, existingHealthSample: Bool = false) {
        self.meter = meter; self.sequence = sequence; self.date = date; self.mgdL = mgdL
        self.timezone = timezone; self.synced = synced; self.annotations = annotations; self.version = version; self.existingHealthSample = existingHealthSample
        // Use timestamp as well as sequence because meter sequence numbers can wrap.
        id = "\(meter):\(sequence):\(Int(date.timeIntervalSince1970))"
    }
}

public struct ControlSolutionReading: Identifiable, Equatable, Sendable {
    public let id: String
    public let meter: String
    public let sequence: Int
    public let date: Date
    public let mgdL: Double
    public let timezone: String

    public init(meter: String, sequence: Int, date: Date, mgdL: Double, timezone: String) {
        self.meter = meter
        self.sequence = sequence
        self.date = date
        self.mgdL = mgdL
        self.timezone = timezone
        id = "cs:\(meter):\(sequence):\(Int(date.timeIntervalSince1970))"
    }
}

public enum ParsedGlucoseRecord: Equatable, Sendable {
    case bloodGlucose(GlucoseReading)
    case controlSolution(ControlSolutionReading)
}

public enum MeasurementError: Error, LocalizedError {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let reason) = self { return reason }; return nil }
}

public enum GlucoseParser {
    /// Bluetooth SIG Glucose Measurement (2A18). Meter wall time is interpreted in the user-confirmed zone.
    public static func parse(_ data: Data, meter: String, timezone: TimeZone) throws -> GlucoseReading {
        switch try parseOutcome(data, meter: meter, timezone: timezone) {
        case .bloodGlucose(let reading):
            return reading
        case .controlSolution:
            throw MeasurementError.invalid("Control solution reading excluded")
        }
    }

    /// Parses a 2A18 packet and separates control solution tests from blood glucose readings.
    public static func parseOutcome(_ data: Data, meter: String, timezone: TimeZone) throws -> ParsedGlucoseRecord {
        let b = Array(data)
        func fail(_ reason: String) -> MeasurementError { .invalid(reason) }
        guard b.count >= 10 else { throw fail("Truncated measurement") }
        let flags = b[0]
        guard flags & 0xE0 == 0 else { throw fail("Reserved measurement flags") }
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = timezone
        let c = DateComponents(year: u16(3), month: Int(b[5]), day: Int(b[6]), hour: Int(b[7]), minute: Int(b[8]), second: Int(b[9]))
        guard let base = calendar.date(from: c), calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: base) == c else {
            throw fail("Invalid or unknown meter date")
        }
        var i = 10; var offset = 0
        if flags & 1 != 0 {
            guard b.count >= i + 2 else { throw fail("Missing time offset") }
            let raw = u16(i)
            guard raw != 0x8000 else { throw fail("Unknown meter time offset") }
            offset = Int(Int16(bitPattern: UInt16(raw))); i += 2
        }
        guard flags & 2 != 0, b.count >= i + 3 else { throw fail("Missing glucose concentration") }
        let raw = u16(i)
        guard ![0x07FE, 0x07FF, 0x0800, 0x0801, 0x0802].contains(raw) else { throw fail("Non-numeric SFLOAT") }
        var mantissa = raw & 0xFFF; if mantissa & 0x800 != 0 { mantissa -= 4096 }
        var exponent = raw >> 12; if exponent & 8 != 0 { exponent -= 16 }
        let concentration = Double(mantissa) * pow(10, Double(exponent))
        // SIG units are kg/L or mol/L, not mg/dL or mmol/L.
        let mgdL = concentration * (flags & 4 == 0 ? 100_000 : 18_015.588)
        let sampleType = b[i + 2] & 0x0F
        let sampleLocation = b[i + 2] >> 4
        let isControlSolution = sampleType == 10 || sampleLocation == 4
        if !isControlSolution {
            guard (1...9).contains(sampleType) else {
                throw fail("Unsupported sample type 0x\(String(sampleType, radix: 16)) (location 0x\(String(sampleLocation, radix: 16)))")
            }
            // SIG location values: finger=1, alternate site=2, earlobe=3,
            // control solution=4 (handled above), location unavailable=15. Zero is reserved.
            guard [1, 2, 3, 15].contains(sampleLocation) else {
                throw fail("Unsupported sample location 0x\(String(sampleLocation, radix: 16)) (type 0x\(String(sampleType, radix: 16)))")
            }
        }
        i += 3
        if flags & 8 != 0 {
            guard b.count >= i + 2 else { throw fail("Missing sensor status") }
            guard u16(i) == 0 else { throw fail("Sensor reported a status warning; review on meter") }; i += 2
        }
        guard b.count == i, mgdL.isFinite, mgdL > 0 else { throw fail("Invalid measurement payload") }
        let date = base.addingTimeInterval(Double(offset) * 60)
        guard date <= Date().addingTimeInterval(300) else { throw fail("Meter date is in the future") }
        if isControlSolution {
            return .controlSolution(ControlSolutionReading(meter: meter, sequence: u16(1), date: date, mgdL: mgdL, timezone: timezone.identifier))
        }
        return .bloodGlucose(GlucoseReading(meter: meter, sequence: u16(1), date: date, mgdL: mgdL, timezone: timezone.identifier))
    }
}
