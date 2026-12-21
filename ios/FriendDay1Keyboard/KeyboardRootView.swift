import FriendDay1Shared
import SwiftUI

struct KeyboardRootView: View {
    @ObservedObject var state: KeyboardStateModel
    let startInPlaceVoice: () -> Void
    let stopInPlaceVoice: () -> Void
    let cancelInPlaceVoice: () -> Void
    let insertText: (String) -> Void
    let deleteBackward: () -> Void
    let openHostApp: (String) -> Void
    let switchKeyboard: () -> Void
    let needsInputModeSwitchKey: Bool

    var body: some View {
        VStack(spacing: 10) {
            topStrip
            Spacer(minLength: 0)
            centerArea
            Spacer(minLength: 0)
            bottomRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            LinearGradient(
                colors: [FriendPalette.obsidian, FriendPalette.deepNight],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private var topStrip: some View {
        if let toast = state.toastMessage {
            HStack(spacing: 6) {
                Text(toast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FriendPalette.gold)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(FriendPalette.cardFill)
            .overlay(
                Capsule()
                    .stroke(FriendPalette.gold.opacity(0.45), lineWidth: 1)
            )
            .clipShape(Capsule())
            .transition(.opacity)
        } else if state.voiceState == "idle" && state.showFocusBanner {
            focusTaskPill
        }
    }

    private var focusTaskPill: some View {
        HStack(spacing: 8) {
            Button {
                openHostApp("tasks")
            } label: {
                HStack(spacing: 6) {
                    Text("✦")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(FriendPalette.gold)
                    Text(state.currentTask?.shortTitle ?? "试着说「明天提醒我…加入任务」")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(FriendPalette.warmWhite.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button {
                state.dismissFocusBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.5))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("暂时收起")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(FriendPalette.cardFill.opacity(0.9))
        .overlay(
            Capsule()
                .stroke(FriendPalette.halo.opacity(0.7), lineWidth: 1)
        )
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var centerArea: some View {
        if state.voiceState == "recording" || state.voiceState == "processing" {
            CompactVoiceCard(
                liveText: state.livePartialText,
                audioLevel: state.liveAudioLevel,
                isProcessing: state.voiceState == "processing",
                placeholder: "正在聆听…",
                onCancel: cancelInPlaceVoice,
                onConfirm: stopInPlaceVoice
            )
        } else {
            idleMicButton
        }
    }

    private var idleMicButton: some View {
        VStack(spacing: 8) {
            Button(action: startInPlaceVoice) {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(FriendPalette.obsidian)
                    Text(state.isBackgroundReady ? "点按说话" : "激活原地语音（仅需一次）")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(FriendPalette.obsidian)
                }
                .padding(.horizontal, 24)
                .frame(height: 50)
                .background(FriendPalette.gold)
                .clipShape(Capsule())
                .shadow(color: FriendPalette.amber.opacity(0.28), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.isBackgroundReady ? "点按说话" : "激活原地语音")

            HStack(spacing: 5) {
                Circle()
                    .fill(state.isBackgroundReady ? FriendPalette.gold : FriendPalette.warmWhite.opacity(0.3))
                    .frame(width: 6, height: 6)
                Text(state.isBackgroundReady ? "原地语音就绪 · 不跳走" : "激活后即可在当前页面原地说话")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.45))
            }
        }
    }

    private var bottomRow: some View {
        HStack(spacing: 10) {
            if needsInputModeSwitchKey {
                Button(action: switchKeyboard) {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(FriendPalette.warmWhite.opacity(0.85))
                        .frame(width: 44, height: 38)
                        .background(FriendPalette.cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(FriendPalette.halo.opacity(0.45), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换键盘")
            }

            Spacer()

            Button(action: deleteBackward) {
                Image(systemName: "delete.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.85))
                    .frame(width: 50, height: 38)
                    .background(FriendPalette.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(FriendPalette.halo.opacity(0.45), lineWidth: 1)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除")

            Button {
                insertText("\n")
            } label: {
                Text("换行")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(FriendPalette.obsidian)
                    .frame(width: 60, height: 38)
                    .background(FriendPalette.warmWhite)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("换行")
        }
    }
}
