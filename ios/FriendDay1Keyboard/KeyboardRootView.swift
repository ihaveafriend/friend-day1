import FriendDay1Shared
import SwiftUI

struct KeyboardRootView: View {
    let insertText: (String) -> Void
    let deleteBackward: () -> Void
    let openHostApp: (String) -> Void
    let completeCurrent: () -> Void
    let switchKeyboard: () -> Void
    let needsInputModeSwitchKey: Bool

    @State private var moreOpen = false
    @State private var voiceTier = AppGroupStore.shared.voiceTier
    @State private var currentTitle = AppGroupStore.shared.currentTask?.shortTitle ?? "当前没有待办"
    @State private var breathe = false

    var body: some View {
        VStack(spacing: 10) {
            topBar
            if moreOpen {
                moreMenu
            }
            voiceCanvas
            utilityBar
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(KeyboardPalette.obsidian.ignoresSafeArea())
        .onAppear {
            currentTitle = AppGroupStore.shared.currentTask?.shortTitle ?? "当前没有待办"
            voiceTier = AppGroupStore.shared.voiceTier
            withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            Button(action: completeCurrent) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(KeyboardPalette.warmWhite)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(KeyboardPalette.warmWhite.opacity(0.75), lineWidth: 1.4))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成当前任务")

            Text(currentTitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(KeyboardPalette.warmWhite)
                .lineLimit(1)
            Spacer()
            Button {
                moreOpen.toggle()
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(KeyboardPalette.warmWhite.opacity(0.72))
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("更多")
        }
    }

    private var moreMenu: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("语音", selection: $voiceTier) {
                Text("仅离线").tag(VoiceTier.free)
                Text("云端").tag(VoiceTier.pro)
            }
            .pickerStyle(.segmented)
            .onChange(of: voiceTier) { _, value in
                AppGroupStore.shared.voiceTier = value
            }
            Button("语音存记忆库") {
                AppGroupStore.shared.voiceCaptureMode = "memory"
                openHostApp("memory")
                moreOpen = false
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(KeyboardPalette.warmWhite)
        }
        .padding(10)
        .background(KeyboardPalette.deepNight)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var voiceCanvas: some View {
        Button {
            openHostApp("voice")
        } label: {
            VStack(spacing: 14) {
                Spacer(minLength: 4)
                ZStack {
                    Circle()
                        .fill(KeyboardPalette.halo.opacity(breathe ? 0.55 : 0.32))
                        .frame(width: 92, height: 92)
                        .blur(radius: 10)
                    Circle()
                        .fill(KeyboardPalette.amber.opacity(0.28))
                        .frame(width: 74, height: 74)
                    Circle()
                        .fill(KeyboardPalette.warmWhite)
                        .frame(width: 58, height: 58)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(KeyboardPalette.obsidian)
                }
                VStack(spacing: 4) {
                    Text("点按开始语音输入")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(KeyboardPalette.warmWhite)
                    Text("跳到 Friend Day1 说话，说完返回自动输入")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(KeyboardPalette.gold.opacity(0.9))
                }
                Spacer(minLength: 2)
                MorningLightWaveBar(active: breathe)
                    .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, minHeight: 148)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(KeyboardPalette.deepNight)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22)
                            .stroke(KeyboardPalette.gold.opacity(breathe ? 0.38 : 0.18), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.22).onEnded { _ in
                openHostApp("voice")
            }
        )
        .accessibilityLabel("点按开始语音输入")
    }

    private var utilityBar: some View {
        HStack(spacing: 8) {
            Button(action: switchKeyboard) {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 16, weight: .semibold))
                    Text("系统键盘")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(KeyboardPalette.warmWhite)
                .frame(minWidth: 108, minHeight: 44)
                .padding(.horizontal, 10)
                .background(KeyboardPalette.deepNight)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换到系统键盘")
            .opacity(needsInputModeSwitchKey ? 1 : 0.92)

            Spacer(minLength: 4)

            Button(action: deleteBackward) {
                Image(systemName: "delete.left")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(KeyboardPalette.warmWhite)
                    .frame(width: 52, height: 44)
                    .background(KeyboardPalette.deepNight)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除")

            Button {
                insertText("\n")
            } label: {
                Text("换行")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(KeyboardPalette.obsidian)
                    .frame(width: 64, height: 44)
                    .background(KeyboardPalette.warmWhite)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("换行")
        }
    }
}

private struct MorningLightWaveBar: View {
    let active: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(0..<11, id: \.self) { index in
                Capsule()
                    .fill(barColor(index))
                    .frame(width: 3, height: barHeight(index))
            }
        }
        .frame(height: 18)
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let base: [CGFloat] = [6, 9, 12, 8, 14, 16, 13, 8, 11, 9, 6]
        let lift: CGFloat = active ? 3 : 0
        return base[index] + (index.isMultiple(of: 2) ? lift : lift / 2)
    }

    private func barColor(_ index: Int) -> Color {
        switch index {
        case 4, 5, 6: return KeyboardPalette.warmWhite
        case 3, 7: return KeyboardPalette.gold
        case 2, 8: return KeyboardPalette.amber
        default: return KeyboardPalette.halo
        }
    }
}

private enum KeyboardPalette {
    static let obsidian = Color(red: 2 / 255, green: 2 / 255, blue: 8 / 255)
    static let deepNight = Color(red: 1 / 255, green: 4 / 255, blue: 18 / 255)
    static let warmWhite = Color(red: 254 / 255, green: 253 / 255, blue: 251 / 255)
    static let gold = Color(red: 237 / 255, green: 182 / 255, blue: 117 / 255)
    static let amber = Color(red: 163 / 255, green: 112 / 255, blue: 70 / 255)
    static let halo = Color(red: 81 / 255, green: 57 / 255, blue: 45 / 255)
}
