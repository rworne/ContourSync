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

public enum PnPID {
    /// Bluetooth SIG Device Information Service PnP ID (2A50): 7 little-endian bytes.
    public static func format(_ data: Data) -> String? {
        let b = Array(data)
        guard b.count == 7 else { return nil }
        let source: String
        switch b[0] {
        case 1: source = "Bluetooth SIG"
        case 2: source = "USB-IF"
        default: source = "Source \(b[0])"
        }
        let vendorID = UInt16(b[1]) | (UInt16(b[2]) << 8)
        let productID = UInt16(b[3]) | (UInt16(b[4]) << 8)
        let version = UInt16(b[5]) | (UInt16(b[6]) << 8)
        return String(
            format: "%@ · VID 0x%04X · PID 0x%04X · v%04X",
            source, vendorID, productID, version
        )
    }
}
