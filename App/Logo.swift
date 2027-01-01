import SwiftUI

/// Знак «Хатшы»: волна речи и две строки, как на значке приложения. Рисуется по частям от 0 до 1:
/// сначала волна, потом строки. Нужен для заставки и для жеста «потянуть вниз».
struct LogoMark: View {
    var progress = 1.0
    /// Цвет начала волны: на светлом фоне тёмный, на тёмном светлый. Конец волны и строки оранжевые.
    var base: Color = .primary

    var body: some View {
        GeometryReader { g in
            let line = g.size.width * 11 / 160
            let style = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
            ZStack {
                LogoWave().trim(from: 0, to: Self.wave(progress))
                    .stroke(LinearGradient(colors: [base, .flame], startPoint: .leading, endPoint: .trailing), style: style)
                LogoLines().trim(from: 0, to: Self.lines(progress))
                    .stroke(Color.flame, style: style)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Волна рисуется в первые 60 % прогресса.
    nonisolated static func wave(_ progress: Double) -> Double { min(max(progress / 0.6, 0), 1) }
    /// Строки рисуются с 50 % до конца.
    nonisolated static func lines(_ progress: Double) -> Double { min(max((progress - 0.5) / 0.5, 0), 1) }
}

/// Линии знака лежат в квадрате 160 × 160, как в Design/icon.svg.
private struct LogoWave: Shape {
    nonisolated func path(in r: CGRect) -> Path {
        let k = r.width / 160
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x * k, y: r.minY + y * k) }
        var path = Path()
        path.move(to: p(26, 64))
        path.addCurve(to: p(39, 36), control1: p(34, 64), control2: p(31, 36))
        path.addCurve(to: p(55, 90), control1: p(48, 36), control2: p(46, 90))
        path.addCurve(to: p(70, 46), control1: p(64, 90), control2: p(62, 46))
        path.addCurve(to: p(87, 64), control1: p(78, 46), control2: p(76, 64))
        path.addLine(to: p(134, 64))
        return path
    }
}

private struct LogoLines: Shape {
    nonisolated func path(in r: CGRect) -> Path {
        let k = r.width / 160
        var path = Path()
        path.move(to: CGPoint(x: r.minX + 26 * k, y: r.minY + 113 * k))
        path.addLine(to: CGPoint(x: r.minX + 134 * k, y: r.minY + 113 * k))
        path.move(to: CGPoint(x: r.minX + 26 * k, y: r.minY + 133 * k))
        path.addLine(to: CGPoint(x: r.minX + 86 * k, y: r.minY + 133 * k))
        return path
    }
}
