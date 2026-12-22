import Foundation
import SwiftUI
import UIKit

@MainActor
final class AdvisorProfileStore: ObservableObject {
    static let shared = AdvisorProfileStore()

    private static let nameKey = "day1_advisor_name"
    private let avatarURL: URL

    @Published var advisorName: String {
        didSet {
            let trimmed = advisorName.trimmingCharacters(in: .whitespacesAndNewlines)
            UserDefaults.standard.set(trimmed.isEmpty ? "军师" : trimmed, forKey: Self.nameKey)
        }
    }

    @Published private(set) var avatarImage: UIImage?

    var displayName: String {
        let trimmed = advisorName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "军师" : trimmed
    }

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.avatarURL = docs.appendingPathComponent("advisor_avatar.jpg")
        let saved = UserDefaults.standard.string(forKey: Self.nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.advisorName = (saved?.isEmpty == false) ? saved! : "军师"
        if let data = try? Data(contentsOf: avatarURL), let img = UIImage(data: data) {
            self.avatarImage = img
        }
    }

    func updateName(_ newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        advisorName = trimmed.isEmpty ? "军师" : String(trimmed.prefix(16))
    }

    func saveAvatar(data: Data) {
        guard let raw = UIImage(data: data) else { return }
        let squared = Self.cropSquareAndResize(raw, side: 256)
        if let jpeg = squared.jpegData(compressionQuality: 0.85) {
            try? jpeg.write(to: avatarURL, options: .atomic)
        }
        avatarImage = squared
    }

    func resetAvatar() {
        try? FileManager.default.removeItem(at: avatarURL)
        avatarImage = nil
    }

    private static func cropSquareAndResize(_ image: UIImage, side: CGFloat) -> UIImage {
        let size = image.size
        let minSide = min(size.width, size.height)
        let cropOrigin = CGPoint(
            x: (size.width - minSide) / 2,
            y: (size.height - minSide) / 2
        )
        let targetSize = CGSize(width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: targetSize)
        return renderer.image { _ in
            let scale = side / minSide
            let drawRect = CGRect(
                x: -cropOrigin.x * scale,
                y: -cropOrigin.y * scale,
                width: size.width * scale,
                height: size.height * scale
            )
            image.draw(in: drawRect)
        }
    }
}
