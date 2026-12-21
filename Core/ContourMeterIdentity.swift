import Foundation

public enum ContourMeterIdentity {
    // Product/hardware mapping supplied by the meter owner, independent of GATT field labels.
    public static let models = [
        "7902H": "Contour Next Gen", "7901H": "Contour Next Gen",
        "7802H": "Contour Next One", "7801H": "Contour Next One"
    ]
    public static func normalized(_ raw: [String: String], advertisedName: String? = nil) -> [String: String] {
        var result = raw
        let fields = [raw["hardware"], raw["model"], raw["name"]].compactMap { $0 }
        var code = fields.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.first { models[$0] != nil }
        if code == nil, let name = advertisedName?.uppercased() {
            code = models.keys.sorted().first { code in
                // Accept an exact hardware ID or Contour + ID + numeric serial; avoid loose substring matches.
                if name == code { return true }
                let prefix = "CONTOUR" + code
                guard name.hasPrefix(prefix) else { return false }
                let suffix = name.dropFirst(prefix.count)
                return suffix.allSatisfy { $0.isASCII && $0.isNumber }
            }
        }
        if let code, let model = models[code] {
            result["name"] = "CONTOUR™"
            result["model"] = model
            result["hardware"] = code
        }
        return result
    }
}
