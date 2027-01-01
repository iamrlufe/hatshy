import SwiftUI

/// Серые строки на месте текста, пока идёт расшифровка. Блик бежит слева направо.
/// Когда слова уже появляются по ходу записи, заглушка не нужна.
struct Skeleton: View {
    private static let widths: [Double] = [1, 0.93, 0.97, 0.58]
    @State private var phase = -0.6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        bars
            .overlay {
                if !reduceMotion {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, Color.primary.opacity(0.16), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.5).offset(x: g.size.width * phase)
                    }
                    .mask(bars)
                }
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.0 }
            }
            .accessibilityHidden(true)
    }

    private var bars: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.widths.indices, id: \.self) { i in
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 7).fill(Color.secondary.opacity(0.16)).frame(width: g.size.width * Self.widths[i])
                }
                .frame(height: 18)
            }
        }
    }
}

/// Знак над списком записей: прорисовывается по мере того, как тянешь вниз.
struct PullMark: View {
    /// От 0 до 1: 1, когда потянул достаточно и можно отпускать.
    let progress: Double

    var body: some View {
        LogoMark(progress: progress).frame(width: 34, height: 34)
            .scaleEffect(0.7 + 0.3 * progress).opacity(min(progress * 2, 1))
    }
}
