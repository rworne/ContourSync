import SwiftUI
import UIKit
import ContourCore

enum GlucoseTheme {
    private static func dynamic(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(uiColor: UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    static func cardBackground(for zone: GlucoseZone) -> Color {
        switch zone {
        case .hypoglycemic:
            return dynamic(light: (0.99, 0.84, 0.84), dark: (0.42, 0.14, 0.16))
        case .normal:
            return dynamic(light: (0.84, 0.96, 0.86), dark: (0.14, 0.34, 0.19))
        case .elevated:
            return dynamic(light: (1.00, 0.95, 0.76), dark: (0.42, 0.35, 0.12))
        }
    }

    static func cardBorder(for zone: GlucoseZone) -> Color {
        switch zone {
        case .hypoglycemic:
            return dynamic(light: (0.90, 0.56, 0.56), dark: (0.72, 0.28, 0.30))
        case .normal:
            return dynamic(light: (0.52, 0.80, 0.57), dark: (0.28, 0.58, 0.35))
        case .elevated:
            return dynamic(light: (0.90, 0.76, 0.36), dark: (0.72, 0.60, 0.22))
        }
    }

    static func barColor(for zone: GlucoseZone) -> Color {
        switch zone {
        case .hypoglycemic: return Color(red: 0.84, green: 0.20, blue: 0.22)
        case .normal: return Color(red: 0.18, green: 0.62, blue: 0.29)
        case .elevated: return Color(red: 0.95, green: 0.76, blue: 0.14)
        }
    }

    static func barTextColor(for zone: GlucoseZone) -> Color {
        switch zone {
        case .hypoglycemic, .normal: return .white
        case .elevated: return Color(red: 0.20, green: 0.16, blue: 0.02)
        }
    }

    static func iconColor(for zone: GlucoseZone) -> Color {
        switch zone {
        case .hypoglycemic: return Color(red: 0.84, green: 0.20, blue: 0.22)
        case .normal: return Color(red: 0.18, green: 0.62, blue: 0.29)
        case .elevated: return Color(red: 0.88, green: 0.66, blue: 0.06)
        }
    }

    static func graphLegendBorder() -> Color {
        dynamic(light: (0.0, 0.0, 0.0), dark: (1.0, 1.0, 1.0)).opacity(0.2)
    }

    static func graphBandColor(for band: GlucoseGraphBand) -> Color {
        switch band {
        case .hypoglycemic:
            // Pastel pink
            return Color(red: 1.00, green: 0.82, blue: 0.87)
        case .normal:
            // Pastel dark green
            return Color(red: 0.64, green: 0.85, blue: 0.68)
        case .highNormal:
            // Pastel green
            return Color(red: 0.84, green: 0.95, blue: 0.82)
        case .hyperglycemic:
            // Pastel yellow
            return Color(red: 1.00, green: 0.95, blue: 0.72)
        }
    }
}
