package kz.rlufe.hatshy

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import java.nio.ByteOrder

/** Читает любой понятный системе звуковой файл порциями: 16 кГц, моно, Float. */
object AudioDecoder {
    class Source(val seconds: Double, val read: (consumer: (FloatArray) -> Boolean) -> Unit)

    fun open(context: Context, uri: Uri): Source {
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(context, uri, null)
        } catch (e: Exception) {
            extractor.release()
            throw TranscribeException(tr("Не удалось открыть файл."))
        }
        val track = (0 until extractor.trackCount).firstOrNull {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: run { extractor.release(); throw TranscribeException(tr("Не удалось открыть файл.")) }
        val format = extractor.getTrackFormat(track)
        val seconds = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) / 1_000_000.0 else 0.0
        return Source(seconds) { consumer -> try { decode(extractor, track, format, consumer) } finally { extractor.release() } }
    }

    private fun decode(extractor: MediaExtractor, track: Int, inputFormat: MediaFormat, consumer: (FloatArray) -> Boolean) {
        extractor.selectTrack(track)
        val codec = MediaCodec.createDecoderByType(inputFormat.getString(MediaFormat.KEY_MIME)!!)
        codec.configure(inputFormat, null, null, 0)
        codec.start()
        val info = MediaCodec.BufferInfo()
        var rate = inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        var inputDone = false
        var outputDone = false
        // Линейная передискретизация с переносом дробной позиции между порциями.
        var phase = 0.0
        var last = 0f
        try {
            while (!outputDone) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = extractor.readSampleData(buf, 0)
                        if (n < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(i, 0, n, extractor.sampleTime, 0); extractor.advance() }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                when {
                    o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val f = codec.outputFormat
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    }
                    o >= 0 -> {
                        val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                        buf.position(info.offset).limit(info.offset + info.size)
                        val shorts = buf.asShortBuffer()
                        val frames = shorts.remaining() / channels
                        val mono = FloatArray(frames)
                        for (f in 0 until frames) {
                            var sum = 0f
                            for (c in 0 until channels) sum += shorts.get(f * channels + c) / 32768f
                            mono[f] = sum / channels
                        }
                        val out = resample(mono, rate, phase, last).also { phase = it.phase; last = it.last }
                        codec.releaseOutputBuffer(o, false)
                        if (out.samples.isNotEmpty() && !consumer(out.samples)) return
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            }
        } finally {
            codec.stop()
            codec.release()
        }
    }

    private class Resampled(val samples: FloatArray, val phase: Double, val last: Float)

    private fun resample(input: FloatArray, rate: Int, phase: Double, last: Float): Resampled {
        if (input.isEmpty()) return Resampled(input, phase, last)
        if (rate == SAMPLE_RATE) return Resampled(input, 0.0, input.last())
        val step = rate.toDouble() / SAMPLE_RATE
        val out = ArrayList<Float>((input.size / step).toInt() + 1)
        var pos = phase // позиция в отсчётах входа; -1 — последний отсчёт прошлой порции
        while (pos < input.size - 1) {
            val i = Math.floor(pos).toInt()
            val frac = (pos - i).toFloat()
            val a = if (i < 0) last else input[i]
            val b = input[i + 1]
            out.add(a + (b - a) * frac)
            pos += step
        }
        return Resampled(out.toFloatArray(), pos - input.size, input.last())
    }
}
