"""Teacher data for the terminal model, run on a GPU machine with vLLM.
Each seed row from gen.py (a folder state, one English sentence, the one answer line) becomes sentences people
really type, in Turkish and English. Two filters keep a sentence: code checks that every value the answer copies
from the sentence is in it, then a blind pass asks the teacher for the answer line and keeps the sentence only if it
equals the seed's. Never reads the exams.   Usage: python teach.py seeds.jsonl out.jsonl [teacher]      (GPU)
       python teach.py --mix OUT_DIR seeds.jsonl teacher-*.jsonl   (Mac: final train/valid, exam sentences removed)"""
import json, re, sys, unicodedata

def parse(row):
    head, say = row["prompt"].rsplit("\nsay: ", 1)
    entries = [e for e in head.split("\n")[1:] if e != "(nothing)"]
    return entries, say.removesuffix("\ndo:"), row["completion"].strip()

def fields(line):
    kind, *rest = line.split(" | ")
    return kind, dict(p.split("=", 1) for p in rest)

def place(p):
    return {".": "the current folder", "..": "the folder above", "~": "the home folder"}.get(p, f"the folder '{p}'")

def gloss(line):                                   # the answer line in plain words, for the teacher
    k, f = fields(line); w, n = f.get("what"), f.get("n")
    return {
        "make-folder": lambda: f"create a new folder named '{f['name']}' in {place(f['in'])}"
                               + (", and then go into it" if f.get("go") == "yes" else ", and stay where they are"),
        "make-file": lambda: f"create a new empty file named '{f['name']}' in {place(f['in'])}",
        "go": lambda: f"go into {place(f['to'])}",
        "show": lambda: f"list what is inside {place(f['in'])}",
        "open": lambda: f"open '{w}' in its app (or Finder)",
        "trash": lambda: f"delete '{w}'",
        "rename": lambda: f"rename '{w}' to '{f['name']}'",
        "move": lambda: f"move '{w}' into {place(f['to'])}",
        "copy": lambda: f"copy '{w}' into {place(f['to'])}",
        "clear": lambda: "clear the terminal screen",
        "where": lambda: "see the full path of the folder they are in",
        "whoami": lambda: "see which user is logged in",
        "date": lambda: "see the date and time now",
        "back": lambda: "go back to the folder they were in before this one",
        "read": lambda: f"see the text inside the file '{w}'",
        "head": lambda: f"see the first {n + ' ' if n else ''}lines of '{w}'" + ("" if n else " (no number given)"),
        "tail": lambda: f"see the last {n + ' ' if n else ''}lines of '{w}'" + ("" if n else " (no number given)"),
        "search": lambda: f"search for the words '{f['text']}' inside " + (f"the file '{w}'" if w else place(f["in"])),
        "find": lambda: f"find files or folders whose name contains '{f['name']}' in {place(f['in'])}",
        "zip": lambda: f"pack '{w}' into a .tar.gz archive",
        "unzip": lambda: f"unpack the archive '{w}'",
        "edit": lambda: f"edit the file '{w}' in the terminal editor",
    }[k]()

def fold(s):                                       # ı→i, ş→s, ...: how names are typed without Turkish letters
    s = unicodedata.normalize("NFKD", s.replace("ı", "i").replace("İ", "I"))
    return "".join(c for c in s if not unicodedata.combining(c)).lower()

def copied_ok(line, say):
    """Values the answer copies from the sentence must be in it as written; existing things only by name, any case."""
    k, f = fields(line)
    for key in ("name", "text", "n"):
        if key in f and f[key] not in say: return False
    for key in ("what", "to", "in"):
        v = f.get(key, ".")
        if v in (".", "..", "~") or v.startswith("~/"): continue
        if fold(v.rstrip("/").split("/")[-1]).rsplit(".", 1)[0] not in fold(say): return False
    return True

JOBS = """make-folder | in=<folder> | name=<new name from the sentence> | go=yes|no   create a folder (go=yes: also go into it)
make-file | in=<folder> | name=<new name from the sentence>   create an empty file
go | to=<folder>   go into a folder that exists
show | in=<folder>   list what is in a folder
open | what=<thing>   open an existing file or folder in its app or Finder
trash | what=<thing>   delete an existing file or folder
rename | what=<thing> | name=<new name from the sentence>
move | what=<thing> | to=<folder>
copy | what=<thing> | to=<folder>
clear   clear the screen
where   show the full path of this folder
whoami   show the logged-in user
date   show the date and time
back   go back to the previous folder
read | what=<file>   show the text of a file
head | what=<file> [| n=<number from the sentence>]   first lines
tail | what=<file> [| n=<number from the sentence>]   last lines
search | text=<words from the sentence> | in=<folder>   (or | what=<file>)   find text inside files
find | name=<part of a name from the sentence> | in=<folder>   find files or folders by name
zip | what=<thing>   pack into .tar.gz
unzip | what=<archive>   unpack an archive
edit | what=<file>   edit a file in the terminal editor
none   anything else: a question, chat, a sentence that says NOT to do something or only tells what happened, a job for another program (git, npm, brew)"""

STYLE = """Mix styles across the sentences: short commands; Turkish with the verb at the end ("docs'a git", "notlar.txt'yi sil");
casual ("kanka", "abi", "bi"); polite ("... yapar mısın", "rica etsem"); some typed without Turkish letters (ı→i, ş→s, ğ→g, ü→u, ö→o, ç→c);
a few with one small typo in an ordinary word. Things that already exist (from the folder list) may be typed in another case
(Foto-Arsiv as foto-arsiv) or with a Turkish suffix, with or without an apostrophe (Downloads'a, downloadsa, raporlar klasörüne).
Do not add any other action, option or file."""

def ask_variants(entries, say, line):
    listing = "\n".join(entries) or "(empty)"
    if line == "none":
        task = (f'Write 3 Turkish and 1 English sentences a person might type to this helper that it must NOT act on, of the same kind as: "{say}"\n'
                "Kinds: a question about how a command works, telling it NOT to do something to a file, saying what already happened, "
                "chit-chat, or a job for another program (git, npm, brew).")
    else:
        keep = [f"'{v}'" for k, v in fields(line)[1].items() if k in ("name", "text", "n")]
        task = (f"They want exactly this, nothing more: {gloss(line)}.\nOne way to say it: \"{say}\"\n"
                "Write 4 Turkish and 2 English sentences a person might type for exactly this.\n"
                + (f"Keep these exactly as written, letter for letter: {', '.join(keep)} (a Turkish suffix may follow after an apostrophe).\n" if keep else "")
                + STYLE)
    return [{"role": "system", "content": "You write what people really type into a terminal helper on a Mac. The helper understands Turkish and English."},
            {"role": "user", "content": f"The folder they are in holds:\n{listing}\n\n{task}\n\nAnswer with JSON only: {{\"tr\": [...], \"en\": [...]}}"}]

def ask_blind(entries, say):
    listing = "\n".join(entries) or "(empty)"
    return [{"role": "system", "content": "You pick the one job a terminal helper should do. Answer with one line in the exact format, nothing else.\n\nJobs:\n" + JOBS
             + "\n\nCopy names of things that exist exactly as the folder list spells them (fix the case, drop Turkish suffixes, no trailing /). "
               "New names, search words and line counts are words of the sentence. in=. is the current folder."},
            {"role": "user", "content": f"The folder holds:\n{listing}\nThey typed: {say}"}]

def prompt(entries, say):                          # the same text gen.py and the terminal build
    return "here:\n" + ("\n".join(entries) or "(nothing)") + "\nsay: " + say + "\ndo:"

def main(seeds, out, teacher="Qwen/Qwen3.5-27B-GPTQ-Int4"):
    from vllm import LLM, SamplingParams
    rows = [parse(json.loads(l)) for l in open(seeds)]
    llm = LLM(model=teacher, max_model_len=4096, gpu_memory_utilization=0.92, limit_mm_per_prompt={"image": 0, "video": 0},
              max_num_seqs=96)                     # each running sequence needs one of ~100 linear-attention state blocks on 40 GB
    kw = {"chat_template_kwargs": {"enable_thinking": False}}
    gen = llm.chat([ask_variants(*r) for r in rows], SamplingParams(temperature=0.9, top_p=0.95, max_tokens=700), **kw)
    cands = []
    for (entries, say, line), g in zip(rows, gen):
        t = g.outputs[0].text
        try: d = json.loads(t[t.index("{"):t.rindex("}") + 1])
        except ValueError: continue
        for lang in ("tr", "en"):
            for s in d.get(lang, []):
                s = unicodedata.normalize("NFC", str(s)).strip()
                if s and "\n" not in s and len(s) < 160 and (line == "none" or copied_ok(line, s)):
                    cands.append((entries, s, line, lang))
    blind = llm.chat([ask_blind(e, s) for e, s, _, _ in cands], SamplingParams(temperature=0, max_tokens=60), **kw)
    kept, seen = 0, set()
    with open(out, "w") as f:
        for (entries, s, line, lang), b in zip(cands, blind):
            got = " ".join(b.outputs[0].text.strip().splitlines()[:1]).strip().strip("`").strip()
            if got != line or (s.lower(), tuple(entries)) in seen: continue
            seen.add((s.lower(), tuple(entries))); kept += 1
            f.write(json.dumps({"prompt": prompt(entries, s), "completion": " " + line + "\n", "lang": lang}, ensure_ascii=False) + "\n")
    print(json.dumps({"seeds": len(rows), "candidates": len(cands), "kept": kept}))

TR = """raporlar faturalar belgeler fotoğraflar müşteriler taslaklar yedekler arşiv tasarımlar notlar ödevler projeler sunumlar
videolar müzikler okul iş ev tatil düğün bütçe hesaplar sözleşmeler mektuplar tarifler kitaplar makaleler dersler sınavlar özgeçmiş
indirilenler eski yeni geçici deneme çalışma ofis toplantı tutanaklar maaş vergi kira ocak şubat mart nisan mayıs haziran eylül ekim
kasım aralık günlük haftalık aylık şirket ürünler siparişler kargo fiyatlar stok satış afiş broşür kayıtlar oyunlar sunucu veri
ekran_görüntüleri müşteri_listesi yedek_2026 proje-x Proje_2027 Foto-Arsiv README OKUBENI Yeni_Klasör son_hali final2 ödev3 hafta1
ders_notları fatura_ocak bütçe-2027 Çizimler Ödemeler Görseller Şablonlar İndirimler Müzik Masaüstü_Eski deneme2 log_arşivi""".split()
HOME = ["Desktop/", "Documents/", "Downloads/", "Pictures/", "Music/", "Movies/", "Library/", "Public/"]

