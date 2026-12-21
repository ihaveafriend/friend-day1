import StoreKit
import SwiftUI

struct ProUpgradeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var product: Product?
    @State private var message = "Pro 解锁云端高精度语音、自动标点与去口水词。"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("Friend Day1 Pro")
                    .font(.title2.weight(.semibold))
                Text(message)
                    .foregroundStyle(.secondary)
                if let product {
                    Text(product.displayPrice)
                        .font(.headline)
                }
                Button("订阅 Pro") {
                    Task { await purchase() }
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .padding(24)
            .navigationTitle("升级")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await loadProduct() }
        }
    }

    private func loadProduct() async {
        do {
            let products = try await Product.products(for: ["com.friendday1.app.pro.monthly"])
            product = products.first
            if product == nil {
                message = "当前为 StoreKit 2 订阅占位。配置 App Store 商品后即可购买。"
            }
        } catch {
            message = "暂时无法连接 App Store，可继续使用免费系统语音。"
        }
    }

    private func purchase() async {
        guard let product else {
            message = "尚未配置内购商品，已保持免费语音。"
            return
        }
        do {
            let result = try await product.purchase()
            switch result {
            case .success:
                message = "已解锁 Pro。"
            case .userCancelled:
                message = "已取消。"
            default:
                message = "购买未完成。"
            }
        } catch {
            message = "购买失败，请稍后重试。"
        }
    }
}
