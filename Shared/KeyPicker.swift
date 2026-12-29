import CoreGraphics

/// Решает, какую клавишу хотели нажать. В середине клавиши — всегда её саму, а у границы
/// учитывает, какая буква вероятнее в этом слове: на 11 колонках палец часто задевает соседнюю.
nonisolated struct KeyPicker {
    struct Target {
        let frame: CGRect
        /// Только у букв: служебные клавиши догадкам не поддаются.
        let letter: Character?
    }

    let targets: [Target]

    func pick(_ point: CGPoint, likely: [Character: Double]) -> Int? {
        guard let nearest = targets.indices.min(by: { gap(point, $0) < gap(point, $1) }) else { return nil }
        let frame = targets[nearest].frame
        guard targets[nearest].letter != nil, !likely.isEmpty,
              !frame.insetBy(dx: frame.width * 0.25, dy: frame.height * 0.25).contains(point) else { return nearest }
        let near = targets.indices.filter { targets[$0].letter != nil && gap(point, $0) <= 9 }
        return near.max { score(point, $0, likely) < score(point, $1, likely) } ?? nearest
    }

    /// Палец съехал при отпускании или его намеренно перевели на другую клавишу?
    func hasLeft(_ index: Int, _ point: CGPoint) -> Bool { gap(point, index) > 14 }

    /// Расстояние до края клавиши, внутри — ноль.
    private func gap(_ point: CGPoint, _ index: Int) -> CGFloat {
        let frame = targets[index].frame
        return hypot(max(frame.minX - point.x, point.x - frame.maxX, 0), max(frame.minY - point.y, point.y - frame.maxY, 0))
    }

    private func score(_ point: CGPoint, _ index: Int, _ likely: [Character: Double]) -> Double {
        let frame = targets[index].frame
        let x = (point.x - frame.midX) / 9, y = (point.y - frame.midY) / 11
        // Нижняя граница, чтобы незнакомое слово тоже можно было набрать.
        return -Double(x * x + y * y) / 2 + 0.7 * log(max(likely[targets[index].letter!] ?? 0, 0.004))
    }
}