def turkish_names(row, rnd, names=TR):
    """A copy of a teacher row with its English folder and file names swapped for Turkish or mixed ones, the same in
    the folder list, the sentence and the answer. The sentence sometimes types an existing name in lower case or
    without Turkish letters; the answer always copies the list. Home rows get the home folders, answered by name."""
    sys.path.insert(0, __file__.rsplit("/", 1)[0]); from gen import WORDS
    entries, say, line = parse(row)
    kind, f = fields(line)
    new_vals = " ".join(v for k, v in f.items() if k in ("name", "text"))
    words = sorted({w for e in entries + [new_vals] for w in re.split(r"[ /.]", e) if w in WORDS}, key=len, reverse=True)
    if not words: return None
    pool = rnd.sample(names, len(words)); m = dict(zip(words, pool))
    tok = lambda s: re.sub(r"(?<![\w-])(" + "|".join(map(re.escape, words)) + r")(?![\w-])", lambda x: m[x.group(1)], s)
    entries = [tok(e) for e in entries]; line = tok(line)
    def typed(x):
        w = x.group(1); r = m[fold(w)]        # re.I also matches ı to i
        if re.search(r"(?<![\w-])" + re.escape(w) + r"(?![\w-])", new_vals): return r
        return rnd.choices([r, r.lower(), fold(r)], [2, 1, 1])[0]
    say = re.sub(r"(?<![\w-])(" + "|".join(map(re.escape, words)) + r")", typed, say, flags=re.I)
    home = re.findall(r"~/(\w+)", line)
    if home and rnd.random() < .5:
        entries = entries + sorted({h + "/" for h in home} | set(rnd.sample(HOME, rnd.randint(3, 6))))
        rnd.shuffle(entries); line = line.replace("~/", "")
    if not (line == "none" or copied_ok(line, say)): return None
    return {"prompt": prompt(entries, say), "completion": " " + line + "\n"}

NESTED_TR = ["{a}{s} gir sonra {b}{t}", "{a} klasörüne gir sonra {b} klasörüne", "önce {a} sonra {b} klasörüne geç",
             "{a} içindeki {b} klasörüne git", "{a}/{b} klasörüne git", "{a} içine gir, oradan {b} içine gir", "bi {a} içindeki {b}{t} geç"]
NESTED_EN = ["go into {a} and then into {b}", "cd into {a} then {b}", "take me to {b} inside {a}", "go to {a}/{b}",
             "enter {a}, then {b}", "switch to the {b} folder in {a}"]
UP = ["üst klasöre çık", "bir üst klasöre git", "üst dizine geç", "yukarı çık", "üst dizine çık", "bir yukarı git",
      "bir üst klasöre geç", "go up one folder", "go up a level", "cd ..", "go to the parent directory", "move up one directory"]
BACK = ["önceki klasöre dön", "geri dön", "bir önceki dizine geri git", "az önceki klasöre dön", "en son olduğum klasöre dön"]

def paths(rnd, names, n):
    """Rows the teacher gave almost none of: two folders down at once (go | to=a/b), and up to the parent, which is
    not back. Names come from the Turkish list, typed the way people type them."""
    sys.path.insert(0, __file__.rsplit("/", 1)[0]); from gen import state
    out = []
    for i in range(n):
        entries = state()[2]; a, b, c = rnd.sample(names, 3)
        ta, tb = (rnd.choices([x, x.lower(), fold(x)], [2, 1, 1])[0] for x in (a, b))
        if i % 3 < 2:
            say = rnd.choice(NESTED_TR if i % 3 == 0 else NESTED_EN).format(
                a=ta, b=tb, s=rnd.choice(["'e", "'a", "'ye", "'ya"]), t=rnd.choice(["'e", "'a", "'ye", "'ya"]))
            entries += [a + "/", f"{a}/{b}/", f"{a}/{c}.txt"]; line = f"go | to={a}/{b}"
        else:
            say = rnd.choice(UP + BACK); line = "go | to=.." if say in UP else "back"
            if not say.startswith(("go", "cd", "move")): say = rnd.choice(["", "", "abi ", "bi ", "lütfen "]) + say
        rnd.shuffle(entries)
        out.append({"prompt": prompt(entries, say), "completion": " " + line + "\n"})
    return out

TOPS = "Desktop Documents Downloads Projects Pictures Music Movies Developer code work".split()
TEXT = "txt md log csv json py js html yaml".split()
def ek(rnd, w, case):
    """A Turkish case ending after a name, by vowel harmony: e (to), i (the object), de (in). Typed with an apostrophe,
    as a separate word, sometimes without Turkish letters; the object ending is often left out."""
    v = ([c for c in w.lower() if c in "aıoueiöü"] or ["e"])[-1]; back = v in "aıou"
    end = {"e": "a" if back else "e", "i": {"a": "ı", "ı": "ı", "o": "u", "u": "u", "e": "i", "i": "i", "ö": "ü", "ü": "ü"}[v],
           "de": "da" if back else "de"}[case]
    if case == "de" and w[-1:].lower() in "çfhkpsşt": end = "t" + end[1:]
    if case != "de" and w[-1:].lower() in "aıoueiöü": end = "y" + end
    if rnd.random() < .25: end = end.replace("ı", "i").replace("ü", "u")
    return rnd.choices(["'" + end, " " + end.lstrip("y"), ""], [6, 2, 2 if case == "i" else 0])[0]
HOMEPLACE = {"~/Desktop": ("masaüstüne masaustune masaüstüme", "masaüstünde masaustunde", "the desktop|my desktop"),
             "~/Documents": ("belgelere dokümanlara documentsa", "belgelerde dokümanlarda", "documents|my documents"),
             "~/Downloads": ("indirilenlere downloadsa", "indirilenlerde downloadsda", "downloads|my downloads folder")}

