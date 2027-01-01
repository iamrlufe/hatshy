package kz.rlufe.hatshy

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** В отчёт «Сообщить о проблеме» из журнала попадают только числа, время и названия классов. */
class SupportTest {
    private fun line(tag: String, message: String) = "01-01 18:20:58.723  1175  1420 D $tag: $message"

    @Test fun keepsTimingLines() {
        assertEquals("01-01 18:20:58.723 partial audio=1.5s took=40ms queue=0", Support.safeLine(line("HatshyLive", "partial audio=1.5s took=40ms queue=0")))
        assertEquals("01-01 18:20:58.723 model ready after 900ms, queue=2", Support.safeLine(line("HatshyLive", "model ready after 900ms, queue=2")))
        assertEquals("01-01 18:20:58.723 live failed", Support.safeLine(line("HatshyLive", "live failed")))
    }

    @Test fun dropsFreeText() {
        assertNull(Support.safeLine(line("HatshyLive", "SECRET_TEXT привет мир")))
        assertNull(Support.safeLine(line("AndroidRuntime", "пароль 12345")))
        assertNull(Support.safeLine("--------- beginning of main"))
    }

    @Test fun exceptionKeepsClassOnly() {
        assertEquals("01-01 18:20:58.723 java.lang.IllegalStateException",
            Support.safeLine(line("HatshyLive", "java.lang.IllegalStateException: файл /Записи/личное.txt текст абв")))
        assertEquals("01-01 18:20:58.723 Caused by: java.io.IOException",
            Support.safeLine(line("AndroidRuntime", "Caused by: java.io.IOException: пароль 12345")))
    }

    @Test fun keepsStackFrames() {
        assertEquals("01-01 18:20:58.723 \tat kz.rlufe.hatshy.Engine.run(Engine.kt:217)".replace("\t", " ").replace("  ", " "),
            (Support.safeLine(line("HatshyLive", "\tat kz.rlufe.hatshy.Engine.run(Engine.kt:217)")) ?: "").replace("\t", " ").replace("  ", " "))
    }
}
