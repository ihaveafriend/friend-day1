import SwiftUI
import UIKit

/// Friend Day1 晨光配色（黑底光字）。
enum GlowPalette {
    static let obsidian = Color(red: 2 / 255, green: 2 / 255, blue: 8 / 255)
    static let deepNight = Color(red: 1 / 255, green: 4 / 255, blue: 18 / 255)
    static let warmWhite = Color(red: 254 / 255, green: 253 / 255, blue: 251 / 255)
    static let gold = Color(red: 237 / 255, green: 182 / 255, blue: 117 / 255)
    static let amber = Color(red: 163 / 255, green: 112 / 255, blue: 70 / 255)
    static let halo = Color(red: 81 / 255, green: 57 / 255, blue: 45 / 255)
}

/// 键盘语音输入 / 语音速记共用的全屏录音界面：手动点「说完了」结束，不再固定 4 秒截断。
struct VoiceCaptureView: View {
    @EnvironmentObject private var model: AppModel
    @State private var breathe = false
    @State private var copied = false

    private var isDictation: Bool { model.captureKind == .dictation }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [GlowPalette.obsidian, GlowPalette.deepNight],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Spacer(minLength: 12)
                content
                Spacer(minLength: 12)
                controls
                    .padding(.bottom, 28)
            }
            .padding(.horizontal, 24)
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(isDictation ? "Friend Day1 · 语音输入" : "语音速记 · 存入记忆库")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(GlowPalette.warmWhite)
                Text(isDictation ? "说完后点「说完了」，再回到刚才的 App" : "说完后点「说完了」，内容会存进个人记忆库")
                    .font(.system(size: 13))
                    .foregroundStyle(GlowPalette.gold.opacity(0.85))
            }
            Spacer()
            Button {
                model.closeCapture()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GlowPalette.warmWhite.opacity(0.8))
                    .frame(width: 36, height: 36)
                    .background(GlowPalette.halo.opacity(0.45))
                    .clipShape(Circle())
            }
            .accessibilityLabel("关闭")
        }
        .padding(.top, 16)
    }

    @ViewBuilder
    private var content: some View {
        switch model.capturePhase {
        case .preparing:
            statusBlock(icon: "mic", title: "准备录音…", detail: "如弹出麦克风权限，请点「允许」")
        case .permissionDenied:
            statusBlock(
                icon: "mic.slash",
                title: "麦克风未开启",
                detail: "请到「设置 → Friend Day1 → 麦克风」打开权限，再回来重试。"
            )
        case .recording:
            recordingBlock
        case .processing:
            VStack(spacing: 18) {
                ProgressView()
                    .controlSize(.large)
                    .tint(GlowPalette.gold)
                Text("识别中…")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(GlowPalette.warmWhite)
            }
        case .dictationDone:
            resultBlock
        case .memorySaved:
            statusBlock(icon: "checkmark.circle", title: "已存入记忆库", detail: model.captureResult)
        case .failed:
            statusBlock(icon: "exclamationmark.triangle", title: "没有识别到内容", detail: model.captureError ?? "请再说一次")
        }
    }

    private var recordingBlock: some View {
        VStack(spacing: 26) {
            ZStack {
                Circle()
                    .fill(GlowPalette.halo.opacity(breathe ? 0.75 : 0.4))
                    .frame(width: 190, height: 190)
                    .blur(radius: 28)
                Circle()
                    .fill(GlowPalette.amber.opacity(0.35))
                    .frame(width: 132, height: 132)
                Circle()
                    .fill(GlowPalette.warmWhite)
                    .frame(width: 104, height: 104)
                    .shadow(color: GlowPalette.gold.opacity(0.8), radius: 18)
                Image(systemName: "mic.fill")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(GlowPalette.obsidian)
            }
            Text("正在听你说…")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(GlowPalette.warmWhite)
                .shadow(color: GlowPalette.gold.opacity(0.7), radius: 10)
            Text(timeString(model.captureElapsed) + " / " + timeString(AppModel.captureMaxSeconds))
                .font(.system(size: 16, weight: .medium, design: .monospaced))
                .foregroundStyle(GlowPalette.gold)
            LiveWaveform(level: model.captureLevel)
        }
    }

    private var resultBlock: some View {
        VStack(spacing: 18) {
            Text("已识别：")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(GlowPalette.gold)
            ScrollView {
                Text(model.captureResult)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(GlowPalette.warmWhite)
                    .shadow(color: GlowPalette.gold.opacity(0.55), radius: 12)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .frame(maxHeight: 220)
            .padding(16)
            .background(GlowPalette.deepNight)
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .stroke(GlowPalette.amber.opacity(0.6), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18))

            HStack(spacing: 8) {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 16, weight: .bold))
                Text("点左上角返回刚才的 App，文字会自动输入")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(GlowPalette.gold)
            .multilineTextAlignment(.center)
        }
    }

    private func statusBlock(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(GlowPalette.gold)
                .shadow(color: GlowPalette.amber.opacity(0.8), radius: 14)
            Text(title)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(GlowPalette.warmWhite)
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 15))
                    .foregroundStyle(GlowPalette.warmWhite.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
        }
    }

    @ViewBuilder
    private var controls: some View {
        switch model.capturePhase {
        case .recording:
            VStack(spacing: 14) {
                Button {
                    model.finishCapture()
                } label: {
                    Text("说完了")
                        .font(.system(size: 20, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .background(GlowPalette.warmWhite)
                        .foregroundStyle(GlowPalette.obsidian)
                        .clipShape(Capsule())
                        .shadow(color: GlowPalette.gold.opacity(0.6), radius: 16)
                }
                .buttonStyle(.plain)
                secondaryButton("取消") { model.closeCapture() }
            }
        case .dictationDone:
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    secondaryButton(copied ? "已复制" : "复制文字") {
                        UIPasteboard.general.string = model.captureResult
                        copied = true
                    }
                    secondaryButton("再说一句") {
                        copied = false
                        model.restartCapture()
                    }
                }
                secondaryButton("完成") { model.closeCapture() }
            }
        case .permissionDenied:
            VStack(spacing: 12) {
                primaryButton("去设置打开麦克风") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                secondaryButton("重试") { model.restartCapture() }
                secondaryButton("关闭") { model.closeCapture() }
            }
        case .memorySaved:
            VStack(spacing: 12) {
                primaryButton("再说一条") { model.restartCapture() }
                secondaryButton("完成") { model.closeCapture() }
            }
        case .failed:
            VStack(spacing: 12) {
                primaryButton("再说一次") { model.restartCapture() }
                secondaryButton("关闭") { model.closeCapture() }
            }
        case .preparing, .processing:
            secondaryButton("取消") { model.closeCapture() }
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background(GlowPalette.warmWhite)
                .foregroundStyle(GlowPalette.obsidian)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(GlowPalette.halo.opacity(0.35))
                .foregroundStyle(GlowPalette.warmWhite)
                .overlay(Capsule().stroke(GlowPalette.amber.opacity(0.6), lineWidth: 1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func timeString(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct LiveWaveform: View {
    let level: Double

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<15, id: \.self) { index in
                Capsule()
                    .fill(barColor(index))
                    .frame(width: 4, height: barHeight(index))
            }
        }
        .frame(height: 64)
        .animation(.easeOut(duration: 0.1), value: level)
        .accessibilityHidden(true)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let distance = abs(Double(index) - 7.0) / 7.0
        let shape = 1.0 - distance * 0.7
        let wobble = 0.75 + 0.25 * sin(Double(index) * 1.7 + level * 9)
        return CGFloat(8 + 52 * level * shape * wobble)
    }

    private func barColor(_ index: Int) -> Color {
        switch abs(index - 7) {
        case 0, 1: return GlowPalette.warmWhite
        case 2, 3: return GlowPalette.gold
        case 4, 5: return GlowPalette.amber
        default: return GlowPalette.halo
        }
    }
}