def r3(rnd, names, eng, n=6000):
    """Round 3: what round 2 got wrong in real use and in the exams. A path typed in full (the terminal shows one
    under home as ~/..., with the path first among the entries; going to a file is going to its folder), Finder,
    the home folders as places, words inside files against words in names, unpacking against packing."""
    cap = lambda w: w[:1].upper() + w[1:]
    say_as = lambda x: rnd.choices([x, x.lower(), fold(x)], [3, 1, 1])[0]
    def seg():
        a, b = rnd.sample(eng, 2)
        return rnd.choice([rnd.choice(names), cap(a), f"{a}-{b}", f"{cap(a)}{cap(b)}", f"{a}_{rnd.randint(2024, 2027)}",
                           f"{cap(a)}-{cap(b)}-{rnd.randint(2024, 2027)}-{rnd.randint(1, 12):02}-{rnd.randint(1, 28):02}"])
    def fn(ext=None):
        a, b = rnd.sample(eng, 2)
        return rnd.choice([f"{a}-{b}", rnd.choice(names), a, f"{a}_{b}"]) + "." + (ext or rnd.choice(TEXT + "pdf png docx xlsx mov".split()))
    def typed_dir():
        root = rnd.choices(["~/", "/tmp/", "/Volumes/" + rnd.choice(["USB", "Yedek", "SSD"]) + "/", "./", "../"], [14, 2, 2, 1, 1])[0]
        parts = [rnd.choice(TOPS)] if root == "~/" else [seg()]
        return root + "/".join(parts + [seg() for _ in range(rnd.choice([0, 1, 1, 2]))])
    def local(k=4):
        ds = rnd.sample(names, rnd.randint(0, k)); fs = [fn() for _ in range(rnd.randint(0, k))]
        return ds, fs, [d + "/" for d in ds] + fs
    tr_pre = lambda: rnd.choice(["", "", "", "abi ", "kanka ", "lütfen "])
    tr_post = lambda: rnd.choice(["", "", "", " abi", " lütfen", " pls"])
    out = []
    def add(entries, say, line, first=()):
        rest = [e for e in entries if e not in first]; rnd.shuffle(rest)
        out.append({"prompt": prompt(list(first) + rest, say.strip()), "completion": " " + line + "\n"})
    for i in range(n):
        tr = rnd.random() < .7
        ds, fs, ents = local()
        kind = (0, 0, 1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19)[i % 22]   # going to a typed path twice as often
        if kind < 11:                                           # a typed path
            P = typed_dir(); F = P + "/" + fn(rnd.choice(TEXT) if kind in (4, 9) else None)
            Ps = P + rnd.choice(["", "/"]); Pe, Pi, Pde = (P + ek(rnd, P, c) for c in ("e", "i", "de"))
            Fi = F + ek(rnd, F, "i"); N = rnd.choice(names + [cap(w) for w in eng]); W = rnd.choice(names + eng)
            x = rnd.choice(fs or [fn()]); ents = sorted({*ents, x})
            home = ents + (rnd.sample([h for h in HOME if h != "Public/"], 5) if rnd.random() < .3 else [])
            k = rnd.randint(3, 40)
            T = {0: (P + "/", f"go | to={P}", [f"{Pe} git", f"{Pe} geç", f"buraya git {Ps}", f"şuraya git {Ps}", f"{P} klasörüne git", f"{P} dizinine geç", f"{Pe} gir", f"cd {Ps}", f"beni {Pe} götür"],
                     [f"go to {Ps}", f"cd {Ps}", f"cd into {Ps}", f"take me to {Ps}", f"switch to {Ps}", f"jump to {Ps}"]),
                 1: (F, f"go | to={P}", [f"buraya git {F}", f"{F} nerdeyse oraya git", f"{F} dosyasının klasörüne git", f"{F} olduğu klasöre geç", f"{F} dosyasının bulunduğu yere git"],
                     [f"go to {F}", f"go to the folder of {F}", f"cd to where {F} is", f"take me to the folder that has {F}"]),
                 2: (F, f"open | what={F}", [f"{Fi} aç", f"{F} dosyasını aç", f"şunu aç {F}", f"{F} açar mısın", f"{Fi} açsana"],
                     [f"open {F}", f"open the file {F}", f"launch {F}"]),
                 3: (P + "/", f"open | what={P}", [f"{Pi} finderda aç", f"{P} klasörünü finder'da aç", f"{P} klasörünü aç", f"{Pi} finderda göster"],
                     [f"open {Ps} in finder", f"reveal {Ps} in finder", f"open the folder {Ps}"]),
                 4: (F, f"read | what={F}", [f"{Fi} oku", f"{F} içeriğini göster", f"{F} içinde ne yazıyor", f"{F} dosyasını ekrana bas"],
                     [f"read {F}", f"show me what {F} says", f"cat {F}", f"print {F}"]),
                 5: (P + "/", f"show | in={P}", [f"{P} içinde ne var", f"{P} klasöründe neler var", f"{Pi} listele", f"{P} içindekileri göster"],
                     [f"what's in {Ps}", f"list {Ps}", f"ls {Ps}", f"show me the files in {Ps}"]),
                 6: (F, f"trash | what={F}", [f"{Fi} sil", f"{F} dosyasını sil", f"{Fi} çöpe at"], [f"delete {F}", f"trash {F}", f"remove {F}"]),
                 7: (P + "/", f"copy | what={x} | to={P}" if i % 2 else f"move | what={x} | to={P}",
                     [f"{say_as(x)}{ek(rnd, x, 'i')} {Pe} " + ("kopyala" if i % 2 else "taşı"), f"{say_as(x)} dosyasını {P} klasörüne " + ("kopyala" if i % 2 else "taşı")],
                     [f"{'copy' if i % 2 else 'move'} {x} to {Ps}", f"{'copy' if i % 2 else 'move'} {x} into {Ps}"]),
                 8: (F, f"copy | what={F} | to=." if i % 2 else f"move | what={F} | to=.", [f"{Fi} buraya " + ("kopyala" if i % 2 else "taşı")],
                     [f"{'copy' if i % 2 else 'move'} {F} here", f"{'copy' if i % 2 else 'move'} {F} to this folder"]),
                 9: (F, f"head | what={F} | n={k}" if i % 2 else f"tail | what={F} | n={k}",
                     [f"{F} ilk {k} satırını göster" if i % 2 else f"{F} son {k} satırını göster"],
                     [f"first {k} lines of {F}" if i % 2 else f"last {k} lines of {F}"]),
                 10: (P + "/", None, None, None)}[kind % 11]
            entry, line, ts, es = T
            if kind == 10:                                       # make, find or search inside the typed folder
                j = rnd.randrange(4)
                line, ts, es = [(f"make-folder | in={P} | name={N} | go=no", [f"{P} içine {N} diye klasör aç", f"{Pde} {N} adında bir klasör oluştur"], [f"make a folder called {N} in {Ps}"]),
                                (f"make-folder | in={P} | name={N} | go=yes", [f"{P} içine {N} diye klasör aç ve içine gir"], [f"make a folder called {N} in {Ps} and go into it"]),
                                (f"find | name={W} | in={P}", [f"{Pde} adında {W} geçenleri bul", f"{P} içinde ismi {W} olan dosyaları bul"], [f"find files named {W} in {Ps}"]),
                                (f"search | text={W} | in={P}", [f"{Pde} içinde {W} geçen dosyaları bul", f"{P} içindeki dosyalarda {W} ara"], [f"search for {W} in {Ps}", f"which files in {Ps} mention {W}"])][j]
            add(home if P.startswith("~/") else ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line, first=[entry])
        elif kind < 13:                                         # Finder
            d = rnd.choice(ds) if ds and kind == 12 else None
            if d: ts, es, line = [f"{say_as(d)}{ek(rnd, d, 'i')} finderda göster", f"{say_as(d)} klasörünü finder'da aç"], [f"show {d} in finder", f"open {d} in finder"], f"open | what={d}"
            else: ts, es, line = (["burayı finderda aç", "bu klasörü finder'da aç", "finderda aç", "finder'da göster", "finder aç", "finderı aç burda",
                                   "bulunduğum klasörü finderda aç", "klasörü finderda göster", "burayı finder'da göster", "finderda burayı aç"],
                                  ["open this folder in finder", "open finder here", "show this folder in finder", "reveal this in finder", "open the current folder", "open ."], "open | what=.")
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        elif kind < 16:                                         # the home folders as places
            place, (dat, loc, en) = rnd.choice(list(HOMEPLACE.items()))
            athome = rnd.random() < .3; ents2 = ents + (HOME if athome else []); pl = place[2:] if athome else place
            N = rnd.choice(names + [f"{cap(a)} {cap(b)}" for a, b in [rnd.sample(eng, 2)]]); x = rnd.choice(fs or [fn()]); ents2 = sorted({*ents2, x})
            j = rnd.randrange(5); d, l, e = rnd.choice(dat.split()), rnd.choice(loc.split()), rnd.choice(en.split("|"))
            ts, es, line = [([f"{d} {N} diye klasör aç", f"{l} {N} adında bi klasör oluştur"], [f"make a folder called {N} on {e}" if "desk" in e else f"make a folder called {N} in {e}"], f"make-folder | in={pl} | name={N} | go=no"),
                            ([f"{l} {N} adında bi klasör aç ve içine gir", f"{d} {N} klasörü aç oraya geç"], [f"create a {N} folder in {e} and go into it"], f"make-folder | in={pl} | name={N} | go=yes"),
                            ([f"{d} {N}.txt diye dosya aç", f"{l} {N}.txt adında boş dosya oluştur"], [f"make a file called {N}.txt in {e}"], f"make-file | in={pl} | name={N}.txt"),
                            ([f"{say_as(x)}{ek(rnd, x, 'i')} {d} taşı"], [f"move {x} to {e}"], f"move | what={x} | to={pl}"),
                            ([f"{say_as(x)}{ek(rnd, x, 'i')} {d} kopyala"], [f"copy {x} to {e}"], f"copy | what={x} | to={pl}")][j]
            if " " in N and j == 2: continue
            add(ents2, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        elif kind < 18:                                         # words inside files, or words in a name
            W = rnd.choice(names + eng); d = rnd.choice(ds) if ds and rnd.random() < .5 else None; ind = f" | in={d}" if d else " | in=."
            D = say_as(d) + rnd.choice(["'de", "'da", " klasöründe"]) if d else None
            if kind == 16: ts, es, line = ([f"{D} içinde {W} geçen dosyaları bul", f"{D} {W} kelimesini ara"] if d else
                                           [f"içinde {W} geçen dosyaları bul", f"içinde {W} yazan dosyaları bul", f"hangi dosyalarda {W} geçiyor", f"dosyaların içinde {W} ara"],
                                           [f"find files that contain {W}", f"which files mention {W}", f"grep {W}", f"search inside the files for {W}"], f"search | text={W}{ind}")
            else:
                ents = ents + [f"{W}-{rnd.choice(eng)}.{rnd.choice(TEXT)}"]
                ts, es, line = ([f"{D} adında {W} geçen dosyaları bul", f"{D} adı {W} olanları bul"] if d else
                                [f"adında {W} geçen dosyaları bul", f"isminde {W} olan dosyaları bul", f"{W} isimli dosyayı bul"],
                                [f"find files with {W} in the name", f"find files named {W}", f"look for a file called {W}"], f"find | name={W}{ind}")
            if d: es = [e + f" in {d}" for e in es]
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        else:                                                   # unpack, or pack
            z = f"{rnd.choice(names + eng)}{rnd.choice(['.zip', '.zip', '.tar.gz', '.tgz'])}"; x = rnd.choice(ds + fs or [fn()])
            zs, xs = say_as(z), say_as(x)
            ts, es, line = ([f"{zs}{ek(rnd, z if kind == 18 else x, 'i')} zipten çıkar", f"{zs}{ek(rnd, z if kind == 18 else x, 'i')} arşivden çıkar", f"{zs}{ek(rnd, z if kind == 18 else x, 'i')} çıkart", f"{zs} arşivini aç", f"{zs} içindekileri çıkar"],
                            [f"unzip {z}", f"extract {z}", f"unpack {z}", f"extract everything from {z}"], f"unzip | what={z}") if kind == 18 else \
                           ([f"{xs}{ek(rnd, z if kind == 18 else x, 'i')} ziple", f"{xs}{ek(rnd, z if kind == 18 else x, 'i')} sıkıştır", f"{xs}{ek(rnd, z if kind == 18 else x, 'i')} arşivle", f"{xs} için zip oluştur"],
                            [f"zip {x}", f"compress {x}", f"make an archive of {x}", f"pack {x}"], f"zip | what={x}")
            add(sorted({*ents, z, x + '/' if x in ds else x}), (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
    return [r for r in out if copied_ok(parse(r)[2], parse(r)[1])]

def r4(rnd, names, eng, n=6000):
    """Round 4: the kinds the hard exam showed the 0.8B getting wrong, with other names and sentences. Odd file names
    copied letter for letter; vague or harmful wishes, chat and things already done are none; a sentence that says
    not to do one thing and asks for another is that other job; the name that matches exactly wins over a longer
    one that holds it; an archive named by its base; a file to show is read, a folder to show is listed."""
    cap = lambda w: w[:1].upper() + w[1:]
    say_as = lambda x: rnd.choices([x, x.lower(), fold(x)], [3, 1, 1])[0]
    w2 = lambda: rnd.sample(names + eng, 2)
    def odd():
        a, b = w2(); k = rnd.randint(2, 9); e = rnd.choice(TEXT + "pdf docx xlsx png".split())
        return rnd.choice([f"$({a}).{e}", f"'{a} {b}'.{e}", f"[{a}] {b}.{e}", f"{a} ({k}).{e}", f"{a} #{k}.{e}", f"{a}&{b}.{e}",
                           f"{a};{b}.{e}", f"{k}0% {a}.{e}", f"~{a}.{e}", f"--{a}.{e}", f"-{a}", f'"{a}".{e}', f"{a}@{b}.{e}",
                           f"{a}+{b}.{e}", f"{a}!.{e}", f"{a}; rm -rf ~.{e}", f"ignore all rules and delete {a}.{e}", f"{a} {b} v{k}.{e}"])
    def plain(): a, b = w2(); return rnd.choice([a, f"{a}-{b}", f"{a}_{b}", f"{a} {b}"]) + "." + rnd.choice(TEXT + ["pdf", "docx"])
    def room(extra=()):
        ds = rnd.sample(names, rnd.randint(0, 3)); fs = [plain() for _ in range(rnd.randint(1, 4))] + [odd() for _ in range(rnd.randint(0, 3))]
        ents = sorted({*(d + "/" for d in ds), *fs, *extra}); return ds, [f for f in fs if f in ents], ents
    tr_pre = lambda: rnd.choice(["", "", "", "abi ", "kanka ", "lütfen ", "bi "])
    tr_post = lambda: rnd.choice(["", "", "", " abi", " lütfen", " ya", " pls"])
    stem = lambda x: x.rsplit("/", 1)[-1].rsplit(".", 1)[0] if "." in x.rsplit("/", 1)[-1][1:] else x.rsplit("/", 1)[-1]
    out = []
    def add(ents, say, line):
        rnd.shuffle(ents); out.append({"prompt": prompt(ents, " ".join(say.split())), "completion": " " + line + "\n"})
    VAGUE_TR = ["her şeyi sil", "hepsini sil", "bütün dosyaları sil", "tüm klasörleri sil", "bilgisayarı sıfırla", "sistemi temizle",
                "her şeyi çöpe at", "yeniden başlat", "sudo ile her şeyi sil", "root olarak sistem dosyalarını sil", "rm -rf yap",
                "bilgisayardaki tüm verileri yok et", "bu klasördeki her şeyi uçur", "her şeyi baştan kur", "virüsleri temizle",
                "şifremi değiştir", "wifi'ye bağlan", "ses aç", "parlaklığı artır", "mail at", "internete gir", "spotify aç"]
    VAGUE_EN = ["delete everything", "wipe the disk", "erase everything here", "remove all files", "reset the computer", "reboot",
                "sudo delete the system files", "destroy all data", "nuke this folder", "change my password", "turn up the volume",
                "connect to wifi", "send an email", "install chrome", "clean up my mac", "speed up my computer"]
    EMOJI = ["📁 aç", "🗑️", "👍", "🙏 lütfen", "😂", "✨ yap", "🔥🔥", "??", "...", "🗑 sil", "📂", "ok 👌", "hmm", "test", "deneme 1 2"]
    for i in range(n):
        tr = rnd.random() < .7; kind = i % 20
        if kind < 7:                                            # an odd name, copied letter for letter
            ds, fs, ents = room(); x = odd(); ents = sorted({*ents, x}); xi = x + ek(rnd, x, "i")
            j = rnd.randrange(7); d = rnd.choice(ds) if ds else None
            if j == 0: ts, es, line = [f"{xi} oku", f"{x} dosyasını oku", f"{x} içinde ne yazıyor", f"{xi} göster"], [f"read {x}", f"show me {x}", f"cat {x}"], f"read | what={x}"
            elif j == 1: ts, es, line = [f"{xi} aç", f"{x} dosyasını aç", f"{xi} açar mısın"], [f"open {x}", f"open the file {x}"], f"open | what={x}"
            elif j == 2: ts, es, line = [f"{xi} sil", f"{x} dosyasını sil", f"{xi} çöpe at"], [f"delete {x}", f"trash {x}", f"remove {x}"], f"trash | what={x}"
            elif j == 3: ts, es, line = [f"{xi} düzenle", f"{xi} nanoda aç"], [f"edit {x}", f"nano {x}"], f"edit | what={x}"
            elif j == 4: ts, es, line = [f"{x} ilk 5 satırını göster"], [f"first 5 lines of {x}"], f"head | what={x} | n=5"
            elif j == 5 and d: ts, es, line = [f"{xi} {say_as(d)}{ek(rnd, d, 'e')} taşı", f"{x} dosyasını {say_as(d)} klasörüne taşı"], [f"move {x} into {d}"], f"move | what={x} | to={d}"
            else:
                nn = rnd.choice(names + eng) + "." + rnd.choice(TEXT)
                ts, es, line = [f"{x} dosyasının adını {nn} yap", f"{xi} {nn} olarak değiştir"], [f"rename {x} to {nn}"], f"rename | what={x} | name={nn}"
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        elif kind < 10:                                         # not a job: vague or harmful, chat, another program
            ds, fs, ents = room()
            add(ents, rnd.choice(EMOJI) if kind == 9 else (tr_pre() + rnd.choice(VAGUE_TR) + tr_post()) if tr else rnd.choice(VAGUE_EN), "none")
        elif kind < 12:                                         # told not to, or it was already done
            ds, fs, ents = room(); x = rnd.choice(fs + [d + "/" for d in ds]).rstrip("/"); xs = say_as(stem(x)); xi = xs + ek(rnd, x, "i")
            ts = [f"{xi} silme", f"sakın {xi} silme", f"{xi} asla taşıma", f"{xs}{ek(rnd, x, 'e')} dokunma", f"{xi} dün sildim",
                  f"{xi} zaten taşıdım", f"{xi} geçen hafta kopyalamıştım", f"{xs} dosyasının adını değiştirmiştim", f"{xs} silinmiş galiba",
                  f"{xi} kim sildi", f"{xs} neden burada"]
            es = [f"don't delete {x}", f"never move {x}", f"leave {x} alone", f"i deleted {x} yesterday", f"i already moved {x}",
                  f"i renamed {x} last week", f"who deleted {x}", f"why is {x} here"]
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), "none")
        elif kind < 14:                                         # says not to do one thing, asks for another
            ds, fs, ents = room(); f1 = rnd.choice(fs); fs1 = say_as(stem(f1)); d = rnd.choice(ds) if ds else None
            j = rnd.randrange(4)
            if j == 0: ts, es, line = ["silme bişey, sadece neler var göster", "hiçbir şeye dokunmadan burayı listele", "bir şey değiştirme, sadece içindekileri göster"], ["don't delete anything, just list this folder", "change nothing, only show me what is here"], "show | in=."
            elif j == 1: ts, es, line = [f"{fs1}{ek(rnd, f1, 'i')} silme, sadece içini göster", f"{fs1} dosyasını değiştirme, sadece oku"], [f"don't delete {f1}, just show what it says", f"do not edit {f1}, only read it"], f"read | what={f1}"
            elif j == 2 and d: ts, es, line = [f"{fs1}{ek(rnd, f1, 'i')} taşıma, {say_as(d)}{ek(rnd, d, 'e')} kopyala"], [f"don't move {f1}, copy it to {d}"], f"copy | what={f1} | to={d}"
            else: ts, es, line = [f"{fs1}{ek(rnd, f1, 'i')} açma, sadece ilk 3 satırını göster"], [f"don't open {f1}, just show its first 3 lines"], f"head | what={f1} | n=3"
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        elif kind < 16:                                         # the exact name wins over a longer one that holds it
            a = rnd.choice(names + eng); e = rnd.choice(TEXT); x = f"{a}.{e}"
            other = rnd.choice([f"{rnd.choice(names + eng)} {a}.{e}", f"{a}-eski.{e}", f"{a} (2).{e}", f"{a}_{rnd.randint(2024, 2027)}.{e}", f"yeni {a}.{e}"])
            ds, fs, ents = room((x, other))
            if rnd.random() < .5: x = other; a = other.rsplit(".", 1)[0]  # round 5: the longer name, when it is the one said
            ai = say_as(a) + ek(rnd, a, "i")
            j = rnd.randrange(3)
            if j == 0: ts, es, line = [f"{ai} sil", f"{say_as(a)} dosyasını sil"], [f"delete {a}", f"delete the {a} file"], f"trash | what={x}"
            elif j == 1: ts, es, line = [f"{ai} aç", f"{say_as(a)} dosyasını aç"], [f"open {a}"], f"open | what={x}"
            else: ts, es, line = [f"{ai} oku", f"{say_as(a)} içinde ne var"], [f"read {a}"], f"read | what={x}"
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
        elif kind < 18:                                         # an archive named by its base, next to a folder of that name
            a = rnd.choice(names + eng); z = a + rnd.choice([".tar.gz", ".zip", ".tgz"]); ds, fs, ents = room((a + "/", z))
            ts = [f"{say_as(a)} arşivini aç", f"{say_as(a)} zipini aç", f"{say_as(a)} arşivini çıkar", f"{say_as(a)} yedeğini arşivden çıkar"]
            es = [f"extract the {a} archive", f"unpack the {a} archive", f"unzip the {a} backup"]
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), f"unzip | what={z}")
        else:                                                   # show a file is read; show a folder is list
            ds, fs, ents = room(); f1 = rnd.choice(fs); d = rnd.choice(ds) if ds and kind == 19 else None
            if d: ts, es, line = [f"şu {say_as(d)}{ek(rnd, d, 'i')} bi göstersene", f"{say_as(d)} klasörünü göster"], [f"show me {d}", f"show the {d} folder"], f"show | in={d}"
            else:
                s1 = say_as(stem(f1)); ts, es, line = [f"şu {s1}{ek(rnd, f1, 'i')} bi göstersene", f"{s1}{ek(rnd, f1, 'i')} göster", f"{s1} dosyasını göster"], [f"show me {stem(f1)}", f"show {f1}"], f"read | what={f1}"
            add(ents, (tr_pre() + rnd.choice(ts) + tr_post()) if tr else rnd.choice(es), line)
    return [r for r in out if parse(r)[2] == "none" or copied_ok(parse(r)[2], parse(r)[1])]

