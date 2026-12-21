import FriendDay1Shared
import SwiftUI
import UIKit

struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var voice = BackgroundVoiceCoordinator.shared
    @State private var sampleText = ""
    @FocusState private var sampleFocused: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [FriendPalette.obsidian, FriendPalette.deepNight],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Friend Day1")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(FriendPalette.warmWhite)
                        Text("在任意 App 原地说话、边说边出字的 AI 语音键盘。")
                            .font(.system(size: 15))
                            .foregroundStyle(FriendPalette.warmWhite.opacity(0.68))
                    }
                    .padding(.top, 20)

                    // Step 1
                    stepCard(
                        number: "1",
                        title: "开启 Friend Day1 语音键盘",
                        subtitle: "前往系统设置 → 键盘 → 开启 Friend Day1，并打开「允许完全访问」。"
                    ) {
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "gearshape.fill")
                                Text("一键前往系统设置")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(FriendPalette.obsidian)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(FriendPalette.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    // Step 2
                    stepCard(
                        number: "2",
                        title: "激活原地语音通道",
                        subtitle: "授权麦克风与语音识别后，在 X、微信里说话将直接原地出字，不再跳走。"
                    ) {
                        Button {
                            Task {
                                await model.activateBackgroundVoice()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: voice.isKeepAliveActive ? "checkmark.circle.fill" : "mic.fill")
                                Text(voice.isKeepAliveActive ? "原地语音通道已就绪" : "允许麦克风与语音识别")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundStyle(voice.isKeepAliveActive ? FriendPalette.gold : FriendPalette.warmWhite)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(voice.isKeepAliveActive ? FriendPalette.gold.opacity(0.14) : FriendPalette.buttonDark)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(voice.isKeepAliveActive ? FriendPalette.gold.opacity(0.5) : FriendPalette.halo.opacity(0.6), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    // Step 3: Live test box
                    VStack(alignment: .leading, spacing: 10) {
                        Text("在这里试说一句")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(FriendPalette.warmWhite.opacity(0.85))

                        TextField(
                            "",
                            text: $sampleText,
                            prompt: Text("点这里，点左下角 🌐 切到 Friend Day1 试说一句…")
                                .foregroundStyle(FriendPalette.warmWhite.opacity(0.38)),
                            axis: .vertical
                        )
                        .focused($sampleFocused)
                        .font(.system(size: 15))
                        .foregroundStyle(FriendPalette.warmWhite)
                        .lineLimit(2...4)
                        .padding(14)
                        .background(FriendPalette.cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(sampleFocused ? FriendPalette.gold.opacity(0.7) : FriendPalette.halo.opacity(0.55), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }

                    Button {
                        sampleFocused = false
                        model.completeOnboarding()
                    } label: {
                        Text("进入主页")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(FriendPalette.warmWhite.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(FriendPalette.cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(FriendPalette.halo.opacity(0.6), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .padding(.bottom, 24)
                }
                .padding(.horizontal, 20)
            }
        }
        .preferredColorScheme(.dark)
    }

    private func stepCard<Content: View>(
        number: String,
        title: String,
        subtitle: String,
        @ViewBuilder action: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(number)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(FriendPalette.obsidian)
                    .frame(width: 24, height: 24)
                    .background(FriendPalette.gold)
                    .clipShape(Circle())
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FriendPalette.warmWhite)
            }
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(FriendPalette.warmWhite.opacity(0.62))
                .lineSpacing(3)
            action()
        }
        .padding(16)
        .background(FriendPalette.cardFill)
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(FriendPalette.halo.opacity(0.55), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
