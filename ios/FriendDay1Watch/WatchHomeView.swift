import SwiftUI

struct WatchHomeView: View {
    @EnvironmentObject private var model: WatchModel

    private let gold = Color(red: 0.929, green: 0.714, blue: 0.459)

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("当前唯一主线")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(gold)

                Text(model.snapshot.isEmpty ? "暂无锁定主线" : model.snapshot.title)
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)

                if !model.snapshot.firstStep.isEmpty {
                    VStack(spacing: 6) {
                        Text("今天第一步")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(model.snapshot.firstStep)
                            .font(.system(size: 12))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(model.snapshot.firstStepDone ? .secondary : .primary)
                            .strikethrough(model.snapshot.firstStepDone)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        model.toggleFirstStep()
                    } label: {
                        Label(
                            model.snapshot.firstStepDone ? "已完成第一步" : "打卡今天第一步",
                            systemImage: model.snapshot.firstStepDone ? "checkmark.circle.fill" : "circle"
                        )
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(model.snapshot.firstStepDone ? Color.green.opacity(0.25) : gold)
                        .foregroundStyle(model.snapshot.firstStepDone ? Color.green : Color.black)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 6)
        }
        .onAppear { model.refreshFromStore() }
    }
}