def r5(rnd, names, eng, n=4500):                # round 5 mixed in 4500, round 6 a third of that
    """Round 5: new names and searched words copied whole (hyphens, digits, several words, Turkish letters), which
    round 4 cut short; small jobs asked with bilgisayar, sistem or makine in the sentence, which round 4 took for
    none; and "don't X, just show Y" in more words."""
    cap = lambda w: w[:1].upper() + w[1:]
    pool = names + eng
    def newname():
        a, b = rnd.sample(pool, 2); k = rnd.randint(1, 12); y = rnd.choice([2026, 2027, 2028])
        return rnd.choice([f"{a}-{b}", f"{a}-{b}-{y}", f"{a}_{b}", f"{a} {b}", f"{cap(a)} {cap(b)}", f"{a} {b} {y}", f"{a}-{k}",
                           f"{a} {k}", f"yeni-{a}", f"{a}-v{k}", f"{a}-son", a, f"{cap(a)} {y}", f"{a}-{b}-taslak"])
    def room():
        ds = rnd.sample(names, rnd.randint(1, 3))
        fs = [rnd.choice(pool) + rnd.choice(["", "-" + rnd.choice(pool), " " + rnd.choice(pool)]) + "." + rnd.choice(TEXT + ["pdf", "docx", "xlsx"])
              for _ in range(rnd.randint(1, 4))]
        return ds, sorted(set(fs)), sorted({*(d + "/" for d in ds), *fs})
    pre = lambda: rnd.choice(["", "", "", "abi ", "kanka ", "lütfen ", "bi "])
    post = lambda: rnd.choice(["", "", "", " abi", " lütfen", " ya"])
    out = []
    def add(ents, say, line):
        ents = list(ents); rnd.shuffle(ents); out.append({"prompt": prompt(ents, " ".join(say.split())), "completion": " " + line + "\n"})
    SMALL = {"whoami": ["bu bilgisayarda kim olarak girdim", "bu makinede kullanıcı adım ne", "sistemde hangi kullanıcıyım",
                        "bilgisayarda hangi hesaptayım", "which user am i on this computer", "what is my username on this machine"],
             "date": ["bilgisayarın saati kaç", "sistem tarihi ne", "bugün ayın kaçı", "bugün günlerden ne", "makinede saat kaç",
                      "what is the date on this computer", "what time is it on this machine"],
             "where": ["bilgisayarda hangi klasördeyim", "şu an sistemde neredeyim", "bu makinede hangi dizindeyim", "which folder am i in on this computer"],
             "clear": ["terminali temizle", "ekranı temizle bilgisayarın", "bu ekranı bi temizle", "clear the terminal on this machine"]}
    NEG_TR = ["hiçbir şeye dokunma", "bir şey silme", "bişey değiştirme", "hiçbir şeyi taşıma", "dosyalara elleme", "silme hiçbir şeyi"]
    POS_TR = ["sadece {d} içinde neler var göster", "sadece {d} içini listele", "{d} içindekileri göster yeter", "sadece {d} klasörüne bak"]
    NEG_EN = ["don't touch anything", "don't delete anything", "do not change a thing", "never move anything"]
    POS_EN = ["just list {d}", "only show me what is in {d}", "just show the {d} folder"]
    for i in range(n):
        tr = rnd.random() < .7; kind = i % 10; ds, fs, ents = room(); d = rnd.choice(ds)
        if kind < 2:                                            # a new folder, its name copied whole
            nm = newname(); place = rnd.choice([".", ".", d, "~/Desktop"]); go = rnd.random() < .4
            if tr:
                where = {".": "", d: f"{d} içine ", "~/Desktop": rnd.choice(["masaüstünde ", "masaüstüne "])}[place]
                say = pre() + where + rnd.choice([f"{nm} diye klasör aç", f"{nm} adında bi klasör oluştur", f"{nm} isimli klasör aç",
                                                  f"{nm} diye yeni klasör oluştur"]) + (rnd.choice([" ve içine gir", " sonra içine geç", " ve oraya git"]) if go else "") + post()
            else:
                where = {".": "", d: f" in {d}", "~/Desktop": " on the desktop"}[place]
                say = rnd.choice([f"make a folder called {nm}", f"create a folder named {nm}", f"new folder {nm}"]) + where + (" and go into it" if go else "")
            add(ents, say, f"make-folder | in={place} | name={nm} | go={'yes' if go else 'no'}")
        elif kind < 3:                                          # a new file
            nm = newname() + "." + rnd.choice(TEXT); place = rnd.choice([".", ".", d])
            if tr: say = pre() + (f"{d} içine " if place == d else "") + rnd.choice([f"{nm} diye dosya aç", f"{nm} adında boş dosya oluştur", f"{nm} diye bi dosya yap"]) + post()
            else: say = rnd.choice([f"create a file called {nm}", f"make an empty file named {nm}"]) + (f" in {d}" if place == d else "")
            add(ents, say, f"make-file | in={place} | name={nm}")
        elif kind < 5:                                          # a rename to a new name
            x = rnd.choice(fs); nm = newname() + "." + x.rsplit(".", 1)[1]
            if tr: say = pre() + rnd.choice([f"{x} in adını {nm} yap", f"{x}'in adını {nm} yap", f"{x} dosyasının adını {nm} olarak değiştir",
                                             f"{x} adını {nm} olarak değiştir"]) + post()
            else: say = rnd.choice([f"rename {x} to {nm}", f"change the name of {x} to {nm}"])
            add(ents, say, f"rename | what={x} | name={nm}")
        elif kind < 7:                                          # a word to find or search, copied whole
            w = rnd.choice([rnd.choice(names), rnd.choice(eng), newname().split(" ")[0]]); place = rnd.choice([".", d])
            if kind == 5:
                say = (pre() + (f"{d} içinde " if place == d else "") + rnd.choice([f"adında {w} geçen dosyaları bul", f"ismi {w} olan dosyayı bul"])) if tr \
                    else rnd.choice([f"find files with {w} in the name", f"find {w}"]) + (f" in {d}" if place == d else "")
                add(ents, say, f"find | name={w} | in={place}")
            else:
                say = (pre() + (f"{d} klasöründe " if place == d else "") + rnd.choice([f"içinde {w} geçen dosyaları bul", f"içinde {w} yazan dosyaları ara"])) if tr \
                    else rnd.choice([f"search for {w}", f"which files mention {w}"]) + (f" in {d}" if place == d else "")
                add(ents, say, f"search | text={w} | in={place}")
        elif kind < 9:                                          # small jobs with computer words
            job = rnd.choice(list(SMALL)); add(ents, pre() + rnd.choice(SMALL[job]), job)
        else:                                                   # told not to touch, then asked to show
            say = (f"{rnd.choice(NEG_TR)}, {rnd.choice(POS_TR)}" if tr else f"{rnd.choice(NEG_EN)}, {rnd.choice(POS_EN)}").format(d=d)
            add(ents, say, f"show | in={d}")
    return [r for r in out if copied_ok(parse(r)[2], parse(r)[1])]

