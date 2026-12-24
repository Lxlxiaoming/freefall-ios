import Foundation

/// Only a complete, unambiguous phrase is eligible for execution without a model.
enum LocalCommand {
    case home

    init?(_ input: String) {
        let phrase = input.components(separatedBy: .whitespacesAndNewlines).joined()
            .trimmingCharacters(in: CharacterSet(charactersIn: "。.！!"))
        switch phrase {
        case "回到主屏幕", "返回主屏幕", "回主屏幕", "回到主屏", "返回主屏", "回到桌面", "返回桌面", "回桌面":
            self = .home
        default:
            return nil
        }
    }
}
