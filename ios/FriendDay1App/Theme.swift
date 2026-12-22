import FriendDay1Shared
import SwiftUI

enum MorningGold {
    static let bgTop = Color(hex: 0x020208)
    static let bgBottom = Color(hex: 0x010412)
    static let cardSurface = Color(hex: 0x0B0E1A)
    static let cardElevated = Color(hex: 0x12172A)
    static let inputSurface = Color(hex: 0x0E1222)

    static let warmWhite = Color(hex: 0xFEFDFB)
    static let mutedText = Color(hex: 0xA8A298)
    static let dimText = Color(hex: 0x6F6A62)

    static let gold = Color(hex: 0xEDB675)
    static let amber = Color(hex: 0xA37046)
    static let bronze = Color(hex: 0x51392D)

    static let verdictGo = Color(hex: 0x5AD29D)
    static let verdictAdjust = Color(hex: 0xEDB675)
    static let verdictDrop = Color(hex: 0xE86A6A)

    static var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [bgTop, bgBottom],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var goldStrokeGradient: LinearGradient {
        LinearGradient(
            colors: [gold.opacity(0.45), amber.opacity(0.22), bronze.opacity(0.18)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static var goldButtonGradient: LinearGradient {
        LinearGradient(
            colors: [gold, amber],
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
}