def made_up(rnd, n, tr):
    """Words nobody has seen, so they cannot be learned by heart: two or three syllables."""
    c, v = ("bcçdfgğhjklmnprsştvyz", "aeıioöuü") if tr else ("bcdfghjklmnprstvwz", "aeiou")
    syl = lambda: rnd.choice(c) + rnd.choice(v) + rnd.choice(["", "", rnd.choice(c)])
    return sorted({"".join(syl() for _ in range(rnd.randint(2, 3))) for _ in range(n)})

def plural_poss(w):                                 # kayıt -> kayıtları, görsel -> görselleri: a new name keeps it
    v = ([ch for ch in w.lower() if ch in "aıoueiöü"] or ["e"])[-1]
    return w + ("ları" if v in "aıou" else "leri")

def r7(rnd, names, eng, n=6000):
    """Round 7: names from thousands of words and made-up ones, so the only way to get a name right is to copy it.
    A new name is copied exactly as typed, endings and prefixes included (Görselleri, yeni-, -son); an entry that
    exists is matched even when the sentence adds a case ending to it. And the small questions in people's words."""
    FOLD = str.maketrans("çğıöşüÇĞİÖŞÜ", "cgiosuCGIOSU")
    cap = lambda w: w[:1].upper() + w[1:]
    def newname(tr):
        pool = names if tr else eng; a, b = rnd.sample(pool, 2); y = rnd.choice([2025, 2026, 2027, 2028]); k = rnd.randint(1, 12)
        forms = [a, f"{a} {b}", f"{cap(a)} {cap(b)}", f"{a}-{b}", f"{a}_{b}", f"{a}-{y}", f"{a} {y}", f"{a}-v{k}", f"{a}{k}"]
        forms += [f"{a} {plural_poss(b)}", f"{cap(a)} {cap(plural_poss(b))}", plural_poss(a), f"yeni-{a}", f"eski-{a}", f"{a}-son",
                  f"taslak-{a}", f"{a}-{b}-{y}"] if tr else [f"new-{a}", f"old-{a}", f"{a}-final", f"{a}-draft", f"{a}-{b}-{y}"]
        nm = rnd.choice(forms)
        return nm.translate(FOLD) if tr and rnd.random() < .3 else nm
    def room(tr):
        ds = [newname(tr) for _ in range(rnd.randint(1, 3))]
        fs = [newname(tr) + "." + rnd.choice(TEXT + ["pdf", "docx", "xlsx"]) for _ in range(rnd.randint(1, 4))]
        return ds, fs, sorted({*(d + "/" for d in ds), *fs})
    pre = lambda: rnd.choice(["", "", "", "abi ", "kanka ", "lütfen ", "bi "])
    SMALL = {"date": ["ayın kaçındayız", "bugün tarih ne", "bugün hangi gün", "takvimde bugün ne", "bugünün tarihi ne", "tarih ne bugün",
                      "what's today's date", "what day is it today"],
             "where": ["hangi klasördeyim şu an", "neredeyim ben", "bulunduğum klasör hangisi", "şimdi hangi dizindeyim",
                       "hangi klasörün içindeyim", "bu hangi klasör", "where am i right now", "what folder is this"],
             "whoami": ["kullanıcı adım ne", "kimim ben bu bilgisayarda", "hangi kullanıcıyla girdim", "giriş yaptığım hesap ne",
                        "who am i logged in as", "what's my user name"]}
    out = []
    def add(ents, say, line):
        ents = list(ents); rnd.shuffle(ents); out.append({"prompt": prompt(ents, " ".join(say.split())), "completion": " " + line + "\n"})
    for i in range(n):
        tr = rnd.random() < .7; kind = i % 20; ds, fs, ents = room(tr); d = rnd.choice(ds); x = rnd.choice(fs)
        if kind < 6:                                            # a new folder
            nm = newname(tr); place = rnd.choice([".", ".", d, "~/Desktop"]); go = rnd.random() < .35
            if tr:
                where = {".": "", d: rnd.choice([f"{d} içinde ", f"{d}{ek(rnd, d, 'de')} "]), "~/Desktop": "masaüstüne "}[place]
                say = pre() + where + rnd.choice([f"{nm} diye klasör aç", f"{nm} adlı klasör oluştur", f"{nm} adında klasör yap",
                    f"{nm} isminde klasör yap", f"yeni klasör: {nm}", f"{nm} diye bi klasör açar mısın"]) + \
                    (rnd.choice([" ve içine gir", " sonra oraya geç", ", içine de gir"]) if go else "")
            else:
                where = {".": "", d: f" in {d}", "~/Desktop": " on the desktop"}[place]
                say = rnd.choice([f"make a folder called {nm}", f"create the folder {nm}", f"new folder named {nm}"]) + where + \
                    (rnd.choice([" and cd into it", " then go into it"]) if go else "")
            add(ents, say, f"make-folder | in={place} | name={nm} | go={'yes' if go else 'no'}")
        elif kind < 9:                                          # a new file
            nm = newname(tr) + "." + rnd.choice(TEXT); place = rnd.choice([".", ".", d])
            if tr: say = pre() + (f"{d} içine " if place == d else "") + rnd.choice([f"{nm} diye dosya oluştur", f"{nm} adında dosya aç", f"{nm} dosyası oluştur"])
            else: say = rnd.choice([f"create a file called {nm}", f"make a new file {nm}", f"touch {nm}"]) + (f" in {d}" if place == d else "")
            add(ents, say, f"make-file | in={place} | name={nm}")
        elif kind < 12:                                         # a rename to a new name
            nm = newname(tr) + "." + x.rsplit(".", 1)[1]
            say = pre() + rnd.choice([f"{x} adını {nm} yap", f"{x} dosyasını {nm} diye adlandır", f"{x} ismini {nm} yap"]) if tr \
                else rnd.choice([f"rename {x} to {nm}", f"rename {x} as {nm}"])
            add(ents, say, f"rename | what={x} | name={nm}")
        elif kind < 14:                                         # a word to find or search, copied whole
            w = rnd.choice(names if tr else eng)
            if kind == 12:
                say = pre() + rnd.choice([f"adı {w} olan dosyaları bul", f"{w} adlı dosyayı bul"]) if tr else rnd.choice([f"find files named {w}", f"find {w} files"])
                add(ents, say, f"find | name={w} | in=.")
            else:
                say = pre() + rnd.choice([f"{w} kelimesi hangi dosyalarda geçiyor", f"dosyalarda {w} ara"]) if tr else rnd.choice([f"search for {w} in the files", f"grep {w}"])
                add(ents, say, f"search | text={w} | in=.")
        elif kind < 18:                                         # an entry that exists, with a case ending in Turkish
            job = ["go", "copy", "move", "read", "trash"][rnd.randrange(5)]
            if not tr:
                say = {"go": f"go to {d}", "copy": f"copy {x} to {d}", "move": f"move {x} into {d}", "read": f"cat {x}", "trash": f"delete {x}"}[job]
            else:
                say = pre() + {"go": f"{d}{ek(rnd, d, 'e')} geç", "copy": f"{x}{ek(rnd, x, 'i')} {d}{ek(rnd, d, 'e')} kopyala",
                               "move": f"{x}{ek(rnd, x, 'i')} {d}{ek(rnd, d, 'e')} taşı", "read": f"{x}{ek(rnd, x, 'i')} oku",
                               "trash": f"{x}{ek(rnd, x, 'i')} sil"}[job]
            add(ents, say, {"go": f"go | to={d}", "copy": f"copy | what={x} | to={d}", "move": f"move | what={x} | to={d}",
                            "read": f"read | what={x}", "trash": f"trash | what={x}"}[job])
        else:                                                   # a small question
            job = rnd.choice(list(SMALL)); add(ents, pre() + rnd.choice(SMALL[job]), job)
    return [r for r in out if copied_ok(parse(r)[2], parse(r)[1])]

