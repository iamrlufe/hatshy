import SwiftUI

/// Общая кривая движения и приёмы, одинаковые в приложении и клавиатуре. При «Уменьшении движения» анимации нет.
enum Motion {
    static func curve(_ duration: Double) -> Animation { .timingCurve(0.22, 0.8, 0.2, 1, duration: duration) }
    /// Новая надпись поднимается снизу на 7 pt и проявляется с 0.2.
    static let rise = AnyTransition.modifier(active: Rise(isActive: true), identity: Rise(isActive: false))
    /// Новый значок растёт с 0.5 до 1.
    static let grow = AnyTransition.scale(scale: 0.5).combined(with: .opacity)

    private struct Rise: ViewModifier {
        let isActive: Bool
        func body(content: Content) -> some View { content.opacity(isActive ? 0.2 : 1).offset(y: isActive ? 7 : 0) }
    }
}

extension View {
    func motion(_ duration: Double, value: some Equatable) -> some View { modifier(MotionModifier(duration: duration, value: value)) }
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    let duration: Double
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View { content.animation(reduceMotion ? nil : Motion.curve(duration), value: value) }
}

/// Нажатие: масштаб 1 → 0.946 → 1 за 0.22 с.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.946 : 1).motion(0.22, value: configuration.isPressed)
    }
}
