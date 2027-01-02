import SwiftUI

/// Занавес из слоёв с волнистым краем. Край идёт по диагонали из левого нижнего угла в правый верхний.
/// `progress` 0 — экран закрыт, 1 — открыт. Слои с большим `index` отстают, поэтому за краем тянется
/// разноцветный шлейф. Отставание считается внутри фигуры, чтобы SwiftUI плавно менял один `progress`.
struct Curtain: Shape {
    var progress: Double
    let index: Int
    let count: Int

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// Положение края на диагонали: от −0.4 (всё закрыто) до 1.45 (всё открыто).
    nonisolated static func front(progress: Double, index: Int, count: Int) -> Double {
        let lag = 0.07
        let span = 1 - lag * Double(max(count - 1, 0))
        let t = min(max((progress - lag * Double(index)) / span, 0), 1)
        return -0.4 + 1.85 * t
    }

    nonisolated func path(in r: CGRect) -> Path {
        let front = Self.front(progress: progress, index: index, count: count)
        let amplitude = 0.05
        // s идёт по диагонали от левого нижнего угла к правому верхнему, d поперёк неё.
        func point(_ s: Double, _ d: Double) -> CGPoint {
            CGPoint(x: r.minX + (s + d) * r.width, y: r.minY + (1 - (s - d)) * r.height)
        }
        var path = Path()
        let steps = 40
        for k in 0...steps {
            let d = -0.75 + 1.5 * Double(k) / Double(steps)
            let s = front + amplitude * sin(d * 2 * .pi * 1.6 + Double(index) * 0.8)
            if k == 0 { path.move(to: point(s, d)) } else { path.addLine(to: point(s, d)) }
        }
        path.addLine(to: point(3, 0.75))
        path.addLine(to: point(3, -0.75))
        path.closeSubpath()
        return path
    }
}

/// Заставка и переход волнами. Занавес закрывает экран, знак рисуется, название открывается по буквам,
/// потом края уходят вверх вправо и открывают приложение.
struct LaunchSplash: View {
    enum Mode: Equatable {
        /// Самый первый запуск: полная анимация, около шести секунд.
        case first
        /// Следующие запуски: знак уже на месте, только короткий проход волн, касания не задерживаются.
        case repeated
        /// Переход между экранами: волны закрывают экран, под ними сменяется содержимое, волны открывают.
        case wipe
    }

    let mode: Mode
    let onCovered: () -> Void
    let onFinish: () -> Void

    @State private var open: Double
    @State private var draw: Double
    @State private var name: Double
    @State private var exit = 0.0
    @State private var fade = 0.0
    @State private var logoFade = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(mode: Mode, onCovered: @escaping () -> Void = {}, onFinish: @escaping () -> Void) {
        self.mode = mode
        self.onCovered = onCovered
        self.onFinish = onFinish
        _open = State(initialValue: mode == .wipe ? 1 : 0)
        _draw = State(initialValue: mode == .repeated ? 1 : 0)
        _name = State(initialValue: mode == .repeated ? 1 : 0)
    }

    /// Сверху вниз: фон заставки, потом слои шлейфа. Цвета из значка: синий, голубой и оранжевый.
    static let colors: [Color] = [
        Color(red: 0.07, green: 0.22, blue: 0.50), Color(red: 0.12, green: 0.34, blue: 0.71), Color(red: 0.31, green: 0.54, blue: 0.88),
        Color(red: 0.61, green: 0.76, blue: 0.95), Color(red: 1, green: 0.70, blue: 0.42), Color(red: 1, green: 0.54, blue: 0.12),
    ]

    /// Название на языке интерфейса: по-английски Hatshy.
    nonisolated static func word(_ language: AppLanguage) -> String { language == .en ? "Hatshy" : "Хатшы" }

    /// Прозрачность буквы, когда название открыто на `progress` от 0 до 1: буквы проявляются одна за другой.
    nonisolated static func letterOpacity(_ progress: Double, index: Int, count: Int) -> Double {
        min(max(progress * Double(count) - Double(index), 0), 1)
    }

    var body: some View {
        ZStack {
            ForEach((0..<Self.colors.count).reversed(), id: \.self) { i in
                Curtain(progress: open, index: i, count: Self.colors.count).fill(Self.colors[i])
            }
            if mode != .wipe { logo }
        }
        .ignoresSafeArea()
        .opacity(1 - fade)
        .allowsHitTesting(mode != .repeated)
        .accessibilityHidden(true)
        .task { await run() }
    }

