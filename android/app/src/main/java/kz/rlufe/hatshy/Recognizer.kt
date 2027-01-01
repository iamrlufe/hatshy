package kz.rlufe.hatshy

/** Распознавание речи. Реализация на sherpa-onnx (GigaAM, transducer) ещё не написана. */
interface Recognizer {
    fun start()
    /** Останавливает запись и отдаёт текст. */
    fun stop(): String
}
