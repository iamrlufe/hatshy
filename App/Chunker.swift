/// Копит звук и режет его по паузам на куски не длиннее предела. Ничего не выбрасывает:
/// если брать только найденную детектором речь, теряется слово, сказанное сразу после нажатия кнопки.
nonisolated struct Chunker {
    let limit: Int
    /// Если задан, кусок этой длины отдаётся на ближайшей паузе, не дожидаясь предела.
    var softLimit = Int.max
    var pending: [Float] { buffer }
    private var buffer: [Float] = []
    private var start = 0
    private var pauses: [Int] = []

    init(limit: Int, softLimit: Int = .max) {
        self.limit = limit
        self.softLimit = softLimit
    }

    mutating func append(_ samples: [Float]) { buffer += samples }

    /// Место паузы в отсчётах от начала записи.
    mutating func addPause(at position: Int) { pauses.append(position) }

    /// shortcut: речь без пауз дольше предела режется посреди слова; если встретится, резать с нахлёстом.
    mutating func next(isFinal: Bool) -> [Float]? {
        let pause = pauses.last { $0 > start && $0 <= start + min(limit, buffer.count) }.map { $0 - start }
        let cut: Int
        if let pause, pause >= softLimit || buffer.count > limit { cut = pause }
        else if buffer.count > limit { cut = limit }
        else if isFinal, !buffer.isEmpty { cut = buffer.count }
        else { return nil }
        let chunk = Array(buffer[..<cut])
        buffer.removeFirst(cut)
        start += cut
        pauses.removeAll { $0 <= start }
        return chunk
    }
}
