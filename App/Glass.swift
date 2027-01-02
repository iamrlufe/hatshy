import SwiftUI

/// Стиль «Стекло»: ровный фон, стеклянные кнопки, оранжевый — голос и главное действие. Тема та же, что в iOS.
extension Color {
    /// Фон экрана и карточек. `voice` — оранжевый для текста: в светлой теме он темнее, чтобы читался.
    static let ocean = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.64, green: 0.79, blue: 1, alpha: 1)
            : UIColor(red: 0.09, green: 0.30, blue: 0.64, alpha: 1)
    })
    static let ink = Color("Ink"), surface = Color("Surface"), voice = Color("AccentColor")
}

struct GlassButtonStyle: ButtonStyle {
    var isProminent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(isProminent ? .semibold : .regular)
            .foregroundStyle(isProminent && isEnabled ? Color.onFlame : .primary)
            .padding(.horizontal, 20).frame(minHeight: 50)
            .contentShape(.capsule)
            .glass(tint: isProminent && isEnabled ? .flame : nil)
            .opacity(isEnabled ? configuration.isPressed ? 0.7 : 1 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.946 : 1).motion(0.22, value: configuration.isPressed)
    }
}

/// Столбики громкости.
struct Bars: View {
    let levels: [Float]
    /// Доля уже прослушанного: она оранжевая.
    var played = 1.0
    var playedColor: Color = .voice
    var remainingColor: Color = .primary.opacity(0.28)

    var body: some View {
        Canvas { context, size in
            let step = size.width / CGFloat(max(levels.count, 1)), width = max(2, step * 0.55)
            for (i, level) in levels.enumerated() {
                let height = max(width, size.height * CGFloat(level))
                let bar = CGRect(x: (CGFloat(i) + 0.5) * step - width / 2, y: (size.height - height) / 2, width: width, height: height)
                let isPlayed = (Double(i) + 0.5) / Double(levels.count) <= played
                context.fill(Path(roundedRect: bar, cornerRadius: width / 2), with: .color(isPlayed ? playedColor : remainingColor))
            }
        }
        .accessibilityHidden(true)
    }
}
