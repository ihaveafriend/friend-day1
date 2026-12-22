import PhotosUI
import SwiftUI

struct AdvisorProfileSheet: View {
    @ObservedObject var profile: AdvisorProfileStore
    var onSaved: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var nameDraft: String = ""
    @State private var selectedPhotoItem: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            ZStack {
                MorningGold.backgroundGradient.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 22) {
                        // Avatar preview + picker
                        VStack(spacing: 14) {
                            avatarCircle(size: 88)

                            HStack(spacing: 12) {
                                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                    Label("从相册换头像", systemImage: "photo.on.rectangle")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.white)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 9)
                                        .background(MorningGold.goldButtonGradient)
                                        .clipShape(Capsule())
                                }

                                if profile.avatarImage != nil {
                                    Button {
                                        profile.resetAvatar()
                                    } label: {
                                        Text("恢复默认")
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(MorningGold.mutedText)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(MorningGold.cardElevated)
                                            .clipShape(Capsule())
                                    }
                                }
                            }
                        }
                        .padding(.top, 12)

                        // Name field card
                        VStack(alignment: .leading, spacing: 10) {
                            Text("军师名字")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(MorningGold.mutedText)

                            TextField("给你的 AI 军师起个名字（如：军师 / 老陈）", text: $nameDraft)
                                .font(.system(size: 16))
                                .foregroundStyle(MorningGold.warmWhite)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(MorningGold.cardElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            Text("顶部悬浮署名、聊天回复名字和整点通知标题都会跟着变。")
                                .font(.system(size: 12))
                                .foregroundStyle(MorningGold.dimText)
                        }
                        .padding(16)
                        .background(MorningGold.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(MorningGold.hairline, lineWidth: 0.8)
                        )

                        // Live notification preview
                        VStack(alignment: .leading, spacing: 8) {
                            Text("整点提醒效果预览")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(MorningGold.mutedText)

                            HStack(spacing: 12) {
                                avatarCircle(size: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(previewName) · 10:00")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(MorningGold.warmWhite)
                                    Text("花 5 分钟把今天第一步开个头就行，卡在哪儿直接回我。")
                                        .font(.system(size: 12))
                                        .foregroundStyle(MorningGold.mutedText)
                                        .lineLimit(2)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(MorningGold.cardElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .padding(16)
                        .background(MorningGold.cardSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(MorningGold.hairline, lineWidth: 0.8)
                        )
                    }
                    .padding(16)
                }
            }
            .navigationTitle("军师改名与换头像")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .foregroundStyle(MorningGold.mutedText)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        profile.updateName(nameDraft)
                        onSaved?()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(MorningGold.gold)
                }
            }
            .onAppear {
                nameDraft = profile.displayName
            }
            .onChange(of: selectedPhotoItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        profile.saveAvatar(data: data)
                    }
                    selectedPhotoItem = nil
                }
            }
        }
    }

    private var previewName: String {
        let t = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "军师" : t
    }

    @ViewBuilder
    private func avatarCircle(size: CGFloat) -> some View {
        Group {
            if let img = profile.avatarImage {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Image("BrandLogo")
                    .resizable()
                    .scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .stroke(MorningGold.gold.opacity(0.65), lineWidth: 1.5)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 8, y: 3)
    }
}
