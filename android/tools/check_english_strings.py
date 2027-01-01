#!/usr/bin/env python3
"""Проверка: в английской колонке таблиц GeneratedStrings.kt и Extra.kt нет кириллицы и кавычек «».
Запуск: python android/tools/check_english_strings.py (из корня репозитория). Код возврата 1, если нашлись."""
import re, sys, pathlib
sys.stdout.reconfigure(encoding="utf-8")

root = pathlib.Path(__file__).resolve().parents[1] / "app/src/main/java/kz/rlufe/hatshy"
STR = r'"((?:[^"\\]|\\.)*)"'
ENTRY = re.compile(r'arrayOf\(\s*' + STR + r'\s*,\s*' + STR + r'\s*,\s*' + STR + r'\s*\)', re.S)
BAD = re.compile(r'[\u0400-\u04FF«»]')
# Казахские слова-примеры внутри английского пояснения об автокоррекции: показываются как есть.
ALLOWED = ("“калай”", "“қалай”")

bad, total = [], 0
for name in ("GeneratedStrings.kt", "Extra.kt"):
    text = (root / name).read_text(encoding="utf-8")
    for m in ENTRY.finditer(text):
        total += 1
        en = m.group(3)
        check = en
        for a in ALLOWED: check = check.replace(a, "")
        if BAD.search(check):
            line = text.count("\n", 0, m.start(3)) + 1
            bad.append(f"{name}:{line}: {en}")
# Каждый tr("...") в коде должен иметь строку в таблицах, иначе английский интерфейс покажет русский ключ.
keys = set()
for name in ("GeneratedStrings.kt", "Extra.kt"):
    text = (root / name).read_text(encoding="utf-8")
    keys |= {m.group(1) for m in re.finditer(r'"((?:[^"\\]|\\.)*)"\s+to\s+arrayOf', text)}
for f in sorted(root.glob("*.kt")):
    if f.name in ("GeneratedStrings.kt", "Extra.kt"): continue
    text = f.read_text(encoding="utf-8")
    for m in re.finditer(r'\btr\(\s*"((?:[^"\\]|\\.)*)"', text):
        if m.group(1) not in keys:
            line = text.count("\n", 0, m.start()) + 1
            bad.append(f"{f.name}:{line}: нет перевода для ключа: {m.group(1)}")
print(f"проверено английских строк: {total}")
if total < 100:
    print("подозрительно мало строк — разбор сломан"); sys.exit(2)
for b in bad: print("ПЛОХО", b)
sys.exit(1 if bad else 0)
