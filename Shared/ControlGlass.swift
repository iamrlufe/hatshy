import SwiftUI

/// В приложении и расширении одна политика контраста. Стекло только у органов управления.
private struct ControlGlass<S: Shape>: ViewModifier {
    let shape: S
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *), !reduceTransparency {
            content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            content
                .background(tint ?? Color(uiColor: .secondarySystemGroupedBackground), in: shape)
                .overlay {
                    shape.stroke(.primary.opacity(contrast == .increased ? 0.55 : 0.16), lineWidth: 1)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    func glass(_ shape: some Shape = .capsule, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(ControlGlass(shape: shape, tint: tint, interactive: interactive))
    }

    /// Соседние кнопки рендерятся вместе. У каждой своя область касания.
    @ViewBuilder func glassControls() -> some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: 6) { self }
        } else {
            self
        }
    }
}
