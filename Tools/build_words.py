"""Собирает Keyboard/words.bin: python3 -I Tools/build_words.py <папка с kk.combined, ru.combined, subs.txt> Keyboard/words.bin
Источники и лицензии: Keyboard/WORDS-LICENSE.md. Формат файла читает Shared/WordIndex.swift."""
import math, re, struct, sys

ALPHABET = "-аәбвгғдеёжзийкқлмнңоөпрстуұүфхһцчшщъыіьэюя"
CODE = {c: i + 1 for i, c in enumerate(ALPHABET)}
WORD = re.compile(f"[{ALPHABET}]+")
KK, RU, NAME = 1, 2, 4
RUDE = re.compile(r"ху[йяеёи]([^а-я]|$|н|в|л)|пизд|(^|[^а-я])[её]б[аеиоул]|[её]бан|бля(д|т|$)|муда[кч]|залуп|қотақ|көтақ|^сік(т|$)|^амың|^көт(і|$)")

# Разговорные слова, которых нет в новостях: корпуса их почти не видят.
EVERYDAY = """сәлем сәлеметсіз сәлеметсіздер сәлеметсің бе ме ба ма не па пе рахмет рақмет иә ия жоқ жарайды жақсы жаман қалай қалайсың
қалайсыз қалайсыздар қалың жағдайың жағдайыңыз қайда қайдасың қайдасыз қайдан қашан қанша неше нешеде неге кім кіммен қандай үйдемін үйдеміз
жұмыстамын жолдамын жолдамыз мектептемін осындамын жатырмын жатырсың жатырсыз жатырмыз отырмын отырсың отырсыз отырмыз тұрмын тұрсың тұрмыз
жүрмін жүрсің жүрсіз жүрміз бармын барсың барсыз жоқпын жоқсың дайынмын дайынсың кешіріңіз кешір ғафу өтінемін көмек құттықтаймын
құттықтаймыз туған күніңмен күніңізбен күнің мерекеңмен мерекеңізбен көріскенше кездескенше аман сау болыңыз болыңыздар қайырлы таң күн кеш түн
бүгін ертең кеше қазір кейін кешке таңертең түсте түстен сағат минут апта ай жыл анам әкем анаң әкең анаңа әкеңе апам атам әжем ағам әпкем
інім сіңлім қарындасым балам балалар достым досым жаным айналайын бауырым ақша қоңырау шал шалшы телефон хабарлама сурет нан сүт шай су ет
тамақ дүкен дүкенге дүкенде үйге үйде үйден мектепке мектепте жұмысқа жұмыста ауылға ауылда қалаға қалада тез ақырын міндетті әрине мүмкін
шынымен расымен болмайды болады керек емес түсінікті түсініксіз бәрі ештеңе ешкім бірдеңе әлі енді тағы өте сондай осылай солай мінекей міне
маған саған сізге оған бізге сендерге сіздерге оларға менің сенің сіздің оның біздің мені сені сізді оны бізді менде сенде сізде онда бізде
менімен сенімен сізбен онымен бізбен өзім өзің өзіңіз келші барші айтшы берші күтші қарашы жазшы ренжіме уайымдама алаңдама
тойға тойда қонаққа қонақта дәрігер аурухана дәріхана мекенжай мекенжайың көлік такси аялдама бағасы қымбат арзан сатып""".split()
# Названия сервисов, которых нет в корпусах: без них «телеграм» исправлялся бы на «телеграф». В переписке их пишут и по-казахски, и по-русски.
SERVICES = "телеграм ватсап вацап вотсап инстаграм тикток ютуб вайбер зум скайп гугл яндекс каспи".split()
EVERYDAY_RU = """привет здравствуйте спасибо пожалуйста хорошо ладно нормально сейчас сегодня завтра вчера позвони перезвони напиши скинь
отправь приеду приедешь буду будешь домой дома работе работу понял поняла договорились окей давай конечно извини извините""".split()
VERBS = """кел бар кет қайт шық кір тұр отыр жүр жат айт сөйле сұра жауап бер ал жаз оқы қара көр тыңда есті біл түсін ойла істе жаса
көмектес күт кездес кешік хабарла қоңыраула соқ жібер жолда тап ізде сатып төле аш жап баста бітір аяқта ұмыт іш же ұйықта ұйықтат тұрғыз
ойна жұмыс жаттық сүй жақсы ұнат қала сағын рен қуан өкін қорық қой қал бол өт түс көтер әкел апар әкет шеш жу тазала пісір
дайында үйрен үйрет ауыр жазыл күл жыла сен бас жөнде ауыстыр қос өшір тоқта асық кеңес шақыр қабылда рұқсат қостан тырыс ұйымдастыр""".split()
NOT_VERBS = set("жауап сатып жұмыс жақсы рен рұқсат кеңес қостан".split())

