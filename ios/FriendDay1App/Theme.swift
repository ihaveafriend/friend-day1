import SwiftUI

enum FriendTheme {
    static let taskFont = Font.system(size: 15, weight: .regular)
    static let taskFontCurrent = Font.system(size: 15, weight: .semibold)
    static let checkSize: CGFloat = 28
    static let voiceHeight: CGFloat = 48
    static let blockMinHeight: CGFloat = 118
}

extension Color {
    static let fdBackground = Color(.systemBackground)
    static let fdSubtle = Color(.secondarySystemBackground)
    static let fdElevated = Color(.tertiarySystemBackground)
    static let fdPrimaryText = Color(.label)
    static let fdSecondaryText = Color(.secondaryLabel)
    static let fdStroke = Color(.separator)
}
