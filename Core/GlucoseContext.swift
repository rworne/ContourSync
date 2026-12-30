import Foundation

public struct GlucoseContext: Equatable, Sendable {
    public let sequence: Int
    public let meal: MealTiming
    public let fasting: FastingStatus
    public let rawMealCode: UInt8?

    public init(sequence: Int, meal: MealTiming = .unspecified, fasting: FastingStatus = .unspecified, rawMealCode: UInt8? = nil) {
        self.sequence = sequence
        self.meal = meal
        self.fasting = fasting
        self.rawMealCode = rawMealCode
    }
}

public enum GlucoseContextParser {
    /// Bluetooth SIG Glucose Measurement Context (2A34) decoder focusing on meal/fasting markers.
    public static func parse(_ data: Data) throws -> GlucoseContext {
        let b = Array(data)
        guard b.count >= 3 else { throw MeasurementError.invalid("Truncated glucose context") }
        let flags = b[0]
        let sequence = Int(b[1]) | (Int(b[2]) << 8)
        var i = 3

        if flags & 0x80 != 0 {
            // Extended Flags
            guard b.count >= i + 1 else { throw MeasurementError.invalid("Missing context extended flags") }
            i += 1
        }
        if flags & 0x01 != 0 {
            // Carbohydrate ID (1) + Carbohydrate SFLOAT (2)
            guard b.count >= i + 3 else { throw MeasurementError.invalid("Missing context carbohydrate") }
            i += 3
        }
        var meal: MealTiming = .unspecified
        var fasting: FastingStatus = .unspecified
        var rawMealCode: UInt8?
        if flags & 0x02 != 0 {
            // Meal (1 byte): 1=Preprandial, 2=Postprandial, 3=Fasting, 4=Casual, 5=Bedtime
            guard b.count >= i + 1 else { throw MeasurementError.invalid("Missing context meal marker") }
            let code = b[i]
            rawMealCode = code
            switch code {
            case 1: meal = .beforeMeal
            case 2: meal = .afterMeal
            case 3: fasting = .fasting
            default: break
            }
            i += 1
        }
        if flags & 0x04 != 0 {
            // Tester-Health (1 byte)
            guard b.count >= i + 1 else { throw MeasurementError.invalid("Missing context tester-health") }
            i += 1
        }
        if flags & 0x08 != 0 {
            // Exercise Duration (2 bytes) + Intensity (1 byte)
            guard b.count >= i + 3 else { throw MeasurementError.invalid("Missing context exercise") }
            i += 3
        }
        if flags & 0x10 != 0 {
            // Medication ID (1 byte) + Medication SFLOAT (2 bytes)
            guard b.count >= i + 3 else { throw MeasurementError.invalid("Missing context medication") }
            i += 3
        }
        if flags & 0x40 != 0 {
            // HbA1c SFLOAT (2 bytes)
            guard b.count >= i + 2 else { throw MeasurementError.invalid("Missing context HbA1c") }
            i += 2
        }
        guard b.count == i else { throw MeasurementError.invalid("Invalid glucose context payload length") }
        return GlucoseContext(sequence: sequence, meal: meal, fasting: fasting, rawMealCode: rawMealCode)
    }
}
