package kz.rlufe.hatshy

import android.content.Context
import java.io.File
import java.net.URL
import java.security.MessageDigest

/** Модель 4 бита: те же файлы и хэши, что в App/ModelStore.swift (ревизия закреплена). */
object ModelStore {
    private const val REVISION = "6cfedca231c21dc475c9aaa9c9fc7f7a4225dbfa"
    private const val BASE = "https://huggingface.co/iamrlufe/GigaAM-Multilingual-v2-sherpa-onnx/resolve/$REVISION/4bit/"
    val files = listOf(
        "encoder.int8.onnx" to "5a8b89cf463ebafe9738ae9dbc238f80418ee36b9e47264e67ba8fb0ce634732",
        "decoder.onnx" to "b8485b15e2fa8b77b7d025549ca2a800bc7feacf4fb6dcc364ada2aa34e95a83",
        "joiner.onnx" to "1f395c76684655825f62a5f0e08d1edb1c6066333b0f64b730958f3b682506fc",
        "tokens.txt" to "0d6873073f5ba056dcd2ecd57654f27ff84c2474c7b399b6d39a9dfecdf533f1",
    )

    fun dir(context: Context) = File(context.filesDir, "Model")
    fun isInstalled(context: Context) = files.all { File(dir(context), it.first).exists() }

    private fun sha256(f: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().use { s -> val b = ByteArray(1 shl 16); while (true) { val n = s.read(b); if (n < 0) break; md.update(b, 0, n) } }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    /** Блокирующая загрузка, вызывать не из главного потока. Файл кладётся на место только после проверки хэша. */
    fun download(context: Context, progress: (Int, Int) -> Unit = { _, _ -> }) {
        val d = dir(context).apply { mkdirs() }
        files.forEachIndexed { i, (name, hash) ->
            progress(i, files.size)
            val target = File(d, name)
            if (target.exists()) return@forEachIndexed
            val tmp = File(d, "$name.part")
            URL(BASE + name).openStream().use { inp -> tmp.outputStream().use { inp.copyTo(it) } }
            check(sha256(tmp) == hash) { "Хэш $name не совпал" }
            tmp.renameTo(target)
        }
        progress(files.size, files.size)
    }
}
