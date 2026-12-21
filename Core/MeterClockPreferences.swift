import Foundation

public struct MeterClockPreferences {
    public static let thresholds: [TimeInterval] = [60, 120, 300, 600]
    public static let defaultThreshold: TimeInterval = 120
    private let defaults: UserDefaults
    private let prefix: String
    public init(defaults: UserDefaults = .standard, meterID: String) {
        self.defaults = defaults; prefix = "clockComparison.\(meterID)."
    }
    public var promptsEnabled: Bool {
        get { defaults.object(forKey: prefix + "promptsEnabled") as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: prefix + "promptsEnabled") }
    }
    public var threshold: TimeInterval {
        get {
            let value = defaults.double(forKey: prefix + "threshold")
            return Self.thresholds.contains(value) ? value : Self.defaultThreshold
        }
        nonmutating set { defaults.set(Self.thresholds.contains(newValue) ? newValue : Self.defaultThreshold, forKey: prefix + "threshold") }
    }
    public static func shouldPrompt(meterDate: Date, phoneDate: Date, enabled: Bool, threshold: TimeInterval) -> Bool {
        enabled && abs(meterDate.timeIntervalSince(phoneDate)) >= threshold
    }
}