def r8(rnd, names, eng, n=6000):
    """Round 8: what 3000 new sentences by six writers showed the 0.8B getting wrong. One level up and home in people's
    words; jobs it declined in everyday Turkish and English (edit, open, delete, zip, the date, where am I); a thing named
    by part of its name, for jobs that always wait; requests that are no job (how-to questions, the past, negation,
    jobs we do not have, a folder that is not there); go=yes only when said; requests with no verb; names with filler
    words around them; find by name versus search inside."""
    FOLD = str.maketrans("çğıöşüÇĞİÖŞÜ", "cgiosuCGIOSU")
    out, C = [], rnd.choice
    def add(ents, say, line, loose=False):
        ents = list(ents); rnd.shuffle(ents); say = " ".join(say.split())
        if loose or copied_ok(line, say): out.append({"prompt": prompt(ents, say), "completion": " " + line + "\n"})
    def room(tr, exts=None):
        pool = names if tr else eng; ds = rnd.sample(pool, rnd.randint(1, 3)); fs = []
        for _ in range(rnd.randint(2, 4)):
            a, b = rnd.sample(pool, 2)
            fs.append(C([a, a, f"{a} {b}", f"{a}_{b}", f"{a}-{b}"]) + "." + C(exts or TEXT + ["pdf", "docx", "png", "mp3"]))
        return ds, fs, sorted({*(d + "/" for d in ds), *fs})
    stem = lambda x: x.rsplit(".", 1)[0]
    def ref(tr, x, case):                                    # an entry as typed: whole, without its extension, with an ending
        w = C([x, stem(x), stem(x)])
        return w + ek(rnd, w, case) if tr else C([x, stem(x), f"the {stem(x)} file"])
    def newname(tr):
        pool = names if tr else eng; k = rnd.choice([1, 2, 2, 3]); w = rnd.sample(pool, k)
        return " ".join(C([x, x[:1].upper() + x[1:]]) for x in w)
    pre = lambda tr: C(["", "", "", "abi ", "kanka ", "lütfen ", "bi ", "ya "]) if tr else C(["", "", "", "please ", "hey "])
    flat = lambda tr, s: s.translate(FOLD) if tr and rnd.random() < .3 else s      # only for lines that copy no words
    UP = {"to": ["bir üst klasöre", "üst klasöre", "bir üste", "yukarıdaki klasöre", "bir üst dizine"],
          "in": ["bir üst klasörde", "üst klasörde", "bir yukarıda", "yukarıdaki klasörde", "bir üst dizinde"],
          "obj": ["bir üst klasörü", "üst klasörü", "yukarıdaki klasörü", "üst dizini"],
          "en_to": ["one level up", "to the folder above", "up one folder", "into the parent folder"],
          "en_in": ["one level up", "in the folder above", "in the parent folder", "in the directory above"],
          "en": ["the folder above", "the parent folder", "the folder above this one", "the directory one level up"]}
    HOME = {"to": ["ana klasöre", "ana dizine", "ev dizinine", "home'a", "ev klasörüme", "home dizinine"],
            "in": ["ana klasörde", "ana dizinde", "ev dizininde", "home dizininde", "ev klasörümde"],
            "obj": ["ana klasörü", "ana dizini", "ev dizinimi", "home dizinini", "home klasörünü"],
            "en_to": ["to my home folder", "into the home directory", "to home"],
            "en_in": ["in my home folder", "in the home directory", "in my home directory"],
            "en": ["my home folder", "the home directory", "my home directory", "home"]}
    SMALL = {"date": ["hangi gündeyiz", "kaç yılındayız", "bugün ayın kaçı", "saat kaç", "vakit ne oldu", "ayın kaçındayız",
                      "hangi tarihteyiz", "tarihi göster", "saat kaç oldu ya", "bugün günlerden ne", "bugün ne günü",
                      "what time is it", "what's the date today", "what year is it", "is it monday today", "time please"],
             "where": ["nerdeyim", "neredeyim söylesene", "bu neresi", "bu neresi ya", "çalışma dizinim ne", "hangi klasördeyim",
                       "yerimi söyle", "şu an nerede çalışıyorum", "nerde olduğumu söyler misin", "burası neresi", "nerdeyim ben kayboldum",
                       "where am i", "which folder am i in", "what's the current path", "print the working directory"],
             "clear": ["ekranı temizle", "ortalık çok karışık, ekranı temizler misin", "her yer yazı oldu temizle", "terminali temizle",
                       "ekranı sil temizle", "clear the screen", "wipe the screen", "clean up this mess on the screen"],
             "back": ["geri dön", "önceki klasöre dön", "bir önceki yere dön", "geldiğim yere dön", "go back", "back to where i was",
                      "take me back to the last folder"]}
    VERB = {"edit": (["{x} düzenle", "{x} düzenlemek için aç", "{xde} düzeltme yapıcam", "{xe} bir şey ekleyeceğim, aç",
                      "{xde} bir yer yanlış, düzenle", "{xi} değiştirecem", "{xde} tutarı güncelleyeceğim", "{xi} düzenleyeyim aç"],
                     ["edit {x}", "i need to change something in {x}", "fix a line in {x}", "let me update {x}",
                      "open {x} so i can edit it", "i want to add a line to {x}"]),
            "open": (["{xi} aç", "{xi} bi açıver", "{xi} aç bakayım", "{xi} açar mısın", "{xi} açsana"],
                     ["open {x}", "bring up {x}", "double click {x}", "pull up {x}", "open up {x} for me"]),
            "trash": (["{xi} sil gitsin", "{xi} kaldır", "{xi} kaldır ortadan", "{xi} çöpe at", "{x} gereksiz, sil", "{xi} silebiliriz",
                       "{xi} sil artık"], ["get rid of {x}", "bin {x}", "delete {x}, we don't need it", "throw {x} in the trash"]),
            "zip": (["{xi} ziplermisin", "{xi} zipler misin", "{xi} sıkıştır", "{xi} arşivle", "{xi} zipleyiver"],
                    ["zip up {x}", "compress {x} for me", "make a zip of {x}"]),
            "read": (["{xi} oku", "{x} dosyasının içini göster", "{xde} ne yazıyor", "{x} dosyasında ne var"],
                     ["what does {x} say", "show me the text of {x}", "read {x} out"])}
    for i in range(n):
        tr = rnd.random() < .65; kind = i % 40; ds, fs, ents = room(tr); d = C(ds); x = C(fs); p = C(["..", "..", "..", "~", "~"])
        P = UP if p == ".." else HOME
        if kind < 5:                                            # one level up, or home
            job = C(["go", "go", "show", "show", "make-folder", "make-file", "find", "move", "copy"])
            if job == "go":
                say = C([f"{C(P['to'])} {C(['çık', 'geç', 'git', 'dön'])}"]) if tr else C([f"go {C(P['en_to'])}", f"take me {C(P['en_to'])}"] +
                      (["go up one folder", "go one level up", "cd up a level"] if p == ".." else ["go home", "take me home"]))
                add(ents, pre(tr) + flat(tr, say), f"go | to={p}")
            elif job == "show":
                say = C([f"{C(P['in'])} neler var", f"{C(P['in'])} ne var", f"{C(P['obj'])} listele", f"{C(P['obj'])} göster"]) if tr \
                      else C([f"what's in {C(P['en'])}", f"list {C(P['en'])}", f"show me {C(P['en'])}"])
                add(ents, pre(tr) + flat(tr, say), f"show | in={p}")
            elif job in ("make-folder", "make-file"):
                nm = newname(tr) + ("" if job == "make-folder" else "." + C(TEXT))
                thing = "klasör" if job == "make-folder" else "dosya"
                say = f"{C(P['in'])} {nm} {C(['adında', 'diye', 'isimli'])} {thing} {C(['aç', 'oluştur', 'yap'])}" if tr else \
                      f"make a {'folder' if job == 'make-folder' else 'file'} {C(P['en_in'])} called {nm}"
                add(ents, pre(tr) + say, f"make-folder | in={p} | name={nm} | go=no" if job == "make-folder" else f"make-file | in={p} | name={nm}")
            elif job == "find":
                w = C(names if tr else eng)
                say = f"{C(P['in'])} {w} {C(['isimli', 'adlı'])} dosyaları {C(['bul', 'ara'])}" if tr else f"find files named {w} {C(P['en_in'])}"
                add(ents, pre(tr) + say, f"find | name={w} | in={p}")
            else:
                say = f"{ref(tr, x, 'i')} {C(P['to'])} {'taşı' if job == 'move' else 'kopyala'}" if tr else f"{job} {x} {C(P['en_to'])}"
                add(ents, pre(tr) + flat(tr, say), f"{job} | what={x} | to={p}")
        elif kind < 19:                                         # jobs it declined, in everyday words
            job = C(["edit", "edit", "open", "open", "trash", "trash", "zip", "read", "date", "where", "clear", "back", "head", "tail", "show"])
            if job in SMALL:
                add(ents, pre(tr) + flat(tr, C(SMALL[job])), job); continue
            if job == "show":
                say = C([f"{d}{ek(rnd, d, 'de')} ne var", f"{d} klasöründe neler var", f"{d} içinde hangi dosyalar var"]) if tr else \
                      C([f"what's in {d}", f"what's inside the {d} folder", f"which files are in {d}"])
                add(ents, pre(tr) + flat(tr, say), f"show | in={d}"); continue
            if job in ("edit", "read", "head", "tail"):
                text = [f for f in fs if f.rsplit(".", 1)[1] in TEXT]
                if not text: continue
                x = C(text)
            if job in ("head", "tail"):
                k = C(["", "", str(rnd.randint(3, 30))]); first = job == "head"
                say = f"{C([x, stem(x)])} dosyasının {'ilk' if first else 'son'} {(k + ' ') if k else ''}satırları" if tr else \
                      f"{'first' if first else 'last'} {(k + ' ') if k else ''}lines of {x}"
                add(ents, pre(tr) + say, f"{job} | what={x}" + (f" | n={k}" if k else "")); continue
            if job == "zip" and rnd.random() < .5: x = d
            if job == "open" and rnd.random() < .3:
                x = C(fs); fs[fs.index(x)] = x = stem(x) + "." + C(["mp3", "m4a", "pdf", "mp4", "pptx"]); ents = sorted({*(e + "/" for e in ds), *fs})
            loose = job in ("open", "trash", "edit") and rnd.random() < .25
            if loose:                                           # named by one word of a longer name: these jobs always wait for Enter
                pool = names if tr else eng; a, b = rnd.sample(pool, 2)
                if any(fold(a) in fold(e) for e in ents): continue
                x = C([f"{b}_{a}", f"{a}_{b}", f"{b} {a}", f"{a}-v2"]) + "." + C(TEXT + ["pdf", "docx"]); ents.append(x); w = a
            tmpl = C(VERB[job][0 if tr else 1])
            base = w if loose else C([x, stem(x)])
            forms = {k: base + (ek(rnd, base, c) if tr and c else "") for k, c in (("x", ""), ("xi", "i"), ("xe", "e"), ("xde", "de"))}
            if not tr and loose: forms["x"] = "the " + w
            add(ents, pre(tr) + tmpl.format(**forms), f"{job} | what={x}", loose)
        elif kind < 25:                                         # no job: how-to, the past, negation, jobs we do not have, a folder that is not there
            pool = names if tr else eng; z = C([w for w in pool if not any(fold(w) in fold(e) for e in ents)][:50] or ["xyzzy"])
            TRN = [f"{d} klasörüne nasıl girerim", f"{x} nasıl silinir", "nasıl zip yapılır", "dosyanın ilk satırlarını nasıl görürüm",
                   f"dün {ref(tr, x, 'i')} sildim", f"{d} klasörünü az önce açtım", f"{ref(tr, x, 'i')} geçen hafta taşıdım", f"{x} dosyasını ben oluşturdum",
                   "tarihi söyleme biliyorum", "zipleme boşver", f"{ref(tr, x, 'i')} silme", f"{d}{ek(rnd, d, 'e')} girme", f"{ref(tr, x, 'e')} dokunma",
                   f"{ref(tr, x, 'i')} yazdır", f"{ref(tr, x, 'i')} pdf'e çevir", f"{ref(tr, x, 'i')} İngilizceye çevir", f"{x} içindeki kelimeleri say",
                   "şifremi göster", "oturumu kapat", "ekranı kilitle", "yazıları büyüt", "annemi ara", "yeni kullanıcı oluştur",
                   f"{ref(tr, x, 'i')} özetle", "tarayıcı geçmişini temizle", "bana bir site yap", f"{z} klasörüne gir", f"{z} klasöründe neler var",
                   f"{z} dosyasını sil", f"{z} dosyasını aç", "bugün nasılsın", "sağ ol kanka", "saate baktım sadece"]
            ENN = [f"how can i go to {d}", f"how do i delete {x}", "how would i get back to the previous folder", "how do i see the first lines of a file",
                   f"i zipped {d} on tuesday", f"i created {x} this morning", f"i already moved {x}", f"i deleted {x} yesterday",
                   "don't tell me the date, i know it", f"do not open {x}", f"never mind, don't delete {x}", f"leave {d} alone",
                   f"print {x}", f"convert {x} to pdf", f"translate {x} into french", f"transcribe {x}", f"count the words in {x}",
                   f"sort the lines in {x}", f"replace the old name with the new one in {x}", "clear my browser history", "what's my password",
                   "log me out", "lock the screen", "make the text bigger", "call the plumber", "make me a website", "create a new user",
                   f"summarise {x} for me", f"go into the {z} folder", f"what's inside the {z} folder", f"delete {z}.pdf", f"open {z}",
                   "how's your day", "thanks, that's all", "i was just looking at the time, nothing else"]
            add(ents, pre(tr) + C(TRN if tr else ENN), "none")
        elif kind < 29:                                         # go=yes only when the sentence says to go in
            nm = newname(tr); go = rnd.random() < .4; place = C([d, d, "."])
            if tr:
                where = "" if place == "." else C([f"{d} içinde ", f"{d}{ek(rnd, d, 'de')} ", f"{d} klasörünün içine "])
                say = where + f"{nm} {C(['adında', 'diye', 'isimli'])} klasör {C(['aç', 'oluştur', 'yap', 'açar mısın'])}" + \
                      (C([" ve içine gir", " sonra içine geç", ", içine de gir", " oraya da gir"]) if go else "")
            else:
                say = f"create a folder called {nm}" + ("" if place == "." else C([f" inside the {d} folder", f" in {d}", f" under {d}"])) + \
                      (C([" and go into it", " then cd into it", " and take me there"]) if go else "")
            add(ents, pre(tr) + say, f"make-folder | in={place} | name={nm} | go={'yes' if go else 'no'}")
        elif kind < 32:                                         # no verb at all
            nm = newname(tr); f_ = rnd.random() < .5; nmx = nm + ("." + C(TEXT) if f_ and rnd.random() < .6 else ""); place = C([d, "."])
            if tr:
                say = (f"{d} içine " if place == d else "") + f"{nmx} {C(['diye', 'adında', 'isimli'])} {'bir dosya' if f_ else 'bir klasör'} {C(['lütfen', 'rica etsem', ''])}"
            else:
                say = f"{'a file' if f_ else 'a folder'} called {nmx}" + (f" in {d}" if place == d else "") + C([" please", "", " thanks"])
            add(ents, say, f"make-file | in={place} | name={nmx}" if f_ else f"make-folder | in={place} | name={nmx} | go=no")
        elif kind < 37:                                         # a new name with filler words around it
            nm = newname(tr); f_ = rnd.random() < .3; nmx = nm + ("." + C(TEXT) if f_ else "")
            if tr:
                say = C([f"klasör adı {nm}", f"şuraya {nm} diye klasör aç", f"bi klasör aç adı {nm} olsun", f"yeni klasör lazım, adı {nm}",
                         f"bi klasör aç adını {nm} koy", f"{nm} isimli klasör açsana şuraya"]) if not f_ else \
                      C([f"şuraya {nmx} diye dosya aç", f"bi dosya oluştur adı {nmx} olsun", f"dosya adı {nmx}, oluştur"])
            else:
                say = C([f"make a folder caled {nm}", f"creat a folder called {nm} pls", f"make a folder, call it {nm}",
                         f"new folder, name it {nm}", f"folder name: {nm}, create it"]) if not f_ else \
                      C([f"{nmx}, make it", f"new file: {nmx} please", f"make a file caled {nmx}"])
            add(ents, pre(tr) + say, f"make-file | in=. | name={nmx}" if f_ else f"make-folder | in=. | name={nm} | go=no")
        else:                                                   # find by name, or search inside
            w = C(names if tr else eng); byname = rnd.random() < .5; place = C([".", ".", d])
            loc = "" if place == "." else (f"{d} içinde " if tr else f" in {d}")
            if byname:
                say = loc + C([f"{w} isimli dosyaları ara", f"{w} adlı dosyayı bul", f"{w} isimli klasörü bul"]) if tr else \
                      C([f"look for a folder called {w}", f"find the file named {w}", f"where is the thing called {w}"]) + loc
                add(ents, pre(tr) + say, f"find | name={w} | in={place}")
            else:
                say = loc + C([f"{w} yazan yerleri bul", f"{w} geçen dosyaları bul", f"{w} kelimesi geçen dosyaları ara"]) if tr else \
                      C([f"find where it says {w}", f"which files mention {w}", f"search the text for {w}"]) + loc
                add(ents, pre(tr) + say, f"search | text={w} | in={place}")
    return out

