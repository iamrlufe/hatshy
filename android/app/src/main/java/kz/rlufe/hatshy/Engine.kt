package kz.rlufe.hatshy

import android.content.Context
import com.k2fsa.sherpa.onnx.*
import kz.rlufe.hatshy.core.Chunker
import kz.rlufe.hatshy.core.Phrase
import kz.rlufe.hatshy.core.StableText
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

const val SAMPLE_RATE = 16_000

class TranscribeException(message: String) : Exception(message)

/**
 * Распознавание: GigaAM (transducer) и Silero VAD через sherpa-onnx. Порт App/Transcriber.swift.
 * Клавиатура живёт в процессе приложения, поэтому модель в памяти одна на обоих.
 */
class Engine private constructor(private val context: Context) {
    companion object {
        /** Модель принимает до 30 с. */
        private const val MAX_CHUNK = 28 * SAMPLE_RATE
        /** Кусок этой длины отдаётся на ближайшей паузе. */
        private const val SHORT_CHUNK = 8 * SAMPLE_RATE
        @Volatile private var instance: Engine? = null
        fun get(context: Context): Engine = instance ?: synchronized(this) { instance ?: Engine(context.applicationContext).also { instance = it } }
    }

    private var recognizer: OfflineRecognizer? = null
    private var light: Light? = null
    private var loadedKind: ModelKind? = null
    private val lock = Any()

    @Synchronized fun unload() {
        recognizer?.release()
        recognizer = null
        light?.release()
        light = null
        loadedKind = null
    }

    private val isLight: Boolean get() = ModelKind.selected == ModelKind.LIGHT

    /** Лёгкая модель: свой движок, язык берётся из настроек на каждую запись. */
    @Synchronized private fun loadLight(): Light {
        val kind = ModelKind.LIGHT
        if (loadedKind != kind) unload()
        if (!kind.isInstalled(context)) throw TranscribeException(tr("Сначала скачай модель."))
        val engine = light ?: Light(kind.dir(context), 2).also { light = it }
        loadedKind = kind
        try { engine.begin(SpeechLanguage.selected) } catch (e: TranscribeException) { throw e } catch (e: Throwable) {
            throw TranscribeException(tr("Модель не открылась. Удали её в настройках и скачай заново."))
        }
        return engine
    }

    @Synchronized private fun load(): OfflineRecognizer {
        val kind = ModelKind.selected
        if (loadedKind != kind) unload() // Две модели сразу в память могут не поместиться.
        recognizer?.let { return it }
        if (!kind.isInstalled(context)) throw TranscribeException(tr("Сначала скачай модель."))
        fun path(name: String) = File(kind.dir(context), name).absolutePath
        val config = OfflineRecognizerConfig(
            featConfig = FeatureConfig(sampleRate = SAMPLE_RATE, featureDim = 80),
            modelConfig = OfflineModelConfig(
                transducer = OfflineTransducerModelConfig(path("encoder.int8.onnx"), path("decoder.onnx"), path("joiner.onnx")),
                tokens = path("tokens.txt"), numThreads = threads(), modelType = "nemo_transducer"))
        return try {
            OfflineRecognizer(null, config).also { recognizer = it; loadedKind = kind }
        } catch (e: Throwable) {
            throw TranscribeException(tr("Модель не открылась. Удали её в настройках и скачай заново."))
        }
    }

    private fun threads() = Runtime.getRuntime().availableProcessors().coerceIn(2, 4)

    private fun makeVad(): Vad {
        val model = File(context.filesDir, "silero_vad.onnx")
        if (!model.exists() || model.length() == 0L) {
            context.assets.open("silero_vad.onnx").use { i -> model.outputStream().use { i.copyTo(it) } }
        }
        val config = VadModelConfig(
            sileroVadModelConfig = SileroVadModelConfig(model = model.absolutePath, minSilenceDuration = 0.2f, minSpeechDuration = 0.25f,
                maxSpeechDuration = 20f),
            sampleRate = SAMPLE_RATE, numThreads = 1)
        return try { Vad(null, config) } catch (e: Throwable) { throw TranscribeException(tr("Не удалось определить паузы в речи.")) }
    }

    @Synchronized private fun decode(samples: FloatArray, isFinal: Boolean = true): Phrase {
        if (isLight) {
            return try { light!!.decode(samples, isFinal) } catch (e: Throwable) { throw TranscribeException(tr("Не удалось распознать речь.")) }
        }
        val r = load()
        val stream = r.createStream()
        try {
            stream.acceptWaveform(samples, SAMPLE_RATE)
            r.decode(stream)
            val result = r.getResult(stream)
            return Phrase.from(result.text.trim(), result.tokens.toList(), result.timestamps.toList())
        } catch (e: Throwable) {
            throw TranscribeException(tr("Не удалось распознать речь."))
        } finally {
            stream.release()
        }
    }

    private fun feedVad(vad: Vad, chunker: Chunker, samples: FloatArray, speech: (() -> Unit)? = null) {
        chunker.append(samples)
        var i = 0
        while (i < samples.size) {
            vad.acceptWaveform(samples.copyOfRange(i, minOf(i + 512, samples.size)))
            if (speech != null && vad.isSpeechDetected()) speech()
            i += 512
        }
    }

