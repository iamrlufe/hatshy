package kz.rlufe.hatshy

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import com.k2fsa.sherpa.onnx.*
import java.io.ByteArrayOutputStream
import java.io.File

/**
 * Запись с микрофона и распознавание целиком после остановки (живого текста пока нет).
 * Пакет com.k2fsa.sherpa.onnx: Kotlin-файлы из k2-fsa/sherpa-onnx (kotlin-api) и jniLibs из релиза для Android, см. README.
 * Конфигурация повторяет App/Transcriber.swift: transducer nemo_transducer, 80 признаков, 16 кГц.
 */
class Recognizer(private val context: Context) {
    private val rate = 16000
    private var rec: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var recording = false
    private val pcm = ByteArrayOutputStream()
    private var engine: OfflineRecognizer? = null

    private fun engine(): OfflineRecognizer = engine ?: run {
        val d = ModelStore.dir(context)
        fun p(n: String) = File(d, n).absolutePath
        val config = OfflineRecognizerConfig(
            featConfig = FeatureConfig(sampleRate = rate, featureDim = 80),
            modelConfig = OfflineModelConfig(
                transducer = OfflineTransducerModelConfig(p("encoder.int8.onnx"), p("decoder.onnx"), p("joiner.onnx")),
                tokens = p("tokens.txt"), numThreads = 4, modelType = "nemo_transducer"))
        OfflineRecognizer(null, config).also { engine = it }
    }

    /** Нужно разрешение RECORD_AUDIO. */
    @SuppressLint("MissingPermission")
    fun start() {
        val size = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT) * 2
        val r = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)
        pcm.reset(); rec = r; recording = true; r.startRecording()
        thread = Thread {
            val buf = ByteArray(size)
            while (recording) { val n = r.read(buf, 0, buf.size); if (n > 0) synchronized(pcm) { pcm.write(buf, 0, n) } }
        }.also { it.start() }
    }

    /** Останавливает запись и отдаёт текст. Вызывать не из главного потока. */
    fun stop(): String {
        recording = false; thread?.join(); rec?.stop(); rec?.release(); rec = null
        val bytes = synchronized(pcm) { pcm.toByteArray() }
        val samples = FloatArray(bytes.size / 2) { i -> ((bytes[2 * i + 1].toInt() shl 8) or (bytes[2 * i].toInt() and 0xff)).toShort() / 32768f }
        if (samples.isEmpty()) return ""
        val e = engine(); val s = e.createStream()
        s.acceptWaveform(samples, rate); e.decode(s)
        val text = e.getResult(s).text; s.release()
        return text.trim()
    }
}
