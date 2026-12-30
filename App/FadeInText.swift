import SwiftUI

/// Метка на словах, которые только что появились: рисовальщик показывает их с прозрачностью `progress`.
private struct Fresh: TextAttribute {}

private struct FadeIn: TextRenderer {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for run in layout.flatMap({ $0 }) {
            var context = context
            if run[Fresh.self] != nil { context.opacity = progress }
            context.draw(run)
        }
    }
}

/// Текст, у которого новые слова в конце мягко проявляются. Слова, что уже были на экране, не мигают,
/// даже если распознавание поправило их.
struct FadeInText: View {
    let text: String
    @State private var shown = 0
    @State private var progress = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content.textRenderer(FadeIn(progress: progress))
            .onChange(of: text) { old, new in
                guard !reduceMotion else { shown = new.split(separator: " ").count; return }
                // Проявляются только слова сверх уже показанных: исправленные раньше просто заменяются.
                shown = min(shown, old.split(separator: " ").count)
                progress = 0
                withAnimation(.easeOut(duration: 0.25)) { progress = 1 }
                // После анимации метка снимается, и слова считаются показанными.
                Task { try? await Task.sleep(for: .milliseconds(260)); shown = new.split(separator: " ").count }
            }
    }

    /// Слова до `shown` — обычный текст, остальные несут метку `Fresh`.
    private var content: Text {
        let words = text.split(separator: " ")
        let split = reduceMotion ? words.count : min(shown, words.count)
        let old = words[..<split].joined(separator: " ")
        let new = words[split...].joined(separator: " ")
        let gap = old.isEmpty || new.isEmpty ? "" : " "
        return Text("\(old)\(gap)\(Text(new).customAttribute(Fresh()))")
    }
}
