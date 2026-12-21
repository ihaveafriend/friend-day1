import FriendDay1Shared
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @State private var moreOpen = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if moreOpen {
                    MorePanel()
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                }
                taskSurface
                Spacer(minLength: 12)
                voiceMemoryButton
                    .padding(.horizontal, 20)
                    .padding(.bottom, 16)
            }
            .background(Color.fdBackground.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if let toast = model.toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.fdPrimaryText)
                        .foregroundStyle(Color.fdBackground)
                        .clipShape(Capsule())
                        .padding(.bottom, 80)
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
            .fullScreenCover(isPresented: $model.showVoiceCapture) {
                VoiceCaptureView()
                    .environmentObject(model)
            }
            .task {
                await model.bootstrap()
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Friend Day1")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color.fdPrimaryText)
            Spacer()
            Button {
                moreOpen.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.fdSecondaryText)
                    .frame(width: 34, height: 34)
                    .background(moreOpen ? Color.fdSubtle : Color.clear)
                    .clipShape(Circle())
            }
            .accessibilityLabel("更多")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    @ViewBuilder
    private var taskSurface: some View {
        if model.openTasks.isEmpty {
            VStack(spacing: 12) {
                Text("当前没有待办")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.fdSecondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.layout == .blocks {
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Array(model.openTasks.enumerated()), id: \.element.id) { index, task in
                        TaskBlockView(task: task, isCurrent: index == 0) {
                            model.complete(task)
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(model.openTasks.enumerated()), id: \.element.id) { index, task in
                        TaskRowView(task: task, isCurrent: index == 0) {
                            model.complete(task)
                        }
                        if index < model.openTasks.count - 1 {
                            Divider().overlay(Color.fdStroke.opacity(0.5))
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private var voiceMemoryButton: some View {
        Button {
            model.toggleMemoryRecording()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: model.isRecordingMemory ? "waveform" : "mic")
                Text("语音速记")
                    .font(.system(size: 15, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: FriendTheme.voiceHeight)
            .background(Color.fdPrimaryText)
            .foregroundStyle(Color.fdBackground)
            .clipShape(Capsule())
        }
        .accessibilityLabel("语音速记")
    }
}

struct TaskBlockView: View {
    let task: FriendTask
    let isCurrent: Bool
    let onComplete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                CheckCircleButton(action: onComplete)
                Text(task.title)
                    .font(isCurrent ? FriendTheme.taskFontCurrent : FriendTheme.taskFont)
                    .foregroundStyle(Color.fdPrimaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(minHeight: FriendTheme.blockMinHeight, alignment: .top)
        .background(isCurrent ? Color.fdElevated : Color.fdSubtle)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(isCurrent ? Color.fdStroke : Color.fdStroke.opacity(0.4), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }
}

struct TaskRowView: View {
    let task: FriendTask
    let isCurrent: Bool
    let onComplete: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            CheckCircleButton(action: onComplete)
            Text(task.title)
                .font(isCurrent ? FriendTheme.taskFontCurrent : FriendTheme.taskFont)
                .foregroundStyle(Color.fdPrimaryText)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
    }
}

struct CheckCircleButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.fdPrimaryText)
                .frame(width: FriendTheme.checkSize, height: FriendTheme.checkSize)
                .overlay(Circle().stroke(Color.fdPrimaryText.opacity(0.7), lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("完成任务")
    }
}