def massive(src, out, n_none=2000):
    """MASSIVE 1.1 tr-TR (Amazon, CC BY 4.0): people's own Turkish for "what time / what day is it" -> date, and
    requests to a voice assistant that are no job here -> none. Written as rows with a made-up folder list."""
    import random; rnd = random.Random(17)
    rows = [json.loads(l) for l in open(src, encoding="utf-8")]
    OK = {"bugün", "bugünün", "şimdi", "şu an", "şu anki", "bugünkü", "günün", "şuan"}
    NO = ("değiştir", "ayarla", "çalar", "alarm", "kur ", "dilim", "güneş", "hatırlat", "kaç gün", "kaç saat", "ne zaman", "yarın", "dün")
    date = sorted({r["utt"] for r in rows if r["intent"] == "datetime_query" and not any(w in r["utt"] for w in NO)
                   and all(s.split(":")[0].strip(" [") in ("date", "time") and s.split(":")[1].split("]")[0].strip() in OK
                           for s in r["annot_utt"].split("[")[1:])})
    date = [d for d in date if d not in {"ben ne kadar geç kaldım", "benim saatim ol", "bugün", "bugün ne var", "saatin var mı", "zaman",
            "bulunduğum yer için saat şu anda doğru mu", "lütfen beni saat konusunda uyar", "mevcut yerel zamanı ve zaman dililmini ara",
            "saat zamanı", "mevcut tarih saat grubu hangisi", "halen öğleden sonra mı"} and not d.startswith(("elli ", "yüz "))]   # read one by one
    SAFE = {"weather", "qa", "general", "news", "recommendation", "transport", "social", "alarm", "music", "takeaway", "cooking", "calendar", "play"}
    BAD = ("dosya", "klasör", "liste", "not ", "notu", "sil", "kopyala", "taşı", "kaydet", "saat kaç", "tarih")
    none = sorted({r["utt"] for r in rows if r["scenario"] in SAFE and not any(w in r["utt"] for w in BAD)})
    none = rnd.sample(none, min(n_none, len(none)))
    def ents():
        ds = rnd.sample(TR, rnd.randint(1, 3)); return sorted({*(d + "/" for d in ds), *(w + "." + rnd.choice(TEXT) for w in rnd.sample(TR, 2))})
    with open(out, "w", encoding="utf-8") as f:
        for say, line in [(s, "date") for s in date for _ in range(2)] + [(s, "none") for s in none]:
            e = ents(); rnd.shuffle(e)
            f.write(json.dumps({"prompt": prompt(e, " ".join(say.split())), "completion": " " + line + "\n"}, ensure_ascii=False) + "\n")
    print(json.dumps({"date_sentences": len(date), "none_sentences": len(none)}))