def forms(stem):
    """Самые частые в переписке формы глагола: келемін, келдің, келсеңіз, келмеймін, келіңіз..."""
    last_vowel = [c for c in stem if c in "аоұуыяәеіөүи"][-1]
    back = last_vowel in "аоұуыя"
    h = (lambda b, f: b if back else f)
    a, y, end = h("а", "е"), h("ы", "і"), stem[-1]
    vowel, hard = end in "аәеыіоөұүи", end in "пкқтсш"
    soft = stem[:-1] + {"п": "б", "қ": "ғ", "к": "г"}.get(end, end)
    present = stem[:-1] + "и" if end in "ыі" else stem + "й" if vowel else soft[:-1] + "я" if end == "й" and back else soft + a
    neg = stem + ("п" if hard else "б" if end in "змнңж" else "м") + a
    past, cond = stem + ("т" if hard else "д") + y, stem + "с" + a
    polite = (stem if vowel else soft + y) + "ң" + y + "з"
    noun = stem[:-1] + "ю" if end == "й" else (stem[:-1] if end in "ыі" else soft) + "у"
    lets = present + h("йық", "йік") if end not in "ыі" and not vowel else present + h("ық", "ік")
    gerund = stem + "п" if vowel else {"тап": "тауып", "жап": "жауып"}.get(stem, soft + y + "п")
    me, you, sir, we = "м" + y + "н", "с" + y + "ң", "с" + y + "з", "м" + y + "з"
    k = h("қ", "к")
    yield from ((present + s, w) for s, w in [(me, 125), (you, 120), (sir, 118), (we, 115), ("д" + y, 125), (you + "дар" if back else you + "дер", 90)])
    yield from ((neg + "й" + s, w) for s, w in [(me, 115), (you, 100), (sir, 98), (we, 98), ("д" + y, 110)])
    yield from ((past + s, w) for s, w in [("", 125), ("м", 125), ("ң", 115), ("ң" + y + "з", 112), (k, 115)])
    yield from ((neg + "д" + y + s, w) for s, w in [("", 110), ("м", 112), ("ң", 100), ("ң" + y + "з", 95), (k, 98)])
    yield from ((cond + s, w) for s, w in [("", 112), ("м", 105), ("ң", 112), ("ң" + y + "з", 112), (k, 100)])
    yield from [(stem, 110), (polite, 118), (polite + h("дар", "дер"), 95), (neg, 105), (neg + "ң" + y + "з", 100), (noun, 110),
                (noun + ("ға" if back else "ге"), 105), (gerund, 115), (stem + ("қ" if back and hard else "к" if hard else "ғ" if back else "г") + h("ан", "ен"), 112),
                (lets, 105)]

words = {}  # слово -> [частота, метки]
def add(word, freq, flags):
    low = word.lower()
    if not WORD.fullmatch(low) or low[0] == "-" or low[-1] == "-" or len(low) > 28 or RUDE.search(low): return
    if len(low) == 1 and low not in "аиоуяквс": return
    entry = words.setdefault(low, [0, 0])
    # Имя собственное — только если со строчной буквы слово не встречается.
    name = NAME if word[0].isupper() else 0
    entry[1] = (entry[1] | flags) & ~NAME | (name if entry[0] == 0 else entry[1] & NAME & name)
    entry[0] = max(entry[0], min(freq, 255))

