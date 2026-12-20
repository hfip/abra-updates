import SwiftUI
import UIKit

/// ألوان ومسافات موحدة. الداكن هو الافتراضي كما في نسخ أبرا
/// الأخرى، والفاتح/النظام يعملان فعلياً عبر ألوان ديناميكية.
enum Theme {
    private static func dynamic(
        dark: (CGFloat, CGFloat, CGFloat),
        light: (CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(uiColor: UIColor { trait in
            let rgb = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    static let background = dynamic(dark: (0.02, 0.04, 0.07), light: (0.96, 0.97, 0.99))
    static let surface = dynamic(dark: (0.06, 0.10, 0.16), light: (1.0, 1.0, 1.0))
    static let surfaceLight = dynamic(dark: (0.10, 0.16, 0.24), light: (0.90, 0.93, 0.97))
    static let accent = Color(red: 0.25, green: 0.77, blue: 1.0)
    static let amber = Color(red: 1.0, green: 0.69, blue: 0.26)
    static let danger = Color(red: 1.0, green: 0.35, blue: 0.35)
    static let textPrimary = dynamic(dark: (1, 1, 1), light: (0.05, 0.08, 0.12))
    static let textSecondary = dynamic(dark: (0.65, 0.70, 0.78), light: (0.38, 0.44, 0.52))
    static let corner: CGFloat = 14
}

enum AppearanceChoice: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dark: return "داكن"
        case .light: return "فاتح"
        case .system: return "حسب النظام"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}