    private var logo: some View {
        GeometryReader { g in
            let letters = Array(Self.word(Interface.shared.language))
            HStack(spacing: 14) {
                LogoMark(progress: draw, base: .white).frame(width: 84, height: 84)
                HStack(spacing: 0) {
                    ForEach(letters.indices, id: \.self) { i in
                        Text(String(letters[i])).opacity(Self.letterOpacity(name, index: i, count: letters.count))
                    }
                }
                .font(.system(size: 46, weight: .bold, design: .rounded)).foregroundStyle(.white)
            }
            // Пока названия нет, знак стоит по центру; название его сдвигает влево.
            .offset(x: (1 - name) * 64)
            // Знак уезжает ровно туда, где на главном экране стоит его маленький двойник (отступ 20, строка шапки 48),
            // и только там гаснет, открывая настоящий.
            .scaleEffect(0.5 + 0.5 * (1 - exit))
            .opacity(1 - logoFade)
            .position(x: g.size.width / 2 + exit * (82 - g.size.width / 2),
                      y: g.size.height / 2 + exit * (g.safeAreaInsets.top + 32 - g.size.height / 2))
        }
    }

    private func run() async {
        switch mode {
        case .first:
            if reduceMotion { draw = 1; name = 1; await fadeOut(after: 0.6); return }
            try? await Task.sleep(for: .milliseconds(500))
            withAnimation(Motion.curve(0.9)) { draw = 1 }
            try? await Task.sleep(for: .milliseconds(1000))
            withAnimation(.easeOut(duration: 0.7)) { name = 1 }
            try? await Task.sleep(for: .milliseconds(1600))
            await sweep(1.8)
        case .repeated:
            if reduceMotion { await fadeOut(after: 0.1); return }
            try? await Task.sleep(for: .milliseconds(450))
            await sweep(1.2)
        case .wipe:
            if reduceMotion { onCovered(); onFinish(); return }
            withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 0.9)) { open = 0 }
            try? await Task.sleep(for: .milliseconds(950))
            onCovered()
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 1.1)) { open = 1 }
            try? await Task.sleep(for: .milliseconds(1150))
            onFinish()
        }
    }

    private func sweep(_ duration: Double) async {
        withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: duration)) { open = 1; exit = 1 }
        withAnimation(.easeIn(duration: duration * 0.25).delay(duration * 0.75)) { logoFade = 1 }
        try? await Task.sleep(for: .seconds(duration + 0.1))
        onFinish()
    }

    /// При «Уменьшении движения» ничего не едет: экран держится и просто гаснет.
    private func fadeOut(after hold: Double) async {
        try? await Task.sleep(for: .seconds(hold))
        withAnimation(.easeOut(duration: 0.25)) { fade = 1 }
        try? await Task.sleep(for: .milliseconds(300))
        onFinish()
    }
}

/// Шапка первого запуска: слои с волнистым нижним краем. Тёмно-синий сверху, под ним тянутся полосы
/// светлее и оранжевая. Так же выглядит Android после заставки.
struct WaveHeader: View {
    var body: some View {
        ZStack {
            ForEach(0..<LaunchSplash.colors.count, id: \.self) { j in
                WaveBand(extent: 1 - 0.07 * Double(j), phase: Double(j) * 0.9).fill(LaunchSplash.colors[LaunchSplash.colors.count - 1 - j])
            }
        }
        .accessibilityHidden(true)
    }
}

/// Заливка сверху до волнистой линии на доле `extent` высоты.
struct WaveBand: Shape {
    let extent: Double
    let phase: Double

    nonisolated func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        let steps = 40
        for k in 0...steps {
            let t = Double(k) / Double(steps)
            let y = r.minY + r.height * (extent - 0.05) + r.height * 0.05 * sin(t * 2 * .pi * 1.3 + phase)
            path.addLine(to: CGPoint(x: r.minX + t * r.width, y: y))
        }
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.closeSubpath()
        return path
    }
}

/// Верхний край белой панели: заливка снизу до волнистой линии.
struct WaveEdge: Shape {
    nonisolated func path(in r: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: r.minX, y: r.maxY))
        let steps = 40
        for k in 0...steps {
            let t = Double(k) / Double(steps)
            path.addLine(to: CGPoint(x: r.minX + t * r.width, y: r.minY + r.height * (0.5 + 0.4 * sin(t * 2 * .pi * 1.3 + 2))))
        }
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        path.closeSubpath()
        return path
    }
}
