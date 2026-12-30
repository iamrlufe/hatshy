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

/// Галочка, которая рисуется сама за 0.29 с. При «Уменьшении движения» стоит готовой.
struct DrawnCheck: View {
    var size: CGFloat = 18
    @State private var progress = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Tick().trim(from: 0, to: reduceMotion ? 1 : progress)
            .stroke(style: StrokeStyle(lineWidth: size / 8, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .onAppear { withAnimation(Motion.curve(0.29)) { progress = 1 } }
            .accessibilityHidden(true)
    }

    private struct Tick: Shape {
        nonisolated func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + r.width * 0.14, y: r.minY + r.height * 0.54))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.40, y: r.minY + r.height * 0.78))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.86, y: r.minY + r.height * 0.24))
            return p
        }
    }
}

extension View {
    /// Легкий блик бежит по тексту, пока идёт расшифровка.
    func shimmer() -> some View { modifier(Shimmer()) }

    /// Поле коротко вздрагивает при ошибке: когда появляется и когда меняется `trigger`.
    func shake(on trigger: some Equatable) -> some View { modifier(Shake(trigger: trigger)) }
}

private struct Shimmer: ViewModifier {
    @State private var phase = -0.45
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion { content } else {
            content.overlay {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .primary, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.45).offset(x: g.size.width * phase)
                }
                .mask(content)
            }
            .onAppear { withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1.0 } }
        }
    }
}

private struct Shake<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    @State private var count = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.modifier(Wobble(count: count))
            .onAppear(perform: go).onChange(of: trigger, go)
    }

    private func go() {
        guard !reduceMotion else { return }
        count = 0
        // Не общая кривая: она почти вся в первых 0.1 с, и колебания сливаются. Нужна ровная.
        withAnimation(.linear(duration: 0.5)) { count = 1 }
    }

    /// Четыре колебания с затуханием, до 9 pt, за 0.5 с.
    private struct Wobble: GeometryEffect {
        var count: Double
        var animatableData: Double {
            get { count }
            set { count = newValue }
        }
        nonisolated func effectValue(size: CGSize) -> ProjectionTransform {
            ProjectionTransform(CGAffineTransform(translationX: 9 * (1 - count) * sin(count * 4 * 2 * .pi), y: 0))
        }
    }
}
