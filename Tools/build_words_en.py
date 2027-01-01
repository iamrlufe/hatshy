"""Собирает Keyboard/words-en.bin (английский словарь клавиатуры):
python3 -I Tools/build_words_en.py <папка с en_50k.txt> Keyboard/words-en.bin
en_50k.txt: FrequencyWords (Hermit Dave), субтитры OpenSubtitles 2018, лицензия CC BY-SA 4.0. Подробности: Keyboard/WORDS-LICENSE.md.
Формат тот же, что у words.bin (HKW2), читает core/WordIndex.kt с алфавитом Alphabet.LATIN."""
import math, os, re, struct, sys

ALPHABET = "-'abcdefghijklmnopqrstuvwxyz"
CODE = {c: i + 1 for i, c in enumerate(ALPHABET)}
WORD = re.compile(r"^[a-z]+$")
KK, NAME = 1, 4  # метка 1 у всех слов: так Suggester считает словарь «родным»; 4 — писать с заглавной
MAIN = 30000     # столько самых частых слов попадёт в подсказки; остальные до 50000 — в фильтр «верное, но редкое»
MIN_COUNT = 40
RUDE = re.compile(r"fuck|shit|cunt|nigg|bitch|asshole|dick|cock|pussy|whore|slut|bastard|fag|retard|porn|penis|vagina|tits|boob|rape|nazi|twat|wank|piss|horny|sex")

# Без апострофа в словаре не нужны: Suggester исправляет их на форму с апострофом.
NO_APOSTROPHE = set("""dont im cant ive isnt arent wasnt werent didnt doesnt couldnt wouldnt shouldnt hasnt havent hadnt youre thats whats
theyre hes shes wont youve youll theyll weve theres heres whos hadn hasn doesn didn wouldn couldn shouldn isn aren wasn weren haven don ain
ll ve re""".split())

CONTRACTIONS = {
    "i'm": 250, "don't": 248, "it's": 246, "that's": 240, "can't": 240, "you're": 240, "i'll": 225, "i've": 225, "i'd": 215,
    "we're": 225, "they're": 225, "he's": 225, "she's": 225, "there's": 225, "what's": 230, "let's": 232, "isn't": 225,
    "aren't": 215, "wasn't": 225, "weren't": 205, "didn't": 240, "doesn't": 232, "won't": 232, "wouldn't": 225, "couldn't": 225,
    "shouldn't": 210, "haven't": 220, "hasn't": 200, "hadn't": 195, "you'll": 215, "you've": 215, "you'd": 205, "we'll": 210,
    "we've": 205, "they'll": 200, "they've": 195, "he'll": 195, "she'll": 190, "who's": 205, "here's": 205, "where's": 200,
    "how's": 195, "ain't": 195, "y'all": 180, "o'clock": 195, "that'll": 170, "it'll": 190, "we'd": 185, "they'd": 180,
}
# Пишутся с заглавной.
CAPITAL = {"i'm", "i'll", "i've", "i'd", "i"}
# Слова, которых нет в субтитрах или они там редкие: сервисы, разговорные.
EXTRA = {
    "whatsapp": 195, "telegram": 195, "instagram": 200, "tiktok": 190, "youtube": 205, "facebook": 205, "google": 215,
    "gmail": 185, "iphone": 200, "android": 190, "wifi": 190, "email": 215, "online": 215, "app": 205, "apps": 190,
    "ok": 235, "okay": 240, "bye": 235, "thanks": 240, "pls": 150, "plz": 140, "gonna": 235, "wanna": 225, "gotta": 215,
    "yeah": 240, "yep": 200, "nope": 205, "lol": 215, "omg": 195, "btw": 150, "asap": 150, "hi": 240, "hey": 245, "hello": 240,
    "dm": 140, "sms": 150, "zoom": 185, "skype": 175, "uber": 185, "amazon": 200, "twitter": 190, "linkedin": 160,
    "spotify": 170, "netflix": 190, "wikipedia": 160, "bluetooth": 170, "selfie": 170, "emoji": 160, "password": 200,
    "username": 175, "download": 195, "upload": 180, "login": 170, "website": 205, "internet": 215, "laptop": 195, "smartphone": 165,
}


def score(count):
    return max(1, min(255, round(255 * (math.log2(count) - 6) / (24.5 - 6))))


# Опечатки, которые встречаются в субтитрах достаточно часто, чтобы попасть в словарь.
TYPOS = set("""helo hellp hte teh tha taht thta wich whcih thier theyre recieve recieved definately definatly seperate alot adn jsut
waht wiht woudl coudl shoudl becuase beacuse becasue probly prolly realy reall abit thankyou thx ur u r""".split())


def main(source, output):
    path = os.path.join(source, "en_50k.txt")
    entries = []
    for line in open(path, encoding="utf-8"):
        parts = line.split()
        if len(parts) != 2 or not parts[1].isdigit():
            continue
        word, count = parts[0].lower(), int(parts[1])
        if not WORD.match(word) or len(word) > 24 or count < MIN_COUNT or RUDE.search(word) or word in NO_APOSTROPHE or word in TYPOS:
            continue
        if len(word) == 1 and word not in ("a", "i"):
            continue
        entries.append((word, count))
    entries.sort(key=lambda e: -e[1])
    words = {}
    valid = set()
    for rank, (word, count) in enumerate(entries):
        if rank < MAIN:
            words[word] = score(count)
        else:
            valid.add(word)
    for w, s in EXTRA.items():
        words[w] = max(words.get(w, 0), s)
        valid.discard(w)
    for w, s in CONTRACTIONS.items():
        words[w] = s
    words["i"] = max(words.get("i", 0), 250)
    flags = {w: KK | (NAME if w in CAPITAL else 0) for w in words}

    keys = sorted(words, key=lambda w: [CODE[c] for c in w])
    blob, offsets = bytearray(), [0]
    for w in keys:
        blob += bytes(CODE[c] for c in w)
        offsets.append(len(blob))
    n = len(keys)
    rare = valid - words.keys()
    bits = len(rare) * 10 // 8 * 8 + 8
    bloom = bytearray(bits // 8)
    for w in rare:
        h = 0xCBF29CE484222325
        for c in w:
            h = (h ^ CODE[c]) * 0x100000001B3 & 0xFFFFFFFFFFFFFFFF
        a, b = h & 0xFFFFFFFF, h >> 32 | 1
        for i in range(6):
            bit = (a + i * b) % bits
            bloom[bit >> 3] |= 1 << (bit & 7)
    with open(output, "wb") as f:
        f.write(b"HKW2" + struct.pack("<III", n, len(blob), len(bloom)))
        f.write(struct.pack(f"<{n + 1}I", *offsets))
        f.write(struct.pack(f"<{3 * n}I", *([0xFFFFFFFF] * (3 * n))))
        f.write(bytes(words[w] for w in keys) + bytes(flags[w] for w in keys) + bytes(blob) + bytes(bloom))
    print(n, "слов,", len(rare), "редких, файл", os.path.getsize(output), "байт")
    assert {"hello", "the", "don't", "i'm", "it's", "whatsapp"} <= words.keys() and not {"dont", "im", "fuck", "helo"} & (words.keys() | valid)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