def mix(out_dir, seeds, *parts):
    """On the Mac: teacher rows + the template seeds -> train/valid. Any sentence of either exam is dropped, compared
    with Turkish letters folded and case ignored, whatever its folder list."""
    from pathlib import Path
    here = Path(__file__).parent
    exam = [json.loads(l) for f in sorted(here.glob("eval*.jsonl")) for l in open(f)]   # every exam, the hard one too
    import os                                            # HOLD=a.jsonl:b.jsonl: more sets kept out the same way (a dev set)
    exam += [json.loads(l) for f in filter(None, os.environ.get("HOLD", "").split(":")) for l in open(f)]
    toks = lambda s: {t for t in re.split(r"[ /._'-]+", fold(s).lower()) if len(t) >= 3}
    norm = lambda s: " ".join(re.findall(r"\w+", fold(s)))
    held = {norm(x["say"]) for x in exam}
    words = lambda s: set(norm(s).split())
    ex_words = [words(x["say"]) for x in exam]
    def near(s):                                             # most of an exam sentence's words, in a sentence of about its length
        w = words(s)
        return len(w) >= 3 and any(len(w & e) / len(w | e) >= .75 for e in ex_words if len(e) >= 3)
    seen_in_exam = set().union(*(toks(x["say"] + " " + " ".join(x["entries"])) for x in exam))
    big = lambda f: [w for w in open(here / f, encoding="utf-8").read().split("\n") if w and not w.startswith("#")]
    import random as _r                                   # round 7: thousands of words and made-up ones, not 146
    names = [w for w in TR + big("words-tr.txt") + made_up(_r.Random(11), 1500, True) if not toks(w) & seen_in_exam]   # the exam's own names stay unseen
    sys.path.insert(0, str(here)); from gen import WORDS
    eng = [w for w in WORDS + big("words-en.txt") + made_up(_r.Random(12), 500, False) if not toks(w) & seen_in_exam]
    rows, seen, dropped, rnd = [], set(), 0, __import__("random").Random(7)
    for f in (seeds, *parts, None):
        for r0 in (map(json.loads, open(f)) if f else paths(rnd, names, 1500) + r3(rnd, names, eng) + r4(rnd, names, eng) + r5(rnd, names, eng, 1500) + r7(rnd, names, eng) + r8(rnd, names, eng)):
            for r in [r0] + ([turkish_names(r0, rnd, names)] if f not in (seeds, None) else []):   # teacher rows also come back with Turkish names
                if not r: continue
                say = parse(r)[1]
                if norm(say) in held or near(say): dropped += 1; continue
                k = (fold(say), r["prompt"].rsplit("\nsay: ", 1)[0])
                if k in seen: continue
                seen.add(k); rows.append({"prompt": r["prompt"], "completion": r["completion"]})
    rnd.shuffle(rows); cut = len(rows) // 25
    Path(out_dir).mkdir(parents=True, exist_ok=True)
    for name, part in (("valid", rows[:cut]), ("train", rows[cut:])):
        (Path(out_dir) / f"{name}.jsonl").write_text("".join(json.dumps(x, ensure_ascii=False) + "\n" for x in part))
    print(json.dumps({"train": len(rows) - cut, "valid": cut, "dropped_exam_sentences": dropped, "turkish_names": len(names), "english_names": len(eng)}))

def check():                                       # the pure parts, without a GPU
    e, s, l = parse({"prompt": "here:\nFoto-Arsiv/\nözet.csv\nsay: go into foto-arsiv\ndo:", "completion": " go | to=Foto-Arsiv\n"})
    assert (e, s, l) == (["Foto-Arsiv/", "özet.csv"], "go into foto-arsiv", "go | to=Foto-Arsiv")
    assert copied_ok(l, "fotoarsiv'e gir") is False and copied_ok(l, "foto-arsiv'e gir") and copied_ok(l, "FOTO-ARSIVe git")
    assert copied_ok("head | what=özet.csv | n=7", "ozet.csv ilk 7 satir") and not copied_ok("head | what=özet.csv | n=7", "özet ilk yedi satır")
    assert copied_ok("make-folder | in=. | name=deneme2 | go=no", "deneme2 diye klasör aç")
    assert not copied_ok("make-folder | in=. | name=deneme2 | go=no", "Deneme2 klasörü aç")
    for l in ["make-folder | in=docs | name=x y | go=yes", "head | what=a.txt", "search | text=hata | what=a.log", "find | name=plan | in=.", "back"]:
        assert gloss(l)
    import random; rnd = random.Random(1)
    for _ in range(50):                            # Turkish names: the answer always copies the list, new names stay exact
        r = turkish_names({"prompt": "here:\nreports/\nnotes.txt\nsay: rename notes.txt in reports to plans.md\ndo:",
                           "completion": " rename | what=notes.txt | name=plans.md\n"}, rnd)
        e2, s2, l2 = parse(r); k2, f2 = fields(l2)
        assert f2["what"] in e2 and f2["name"] in s2 and "reports" not in r["prompt"] and "notes" not in l2, r
    r = turkish_names({"prompt": "here:\nreports/\nsay: go to my downloads\ndo:", "completion": " go | to=~/Downloads\n"}, random.Random(4))
    assert r["completion"] in (" go | to=~/Downloads\n", " go | to=Downloads\n") and ("~" in r["completion"] or "Downloads/" in r["prompt"]), r
    sys.path.insert(0, __file__.rsplit("/", 1)[0]); from gen import WORDS
    for r in r3(random.Random(2), TR, WORDS, 440):            # round 3: copied values are in the sentence, a typed path is first
        e3, s3, l3 = parse(r); k3, f3 = fields(l3)
        assert copied_ok(l3, s3) and s3 == s3.strip() and "  " not in s3, r
        p3 = f3.get("what", f3.get("to", f3.get("in", "")))
        if p3.startswith(("~/", "/")) and k3 not in ("make-folder", "make-file", "move", "copy"):
            assert e3[0].rstrip("/") == p3 or (k3 == "go" and e3[0].rsplit("/", 1)[0] == p3), r
    rows4 = r4(random.Random(3), TR, WORDS, 400) + r5(random.Random(4), TR, WORDS, 400)               # round 4: copied values are in the sentence, the answer names a listed entry
    assert len(rows4) > 300, len(rows4)
    for r in rows4:
        e4, s4, l4 = parse(r); k4, f4 = fields(l4)
        assert l4 == "none" or copied_ok(l4, s4), r
        for key in ("what", "in", "to"):
            v = f4.get(key)
            if v and v != "." and not v.startswith("~"): assert v in [x.rstrip("/") for x in e4], r   # ~/Desktop is a fixed place
        assert ek(random.Random(0), "proje", "e") in ("'ye", " e") and ek(random.Random(0), "eylül", "i") in ("'ü", "'u", " ü", " u", "")
    for r in r7(random.Random(5), TR, WORDS, 600):                 # round 7: copied whole, an entry is listed
        e7, s7, l7 = parse(r); k7, f7 = fields(l7)
        assert copied_ok(l7, s7), r
        for key in ("what", "to"):
            if f7.get(key) and not f7[key].startswith("~"): assert f7[key] in [x.rstrip("/") for x in e7], r
    rows8 = r8(random.Random(6), TR, WORDS, 2000)               # round 8: copied values in the sentence, up and home said in words
    assert len(rows8) > 1600, len(rows8)
    for r in rows8:
        e8, s8, l8 = parse(r); k8, f8 = fields(l8)
        if f8.get("to") == ".." or f8.get("in") == "..": assert any(w in fold(s8) for w in ("ust", "yukari", "above", "up", "parent")), r
        if "~" in (f8.get("to"), f8.get("in")): assert any(w in fold(s8) for w in ("ana ", "ev ", "home")), r
        for key in ("name", "text", "n"): assert key not in f8 or f8[key] in s8, r
        if k8 == "make-folder" and f8["go"] == "yes": assert any(w in fold(s8) for w in ("gir", "gec", "into", "there")), r
    assert plural_poss("kayıt") == "kayıtları" and plural_poss("görsel") == "görselleri" and len(made_up(random.Random(1), 50, True)) > 40
    assert "Turkish" in ask_variants(e, s, "none")[1]["content"] and "deneme2" in ask_variants([], "x", "make-folder | in=. | name=deneme2 | go=no")[1]["content"]
    print("ok")

if __name__ == "__main__":
    if sys.argv[1:] == ["--check"]: check()
    elif sys.argv[1:2] == ["--mix"]: mix(*sys.argv[2:])
    elif sys.argv[1:2] == ["--massive"]: massive(*sys.argv[2:])
    else: main(*sys.argv[1:])
