import Foundation

public enum MeterClock {
    /// Bluetooth Current Time (2A2B), local wall time from iOS, Monday=1 ... Sunday=7.
    public static func payload(date: Date, timezone: TimeZone) -> Data {
        var c = Calendar(identifier: .gregorian); c.timeZone = timezone
        let v = c.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        let year = v.year ?? 0
        return Data([UInt8(year & 255), UInt8(year >> 8), UInt8(v.month ?? 0), UInt8(v.day ?? 0), UInt8(v.hour ?? 0), UInt8(v.minute ?? 0), UInt8(v.second ?? 0), UInt8(((v.weekday ?? 1) + 5) % 7 + 1), 0, 2])
    }
    /// Observed in the user's 7902H capture: 0x44, UTC date/time, signed local offset minutes,
    /// then two trailing zero bytes. Their meaning is not established by this winter trace.
    public static func contourPayload(date: Date, timezone: TimeZone) throws -> Data {
        guard timezone.daylightSavingTimeOffset(for: date) == 0 else {
            throw MeasurementError.invalid("The captured Contour clock format has not been validated during daylight saving time")
        }
        let seconds = timezone.secondsFromGMT(for: date)
        guard seconds % 60 == 0, let offset = Int16(exactly: seconds / 60) else {
            throw MeasurementError.invalid("Meter clock offset cannot be represented in minutes")
        }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let v = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        guard let year = v.year, (1582...9999).contains(year) else { throw MeasurementError.invalid("Invalid iOS clock date") }
        let rawOffset = UInt16(bitPattern: offset)
        return Data([0x44, UInt8(year & 255), UInt8(year >> 8), UInt8(v.month ?? 0), UInt8(v.day ?? 0), UInt8(v.hour ?? 0), UInt8(v.minute ?? 0), UInt8(v.second ?? 0), UInt8(rawOffset & 255), UInt8(rawOffset >> 8), 0, 0])
    }
    public static func date(_ data: Data, timezone: TimeZone) -> Date? {
        let b = Array(data); guard b.count == 10 else { return nil }
        var c = Calendar(identifier: .gregorian); c.timeZone = timezone
        let v = DateComponents(year: Int(b[0]) | Int(b[1]) << 8, month: Int(b[2]), day: Int(b[3]), hour: Int(b[4]), minute: Int(b[5]), second: Int(b[6]))
        guard let date = c.date(from: v), c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date) == v else { return nil }
        return date
    }
}
