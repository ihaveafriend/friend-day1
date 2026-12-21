import FriendDay1Shared
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var voice = BackgroundVoiceCoordinator.shared

    var body: some View {
        Group {
            if !model.hasCompletedOnboarding {
                OnboardingView()
            } else {
                homeView
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await model.bootstrap()
        }
    }

    private var homeView: some View {
        NavigationStack {
            ZStack {
                LinearGradient(
                    colors: [FriendPalette.obsidian, FriendPalette.deepNight],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    header

                    if let notice = model.activationNotice {
                        activationBanner(notice)
                            .padding(.horizontal, 20)
                            .padding(.bottom, 12)
                    }

                    contentArea

                    bottomVoiceArea
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 14)
                }
            }
            .overlay(alignment: .top) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(FriendPalette.gold)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(FriendPalette.cardFill)
                        .overlay(
                            Capsule()
                                .stroke(FriendPalette.gold.opacity(0.45), lineWidth: 1)
                        )
                        .clipShape(Capsule())
                        .padding(.top, 56)
                }
            }
            .sheet(isPresented: $model.showProSheet) {
                ProUpgradeSheet()
            }
            .sheet(isPresented: $model.showSettings) {
                SettingsSheet()
            }
            .sheet(isPresented: $model.showMemories) {
                MemoryVaultView()
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Friend Day1")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(FriendPalette.warmWhite)

            Spacer()

            Button {
                Task { await model.toggleBackgroundVoice() }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(voice.isKeepAliveActive ? FriendPalette.gold : FriendPalette.warmWhite.opacity(0.35))
                        .frame(width: 7, height: 7)
                    Text(voice.isKeepAliveActive ? "语音通道保活中 · 点按关闭" : (voice.didAutoSleep ? "已休眠省电 · 点按开启" : "点按激活语音"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(voice.isKeepAliveActive ? FriendPalette.gold : FriendPalette.warmWhite.opacity(0.7))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(FriendPalette.cardFill)
                .overlay(
                    Capsule()
                        .stroke(voice.isKeepAliveActive ? FriendPalette.gold.opacity(0.4) : FriendPalette.halo.opacity(0.55), lineWidth: 1)
                )
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                model.showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.75))
                    .frame(width: 34, height: 34)
                    .background(FriendPalette.cardFill)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private func activationBanner(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(FriendPalette.gold)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(FriendPalette.warmWhite)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                model.activationNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.55))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .background(FriendPalette.gold.opacity(0.14))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(FriendPalette.gold.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    @ViewBuilder
    private var contentArea: some View {
        if model.openTasks.isEmpty && model.memories.isEmpty {
            VStack(spacing: 12) {
                Text("在任意 App 用 Friend Day1 键盘说话即可输入")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.78))
                    .multilineTextAlignment(.center)
                Text("顺口说一句「加入任务」或「帮我记一下」，会自动出现在这里。")
                    .font(.system(size: 13))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.45))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if !model.openTasks.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("专注任务")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(FriendPalette.gold.opacity(0.9))

                            VStack(spacing: 8) {
                                ForEach(Array(model.openTasks.enumerated()), id: \.element.id) { index, task in
                                    TaskRowCard(task: task, isCurrent: index == 0) {
                                        model.complete(task)
                                    }
                                }
                            }
                        }
                    }

                    if !model.memories.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("最近语音记忆")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.58))
                                Spacer()
                                if model.memories.count > 5 {
                                    Button("查看全部") {
                                        model.showMemories = true
                                    }
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(FriendPalette.gold)
                                }
                            }

                            VStack(spacing: 8) {
                                ForEach(model.memories.prefix(5)) { item in
                                    MemoryRowCard(item: item) {
                                        model.deleteMemory(item)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder
    private var bottomVoiceArea: some View {
        if voice.voiceState == "recording" || voice.voiceState == "processing" {
            CompactVoiceCard(
                liveText: voice.livePartialText,
                audioLevel: voice.liveAudioLevel,
                isProcessing: voice.voiceState == "processing",
                placeholder: "正在聆听…（说「加入任务」可自动建任务）",
                onCancel: { model.cancelInPlaceRecording() },
                onConfirm: { model.stopInPlaceRecording() }
            )
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        } else {
            Button {
                model.startInPlaceRecording()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text("语音速记")
                        .font(.system(size: 15, weight: .semibold))
                }
                .foregroundStyle(FriendPalette.obsidian)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(FriendPalette.gold)
                .clipShape(Capsule())
                .shadow(color: FriendPalette.amber.opacity(0.25), radius: 10, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("语音速记")
        }
    }
}

private struct TaskRowCard: View {
    let task: FriendTask
    let isCurrent: Bool
    let onComplete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onComplete) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isCurrent ? FriendPalette.gold : FriendPalette.warmWhite.opacity(0.65))
                    .frame(width: 26, height: 26)
                    .overlay(
                        Circle()
                            .stroke(isCurrent ? FriendPalette.gold : FriendPalette.warmWhite.opacity(0.35), lineWidth: 1.5)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成任务")

            Text(task.title)
                .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(FriendPalette.warmWhite)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(FriendPalette.cardFill)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(isCurrent ? FriendPalette.gold.opacity(0.45) : FriendPalette.halo.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct MemoryRowCard: View {
    let item: MemoryItem
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text)
                    .font(.system(size: 14))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.9))
                Text(item.createdAt)
                    .font(.system(size: 11))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.4))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(FriendPalette.warmWhite.opacity(0.38))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除记忆")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(FriendPalette.cardFill.opacity(0.85))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(FriendPalette.halo.opacity(0.35), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