source, output = sys.argv[1:]
valid = set()  # все слова списков, даже ни разу не встреченные: автокоррекция их не трогает
nexts = {}
def combined(path, flags, floor):
    word = None
    for line in open(path, encoding="utf-8"):
        if m := re.match(r" word=([^,\n]+),f=(\d+)", line):
            if WORD.fullmatch(m[1].lower()): valid.add(m[1].lower())
            word = m[1] if int(m[2]) >= floor else None
            if word: add(word, int(m[2]), flags)
        elif word and (m := re.match(r"  bigram=([^,\n]+),f=(\d+)", line)):
            nexts.setdefault((word.lower(), flags), []).append((int(m[2]), m[1].lower()))

combined(f"{source}/kk.combined", KK, 16)   # 15 у автора списка значит «в текстах не встретилось»
combined(f"{source}/ru.combined", RU, 66)
for line in open(f"{source}/subs.txt", encoding="utf-8"):
    word, count = line.split()
    if word in ("хаку", "николас", "доктор"): continue
    if int(count) > 1 or word in words: add(word, int(105 + 18 * math.log2(int(count))), KK)
for word in EVERYDAY: add(word, 170, KK)
for word in EVERYDAY_RU: add(word, 165, RU)
for word in SERVICES: add(word, 165, KK | RU)
for verb in VERBS:
    if verb not in NOT_VERBS:
        for word, freq in forms(verb): add(word, freq, KK)

keys = sorted(words, key=lambda w: [CODE[c] for c in w])
index = {w: i for i, w in enumerate(keys)}
blob, offsets, table = bytearray(), [0], []
for w in keys:
    blob += bytes(CODE[c] for c in w)
    offsets.append(len(blob))
    options = nexts.get((w, KK), []) if words[w][1] & KK else nexts.get((w, RU), [])
    chosen = [index[n] for _, n in sorted(options, reverse=True) if n in index][:3]
    table += chosen + [0xFFFFFFFF] * (3 - len(chosen))
n = len(keys)
# Фильтр Блума: 10 бит на слово, около 1 % чужих слов сойдут за известные, и их просто не исправят.
rare = valid - words.keys()
bits = len(rare) * 10 // 8 * 8 + 8
bloom = bytearray(bits // 8)
for w in rare:
    h = 0xCBF29CE484222325
    for c in w: h = (h ^ CODE[c]) * 0x100000001B3 & 0xFFFFFFFFFFFFFFFF
    a, b = h & 0xFFFFFFFF, h >> 32 | 1
    for i in range(6):
        bit = (a + i * b) % bits
        bloom[bit >> 3] |= 1 << (bit & 7)
with open(output, "wb") as f:
    f.write(b"HKW2" + struct.pack("<III", n, len(blob), len(bloom)))
    f.write(struct.pack(f"<{n + 1}I", *offsets))
    f.write(struct.pack(f"<{3 * n}I", *table))
    f.write(bytes(words[w][0] for w in keys) + bytes(words[w][1] for w in keys) + blob + bloom)
print(len(rare), "редких;", n, "слов; казахских", sum(v[1] & KK > 0 for v in words.values()), "русских", sum(v[1] & RU > 0 for v in words.values()))
if __debug__:
    assert not {"оқыймын", "қойу", "естіймін"} & {w for v in VERBS for w, _ in forms(v)}
    assert {"кешіксеңіз", "келемін", "қайтамын", "барамын", "көмектесіңіз", "жолдамын", "табамын", "шығамын", "қоямын", "жазыңыз", "күтемін", "оқу", "білмеймін", "оқимын", "қою", "қояйық", "барайық", "істейік", "оқиық"} <= words.keys()
