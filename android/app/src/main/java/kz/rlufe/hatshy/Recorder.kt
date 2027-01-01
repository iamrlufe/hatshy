package kz.rlufe.hatshy

import android.annotation.SuppressLint
import android.content.Context
import android.media.*
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import kotlin.math.log10

/**
 * Микрофон. Звук пишется на диск сразу (страховка: если система закроет приложение, запись останется)
 * и отдаётся на распознавание по мере поступления. Порт App/Microphone.swift без режима «наготове»:
 * Android разрешает писать из клавиатуры и из фона, поэтому ожидание не нужно.
 */
class Recorder(private val file: File, private val sink: (FloatArray) -> Unit) {
    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    /** Громкость последних мгновений от 0 до 1, для волны на экране. */
    @Volatile var level = 0f
        private set

    /** Нужно разрешение RECORD_AUDIO. Бросает [TranscribeException], если микрофон не открылся. */
    @SuppressLint("MissingPermission")
    fun start() {
        val size = maxOf(AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT), SAMPLE_RATE / 5 * 2) * 2
        val r = try {
            AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)
        } catch (e: Exception) { throw TranscribeException(tr("Микрофон занят другим приложением.")) }
        if (r.state != AudioRecord.STATE_INITIALIZED) { r.release(); throw TranscribeException(tr("Микрофон занят другим приложением.")) }
        file.parentFile?.mkdirs()
        val out = FileOutputStream(file)
        record = r
        running = true
        try { r.startRecording() } catch (e: Exception) { running = false; r.release(); out.close(); throw TranscribeException(tr("Микрофон занят другим приложением.")) }
        thread = Thread {
            val buf = ShortArray(size / 4)
            val bytes = ByteArray(buf.size * 2)
            while (running) {
                val n = r.read(buf, 0, buf.size)
                if (n <= 0) continue
                val floats = FloatArray(n)
                var power = 0f
                for (i in 0 until n) {
                    val s = buf[i]
                    floats[i] = s / 32768f
                    power += floats[i] * floats[i]
                    bytes[2 * i] = (s.toInt() and 0xff).toByte()
                    bytes[2 * i + 1] = (s.toInt() shr 8).toByte()
                }
                // Тихая комната около −50 дБ, громкая речь около −10.
                level = ((10 * log10(maxOf(power / n, 1e-9f)) + 50) / 40).coerceIn(0f, 1f)
                try { out.write(bytes, 0, n * 2) } catch (_: Exception) {}
                sink(floats)
            }
            try { out.close() } catch (_: Exception) {}
        }.also { it.start() }
    }

    /** Останавливает запись; файл PCM (16 бит, 16 кГц, моно) готов. */
    fun stop() {
        running = false
        thread?.join()
        record?.let { try { it.stop() } catch (_: Exception) {}; it.release() }
        record = null
        level = 0f
    }

    companion object {
        fun recordingsDir(context: Context) = File(context.filesDir, "Recordings")
        fun pcmFiles(context: Context) = (recordingsDir(context).listFiles() ?: emptyArray()).filter { it.extension == "pcm" }.sortedBy { it.name }

        /** Читает PCM-файл целиком как отсчёты Float. */
        fun readPcm(file: File): FloatArray {
            val bytes = file.readBytes()
            val bb = ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            return FloatArray(bb.remaining()) { bb.get(it) / 32768f }
        }

        /** Сжимает PCM в AAC (m4a, 32 кбит/с, как в iOS-версии). */
        fun compress(pcm: File, target: File) {
            val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, SAMPLE_RATE, 1).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 32_000)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
            }
            val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val muxer = MediaMuxer(target.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            var track = -1
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var timeUs = 0L
            val chunk = ByteArray(8192)
            try {
                pcm.inputStream().use { input ->
                    while (!outputDone) {
                        if (!inputDone) {
                            val i = codec.dequeueInputBuffer(10_000)
                            if (i >= 0) {
                                val buf = codec.getInputBuffer(i)!!
                                buf.clear()
                                val n = input.read(chunk, 0, minOf(chunk.size, buf.capacity()))
                                if (n <= 0) { codec.queueInputBuffer(i, 0, 0, timeUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                                else {
                                    buf.put(chunk, 0, n)
                                    codec.queueInputBuffer(i, 0, n, timeUs, 0)
                                    timeUs += n / 2 * 1_000_000L / SAMPLE_RATE
                                }
                            }
                        }
                        val o = codec.dequeueOutputBuffer(info, 10_000)
                        when {
                            o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> track = muxer.addTrack(codec.outputFormat).also { muxer.start() }
                            o >= 0 -> {
                                val buf = codec.getOutputBuffer(o)!!
                                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                                if (info.size > 0 && track >= 0) { buf.position(info.offset).limit(info.offset + info.size); muxer.writeSampleData(track, buf, info) }
                                codec.releaseOutputBuffer(o, false)
                                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                            }
                        }
                    }
                }
            } finally {
                try { codec.stop() } catch (_: Exception) {}
                codec.release()
                try { if (track >= 0) muxer.stop() } catch (_: Exception) {}
                muxer.release()
            }
        }
    }
}
