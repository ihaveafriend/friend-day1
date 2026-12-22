import FriendDay1Shared
import SwiftUI
import UIKit

enum Day1ThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum MorningGold {
    // Adaptive background gradient: warm ivory in light, deep charcoal in dark
    // Light mode: pure crisp white canvas; dark mode unchanged
    static let bgTop = Color(lightHex: 0xFFFFFF, darkHex: 0x0D0F14)
    static let bgBottom = Color(lightHex: 0xFFFFFF, darkHex: 0x12151C)

    // Surfaces
    static let cardSurface = Color(lightHex: 0xFFFFFF, darkHex: 0x161922)
    static let cardElevated = Color(lightHex: 0xF4F5F7, darkHex: 0x1E222E)
    static let inputSurface = Color(lightHex: 0xFFFFFF, darkHex: 0x171A24)
    static let userBubble = Color(lightHex: 0xFBF1DF, darkHex: 0x23201C)
    static let advisorBubble = Color(lightHex: 0xFFFFFF, darkHex: 0x1E222E)
    static let advisorBubbleBorder = Color(lightHex: 0xE6E8EC, darkHex: 0x2C3140)
    static let topIconBg = Color(lightHex: 0xF1F2F4, darkHex: 0x1B1E28)
    static let hairline = Color(lightHex: 0xE6E8EC, darkHex: 0x262A36)

    // Recommended first capsule tint
    static let recommendBg = Color(lightHex: 0xFAF0DF, darkHex: 0x2B2318)
    static let recommendBorder = Color(lightHex: 0xE4C796, darkHex: 0x5C4728)
    static let recommendText = Color(lightHex: 0x7A5318, darkHex: 0xE8C282)

    // Text
    static let warmWhite = Color(lightHex: 0x1C1E24, darkHex: 0xF3F0EA)
    static let mutedText = Color(lightHex: 0x6E727D, darkHex: 0x8E939E)
    static let dimText = Color(lightHex: 0x9A9DA6, darkHex: 0x646874)

    // Accents
    static let gold = Color(lightHex: 0xB8832E, darkHex: 0xE2B46D)
    static let amber = Color(lightHex: 0xC68E3B, darkHex: 0xB8832E)
    static let buttonLightGold = Color(lightHex: 0xD9A452, darkHex: 0xE2B46D)
    static let bronze = Color(lightHex: 0x8F6422, darkHex: 0x51392D)

    static let verdictGo = Color(lightHex: 0x2B9E6D, darkHex: 0x5AD29D)
    static let verdictAdjust = Color(lightHex: 0xB8832E, darkHex: 0xE2B46D)
    static let verdictDrop = Color(lightHex: 0xD45252, darkHex: 0xE86A6A)

    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [bgTop, bgBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var goldStrokeGradient: LinearGradient {
        LinearGradient(
            colors: [gold.opacity(0.45), amber.opacity(0.22), bronze.opacity(0.14)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var goldButtonGradient: LinearGradient {
        LinearGradient(
            colors: [buttonLightGold, amber],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func verdictColor(_ verdict: AdvisorVerdict) -> Color {
        switch verdict {
        case .go: return verdictGo
        case .adjust: return verdictAdjust
        case .drop: return verdictDrop
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }

    init(lightHex: UInt32, darkHex: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? darkHex : lightHex
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return UIColor(red: r, green: g, blue: b, alpha: 1.0)
        })
    }
}
