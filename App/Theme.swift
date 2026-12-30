import UIKit

enum Theme: String, CaseIterable {
    case auto, light, dark

    static let key = "theme"

    var title: String {
        switch self {
        case .auto: tr("Авто")
        case .light: tr("Светлая")
        case .dark: tr("Тёмная")
        }
    }

    /// У основного значка есть светлый и тёмный вид, iOS выбирает его сама.
    var icon: String? {
        switch self {
        case .auto: nil
        case .light: "IconLight"
        case .dark: "IconDark"
        }
    }

    private var style: UIUserInterfaceStyle {
        switch self {
        case .auto: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }

    /// Через окно, а не `preferredColorScheme`: тот не возвращает открытые настройки к теме iOS.
    func apply() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { window.overrideUserInterfaceStyle = style }
        }
    }

    func applyIcon() async throws {
        guard UIApplication.shared.alternateIconName != icon else { return }
        try await UIApplication.shared.setAlternateIconName(icon)
    }
}
