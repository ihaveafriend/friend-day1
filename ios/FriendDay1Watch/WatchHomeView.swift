import SwiftUI
import WatchKit

struct WatchHomeView: View {
    @EnvironmentObject private var model: WatchModel

    var body: some View {
        VStack(spacing: 12) {
            Text(model.shortTitle)
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

            Button {
                model.complete()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 26, weight: .bold))
                    .frame(width: 64, height: 64)
                    .background(model.taskID.isEmpty ? Color.gray.opacity(0.35) : Color.white)
                    .foregroundStyle(model.taskID.isEmpty ? Color.secondary : Color.black)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.taskID.isEmpty)
            .accessibilityLabel("完成当前任务")

            Button {
                presentDictation()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "mic")
                    Text("语音速记")
                        .font(.system(size: 13, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(Color.white.opacity(0.16))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .onAppear { model.refreshFromStore() }
    }

    private func presentDictation() {
        model.startMemory()
        WKExtension.shared().visibleInterfaceController?.presentTextInputController(
            withSuggestions: nil,
            allowedInputMode: .plain
        ) { results in
            let text = (results?.first as? String) ?? ""
            Task { @MainActor in
                model.finishMemory(text: text)
            }
        }
    }
}
