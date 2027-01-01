package kz.rlufe.hatshy

import kz.rlufe.hatshy.core.Phrase
import kz.rlufe.hatshy.core.TimedWord
import org.json.JSONArray
import java.io.File

/** Язык речи для лёгкой модели: сама она его не определяет. Остальным моделям он не нужен. Порт SpeechLanguage из App/LightRecognizer.swift. */
enum class SpeechLanguage(val code: String) {
    AUTO("auto"), KK("kk"), RU("ru"), EN("en");

    val title: String get() = when (this) {
        AUTO -> tr("Авто"); KK -> tr("Казахский"); RU -> tr("Русский"); EN -> tr("Английский")
    }

    /** Короткую казахскую речь определитель часто принимает за родственный язык, поэтому их вероятности складываем. */
    private val relatives: Set<String> get() = when (this) {
        AUTO -> emptySet()
        KK -> setOf("kk", "ky", "tt", "ba", "uz", "tk", "az", "tr", "mn", "tg")
        RU -> setOf("ru", "uk", "be")
        EN -> setOf("en")
    }

    companion object {
        var selected: SpeechLanguage
            get() = Prefs.string(Prefs.SPEECH)?.let { c -> values().firstOrNull { it.code == c } } ?: AUTO
            set(value) = Prefs.set(Prefs.SPEECH, value.code)

        /** [previous] — язык прошлого куска: говорящий чаще продолжает на нём. */
        fun likeliest(probabilities: Map<String, Float>, previous: SpeechLanguage?): SpeechLanguage {
            fun score(l: SpeechLanguage) = l.relatives.sumOf { (probabilities[it] ?: 0f).toDouble() } * (if (l == previous) 3 else 1)
            return listOf(KK, RU, EN).maxByOrNull { score(it) }!!
        }
    }
}

/** Лёгкая модель (tinyasr, Rust через JNI): одна на казахский, другая на русский и английский. Порт LightRecognizer.swift. */
class Light(private val directory: File, private val threads: Int) {
    companion object {
        init { System.loadLibrary("hatshylight") }
    }

    private var language = SpeechLanguage.AUTO
    private var previous: SpeechLanguage? = null
    private var kazakh = 0L
    private var russian = 0L
    private var detector = 0L
    private var languages: Array<String> = emptyArray()

    private external fun nativeLoad(asr: String, vad: String): Long
    private external fun nativeError(): String
    private external fun nativeFree(m: Long)
    private external fun nativeSetThreads(m: Long, n: Int)
    private external fun nativeTranscribe(m: Long, lang: String, pcm: FloatArray): String?
    private external fun nativeLoadDetector(path: String): Long
    private external fun nativeFreeDetector(m: Long)
    private external fun nativeDetectorThreads(m: Long, n: Int)
    private external fun nativeDetectorLanguages(m: Long): Array<String>
    private external fun nativeDetect(m: Long, pcm: FloatArray, rate: Int): FloatArray?

    @Synchronized fun release() {
        if (kazakh != 0L) nativeFree(kazakh); kazakh = 0
        if (russian != 0L) nativeFree(russian); russian = 0
        if (detector != 0L) nativeFreeDetector(detector); detector = 0
    }

    /** Начало новой записи. Грузит только то, что нужно выбранному языку. */
    @Synchronized fun begin(language: SpeechLanguage) {
        this.language = language
        previous = null
        if (language == SpeechLanguage.RU || language == SpeechLanguage.EN) { if (kazakh != 0L) nativeFree(kazakh); kazakh = 0 }
        if (language == SpeechLanguage.KK) { if (russian != 0L) nativeFree(russian); russian = 0 }
        if (language != SpeechLanguage.AUTO) { if (detector != 0L) nativeFreeDetector(detector); detector = 0 }
        if ((language == SpeechLanguage.AUTO || language == SpeechLanguage.KK) && kazakh == 0L) kazakh = load("kk-ky.tzf")
        if (language != SpeechLanguage.KK && russian == 0L) russian = load("en-ru-uk.tzf")
        if (language == SpeechLanguage.AUTO && detector == 0L) {
            detector = nativeLoadDetector(File(directory, "tinylid.bin").absolutePath)
            if (detector == 0L) throw TranscribeException(loadError("tinylid.bin"))
            nativeDetectorThreads(detector, threads)
            languages = nativeDetectorLanguages(detector)
        }
    }

    private fun loadError(name: String) = tr("Файл модели %s не открылся. Удали модель в настройках и скачай снова.", name)

    private fun load(name: String): Long {
        val m = nativeLoad(File(directory, name).absolutePath, File(directory, "silero_vad.onnx").absolutePath)
        if (m == 0L) throw TranscribeException(loadError(name))
        nativeSetThreads(m, threads)
        return m
    }

    /** [isFinal]: кусок больше не изменится, его язык запоминается для следующего. */
    @Synchronized fun decode(samples: FloatArray, isFinal: Boolean): Phrase {
        if (samples.isEmpty()) return Phrase()
        val spoken = if (language == SpeechLanguage.AUTO) detect(samples) else language
        val phrase = recognize(samples, spoken)
        if (isFinal && phrase.text.isNotEmpty()) previous = spoken
        return phrase
    }

    private fun detect(samples: FloatArray): SpeechLanguage {
        val values = nativeDetect(detector, samples, SAMPLE_RATE) ?: return previous ?: SpeechLanguage.RU
        val probabilities = HashMap<String, Float>()
        for ((i, v) in values.withIndex()) if (i < languages.size) probabilities[languages[i]] = v
        return SpeechLanguage.likeliest(probabilities, previous)
    }

    private fun recognize(samples: FloatArray, language: SpeechLanguage): Phrase {
        val model = if (language == SpeechLanguage.KK) kazakh else russian
        if (model == 0L) return Phrase()
        val json = nativeTranscribe(model, language.code, samples) ?: return Phrase()
        val array = JSONArray(json)
        val words = ArrayList<TimedWord>()
        for (i in 0 until array.length()) {
            val o = array.getJSONObject(i)
            words.add(TimedWord(o.getString("text"), o.optDouble("start", 0.0)))
        }
        return Phrase(clean(words.joinToString(" ") { it.text }), words)
    }

    /** Если фраза оборвана на паузе, модель ставит многоточие, а речь продолжается в следующем куске. */
    private fun clean(text: String): String {
        val t = text.split(Regex("\\s+")).filter { it.isNotEmpty() }.joinToString(" ")
        return if (t.endsWith("...")) t.dropLast(3) else t
    }
}
