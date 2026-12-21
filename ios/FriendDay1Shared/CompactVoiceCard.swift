#if os(iOS)
import SwiftUI

public enum FriendPalette {
    public static let obsidian = Color(red: 2 / 255, green: 2 / 255, blue: 8 / 255)
    public static let deepNight = Color(red: 1 / 255, green: 4 / 255, blue: 18 / 255)
    public static let cardFill = Color(red: 22 / 255, green: 22 / 255, blue: 28 / 255)
    public static let buttonDark = Color(red: 38 / 255, green: 38 / 255, blue: 46 / 255)
    public static let warmWhite = Color(red: 254 / 255, green: 253 / 255, blue: 251 / 255)
    public static let gold = Color(red: 237 / 255, green: 182 / 255, blue: 117 / 255)
    public static let amber = Color(red: 163 / 255, green: 112 / 255, blue: 70 / 255)
    public static let halo = Color(red: 81 / 255, green: 57 / 255, blue: 45 / 255)
}

/// Compact, understated "Live Text + Fine Waveform Pill" card shared by Keyboard and Main App.
public struct CompactVoiceCard: View {
    public let liveText: String
    public let audioLevel: Double
    public let isProcessing: Bool
    public let placeholder: String
    public let onCancel: () -> Void
    public let onConfirm: () -> Void

    public init(
        liveText: String,
        audioLevel: Double,
        isProcessing: Bool,
        placeholder: String = "正在聆听…",
        onCancel: @escaping () -> Void,
        onConfirm: @escaping () -> Void
    ) {
        self.liveText = liveText
        self.audioLevel = audioLevel
        self.isProcessing = isProcessing
        self.placeholder = placeholder
        self.onCancel = onCancel
        self.onConfirm = onConfirm
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(displayText)
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(
                                liveText.isEmpty
                                    ? FriendPalette.warmWhite.opacity(0.45)
                                    : FriendPalette.warmWhite
                            )
                            .lineSpacing(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear
                            .frame(height: 1)
                            .id("bottom")
                    }
                }
                .frame(minHeight: 24, maxHeight: 66)
                .onChange(of: liveText) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }

            HStack(spacing: 12) {
                Button(action: onCancel) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(FriendPalette.warmWhite)
                        .frame(width: 11, height: 11)
                        .frame(width: 36, height: 36)
                        .background(FriendPalette.buttonDark)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("取消录音")

                FineWaveformView(level: audioLevel, isProcessing: isProcessing)
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)

                Button(action: onConfirm) {
                    Group {
                        if isProcessing {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .tint(FriendPalette.obsidian)
                                .scaleEffect(0.8)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(FriendPalette.obsidian)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(FriendPalette.gold)
                    .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isProcessing)
                .accessibilityLabel("完成并上屏")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(FriendPalette.cardFill)
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(FriendPalette.halo.opacity(0.6), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var displayText: String {
        if !liveText.isEmpty {
            return liveText
        }
        return isProcessing ? "正在整理文字…" : placeholder
    }
}

public struct FineWaveformView: View {
    public let level: Double
    public let isProcessing: Bool

    private let barCount = 32

    public init(level: Double, isProcessing: Bool) {
        self.level = level
        self.isProcessing = isProcessing
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 0.08, paused: false)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 7.5
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    Capsule()
                        .fill(barColor(index: index))
                        .frame(width: 2, height: barHeight(index: index, phase: phase))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private func barHeight(index: Int, phase: Double) -> CGFloat {
        let center = Double(barCount - 1) / 2.0
        let dist = abs(Double(index) - center) / center
        let envelope = max(0.18, 1.0 - dist * dist * 0.82)

        if isProcessing {
            let shimmer = 0.3 + 0.35 * sin(phase * 0.8 + Double(index) * 0.35)
            return CGFloat(4.0 + 10.0 * envelope * shimmer)
        }

        let clamped = min(max(level, 0.0), 1.0)
        let wave = 0.55 + 0.45 * sin(phase + Double(index) * 0.62)
        let energy = max(0.08, clamped * 0.92 + 0.08)
        let height = 3.5 + 19.5 * envelope * energy * wave
        return CGFloat(min(max(height, 3.5), 23.0))
    }

    private func barColor(index: Int) -> Color {
        let center = Double(barCount - 1) / 2.0
        let dist = abs(Double(index) - center) / center
        if isProcessing {
            return FriendPalette.gold.opacity(0.65)
        }
        if dist < 0.35 {
            return FriendPalette.warmWhite.opacity(0.92)
        } else if dist < 0.68 {
            return FriendPalette.gold.opacity(0.78)
        } else {
            return FriendPalette.warmWhite.opacity(0.35)
        }
    }
}
#endif