    private fun drainPauses(vad: Vad, chunker: Chunker) {
        while (!vad.empty()) {
            val s = vad.front()
            chunker.addPause(s.start.toInt() + s.samples.size + SAMPLE_RATE / 10)
            vad.pop()
        }
    }

    /** Результат работы: текст с временем слов. */
    class Result(val phrase: Phrase, val seconds: Double)

    /**
     * Режет файл по паузам и отдаёт текст кусок за куском.
     * [onChunk] получает кусок и долю готового от 0 до 1 (вызывается не из главного потока).
     */
    fun transcribeFile(source: AudioDecoder.Source, cancelled: () -> Boolean = { false }, onChunk: (Phrase, Double) -> Unit): Result {
        val vad = makeVad()
        try {
            if (isLight) loadLight() else load()
            // Лёгкая модель понимает один язык за раз: на смешанной речи в «Авто» куски короче.
            val chunker = Chunker(MAX_CHUNK, if (isLight && SpeechLanguage.selected == SpeechLanguage.AUTO) SHORT_CHUNK else Int.MAX_VALUE)
            val words = ArrayList<kz.rlufe.hatshy.core.TimedWord>()
            val text = StringBuilder()
            var position = 0
            var fed = 0
            fun flush(final: Boolean) {
                drainPauses(vad, chunker)
                while (true) {
                    val chunk = chunker.next(final) ?: break
                    val phrase = decode(chunk)
                    words += phrase.shifted(position.toDouble() / SAMPLE_RATE)
                    if (phrase.text.isNotEmpty()) { if (text.isNotEmpty()) text.append(' '); text.append(phrase.text) }
                    position += chunk.size
                    onChunk(phrase, if (source.seconds > 0) minOf(1.0, position.toDouble() / SAMPLE_RATE / source.seconds) else 0.0)
                }
            }
            source.read { samples ->
                if (cancelled()) return@read false
                fed += samples.size
                feedVad(vad, chunker, samples)
                flush(false)
                true
            }
            vad.flush()
            flush(true)
            return Result(Phrase(text.toString(), words), fed.toDouble() / SAMPLE_RATE)
        } finally {
            vad.release()
        }
    }

    /** Расшифровка на ходу. Звук подаётся из потока микрофона через [feed], результат отдаёт [finish]. */
    inner class Live(private val onUpdate: (stable: String, full: String) -> Unit) {
        private val queue = LinkedBlockingQueue<FloatArray>()
        private val done = FloatArray(0)
        @Volatile private var finished = false
        @Volatile private var failure: Throwable? = null
        @Volatile private var result: Phrase? = null
        private val thread = Thread { run() }

        fun start() { thread.start() }
        fun feed(samples: FloatArray) { if (failure == null) queue.put(samples) }

        /** Заканчивает запись и ждёт последние слова. */
        fun finish(): Phrase {
            finished = true
            queue.put(done)
            thread.join()
            failure?.let { throw it }
            return result ?: Phrase()
        }

        private fun run() {
            try {
                val vad = makeVad()
                try { loop(vad) } finally { vad.release() }
            } catch (e: Throwable) {
                failure = e
            }
        }

        private fun loop(vad: Vad) {
            if (isLight) loadLight() else load()
            // Короткие куски держат каждую повторную расшифровку дешёвой.
            val chunker = Chunker(MAX_CHUNK, SHORT_CHUNK)
            val committed = ArrayList<String>()
            val words = ArrayList<kz.rlufe.hatshy.core.TimedWord>()
            val agreement = StableText()
            var position = 0
            var hasNewSpeech = false
            var nextPartial = 0L
            fun joined(tail: String) = (committed + listOf(tail)).filter { it.isNotEmpty() }.joinToString(" ")
            while (true) {
                val first = queue.poll(60, TimeUnit.MILLISECONDS)
                val batch = ArrayList<FloatArray>()
                first?.let { batch.add(it) }
                while (true) batch.add(queue.poll() ?: break)
                for (samples in batch) {
                    if (samples.isEmpty()) continue
                    feedVad(vad, chunker, samples) { hasNewSpeech = true }
                }
                val isFinished = finished && queue.isEmpty()
                if (isFinished) vad.flush()
                drainPauses(vad, chunker)
                while (true) {
                    val chunk = chunker.next(isFinished) ?: break
                    val phrase = decode(chunk)
                    committed.add(phrase.text)
                    words += phrase.shifted(position.toDouble() / SAMPLE_RATE)
                    position += chunk.size
                    agreement.reset()
                    onUpdate(joined(""), joined(""))
                }
                if (isFinished) { result = Phrase(joined(""), words); return }
                val now = System.nanoTime()
                if (hasNewSpeech && now >= nextPartial) {
                    hasNewSpeech = false
                    val text = decode(chunker.pending, false).text
                    onUpdate(joined(agreement.update(text)), joined(text))
                    nextPartial = System.nanoTime() + 400_000_000L
                }
            }
        }
    }
}
