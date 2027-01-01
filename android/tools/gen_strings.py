"""Строки интерфейса: App/Localizable.xcstrings и Keyboard/Localizable.xcstrings -> Strings.kt.
Запуск из корня репозитория: python3 android/tools/gen_strings.py
Ключ — русский текст, как в iOS. %@ -> %s, %lld -> %d."""
import json, re

def load(path):
    out = {}
    for key, v in json.load(open(path, encoding="utf-8"))["strings"].items():
        loc = v.get("localizations", {})
        row = {}
        for lang in ("kk", "ru", "en"):
            unit = loc.get(lang, {}).get("stringUnit")
            row[lang] = unit["value"] if unit else key
        out[key] = row
    return out

def fmt(s):
    s = s.replace("%@", "%s").replace("%lld", "%d").replace("%ld", "%d")
    return s

def q(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("\n", "\\n") + '"'

rows = {}
for f in ("App", "Keyboard"):
    rows.update(load(f"{f}/Localizable.xcstrings"))
lines = ["// Сгенерировано android/tools/gen_strings.py из Localizable.xcstrings. Не править руками.",
         "package kz.rlufe.hatshy", "", "object GeneratedStrings {",
         "    /** ключ (русский текст) -> [казахский, русский, английский] */",
         "    val table: Map<String, Array<String>> = mapOf("]
for key in sorted(rows):
    r = rows[key]
    lines.append(f"        {q(fmt(key))} to arrayOf({q(fmt(r['kk']))}, {q(fmt(r['ru']))}, {q(fmt(r['en']))}),")
lines += ["    )", "}", ""]
open("android/app/src/main/java/kz/rlufe/hatshy/GeneratedStrings.kt", "w", encoding="utf-8").write("\n".join(lines))
print(len(rows), "строк")
