import Foundation

public enum MealTiming: String, Codable, CaseIterable, Sendable {
    case unspecified = "Not specified", beforeMeal = "Before meal", afterMeal = "After meal"
}
public enum FastingStatus: String, Codable, CaseIterable, Sendable {
    case unspecified = "Not specified", fasting = "Fasting", notFasting = "Not fasting"
}
public struct ReadingAnnotations: Codable, Equatable, Sendable {
    public var meal: MealTiming = .unspecified
    public var fasting: FastingStatus = .unspecified
    public var notes = ""
    public var place = ""
    public var latitude: Double?
    public var longitude: Double?
    public var locationCapturedAt: Date?
    public var activity: ActivityDetails?
    public var foodMeal: MealDetails?
    public var medication: MedicationDetails?
    public var foodPhotoFilename: String?
    public var approximateLocation: String?
    public var locationCategory: LocationCategory?
    public init() {}
}

public enum ActivityIntensity: String, Codable, CaseIterable, Sendable {
    case none = "None", light = "Light", moderate = "Moderate", intense = "Intense"
}
public struct ActivityDetails: Codable, Equatable, Sendable {
    public var description = ""
    public var durationMinutes: Double?
    public var intensity: ActivityIntensity = .none
    public init() {}
}
public enum CarbUnit: String, Codable, CaseIterable, Sendable {
    case grams = "Grams (g)", carbUnits = "Carb Units (KE)", breadUnits = "Bread Units (BE)", carbChoice = "Carb Choice (CC)", points = "Points (CP)"
    public var symbol: String {
        switch self { case .grams: return "g"; case .carbUnits: return "KE"; case .breadUnits: return "BE"; case .carbChoice: return "CC"; case .points: return "CP" }
    }
}
public struct MealDetails: Codable, Equatable, Sendable {
    public var description = ""
    public var carbUnit: CarbUnit?
    public var carbohydrateAmount: Double?
    public var otherCarbsGrams: Double?
    public init() {}
}
public enum InsulinKind: String, Codable, CaseIterable, Sendable {
    case bolus = "Fast acting Insulin (Bolus)", basal = "Long acting Insulin (Basal)"
}
public struct MedicationDetails: Codable, Equatable, Sendable {
    public var description = ""
    public var insulinKind: InsulinKind?
    public init() {}
}
public enum LocationCategory: String, Codable, CaseIterable, Sendable {
    case home = "Home", work = "Work", gym = "Gym"
}

public enum AnnotationValidation {
    public static func limited(_ text: String) -> String { String(text.prefix(100)) }
    public static func validate(_ annotations: ReadingAnnotations) throws {
        for text in [annotations.activity?.description, annotations.foodMeal?.description, annotations.medication?.description].compactMap({ $0 }) {
            guard text.count <= 100 else { throw MeasurementError.invalid("Descriptions must be 100 characters or fewer") }
        }
        for number in [annotations.activity?.durationMinutes, annotations.foodMeal?.carbohydrateAmount, annotations.foodMeal?.otherCarbsGrams].compactMap({ $0 }) {
            guard number.isFinite, number >= 0 else { throw MeasurementError.invalid("Duration and carbohydrate amounts must be zero or greater") }
        }
        if let meal = annotations.foodMeal, meal.carbohydrateAmount != nil, meal.carbUnit == nil {
            throw MeasurementError.invalid("Select carbohydrate units first")
        }
    }
}

public enum ApproximateArea {
    /// Accepts only area fields, never a street address, house number, or precise coordinates.
    public static func label(neighborhood: String?, city: String?, region: String?, postalCode: String?, country: String?) -> String {
        var seen = Set<String>()
        return [neighborhood, city, region, postalCode, country].compactMap { value in
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
                  seen.insert(value.lowercased()).inserted else { return nil }
            return value
        }.joined(separator: ", ")
    }
}
