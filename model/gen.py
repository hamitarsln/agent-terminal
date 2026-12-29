"""Training data for the terminal model: English sentences, a random folder state each, and the one answer line the
terminal parses (agent-terminal.zsh, _at_ask_ollama). Also folds in labelled usage from data/usage-labelled.jsonl.
Never emits a sentence of eval.jsonl.  Usage: python gen.py [count]"""
import json, random, re, sys
from pathlib import Path

HERE = Path(__file__).parent
rnd = random.Random(7)

def prompt(entries, say):                      # the terminal builds the same text for agent-terminal models
    return "here:\n" + ("\n".join(entries) or "(nothing)") + "\nsay: " + say + "\ndo:"

WORDS = """alpha beta reports invoices clients drafts assets scripts backup archive designs logos recipes travel
family taxes q1 q2 q3 2023 2024 2025 notes ideas project website app server data exports imports photos videos music
books papers slides budget plans meeting minutes research thesis homework work personal misc tmp scratch build dist
lib docs config fonts icons samples tests specs mockups screenshots wallpapers podcasts receipts contracts letters""".split()
EXTS = "txt md pdf png jpg csv json js py html css docx xlsx mp3 mov zip log yaml tar.gz tgz".split()

def name(words=None):
    k = words or rnd.choice([1, 1, 1, 2, 2, 3])
    return " ".join(rnd.sample(WORDS, k))
def fname():
    base = rnd.choice(WORDS) if rnd.random() < .7 else name(2)
    return f"{base}.{rnd.choice(EXTS)}"

def state():
    dirs = rnd.sample(WORDS, rnd.randint(0, 5))
    files = [fname() for _ in range(rnd.randint(0, 5))]
    nested = [f"{d}/{fname()}" for d in dirs if rnd.random() < .4]
    entries = [d + "/" for d in dirs] + files + nested
    rnd.shuffle(entries)
    return dirs, files + nested, entries

PLEASE = ["", "", "", "please ", "can you ", "could you ", "hey ", "pls ", "i want to ", "i'd like to ", "quickly ", "now "]
AFTER = ["", "", "", " please", " thanks", " for me", " now", "!", "."]
def polite(s): return (rnd.choice(PLEASE) + s + rnd.choice(AFTER)).strip()

def typo(s, line):                             # now and then one slip, never inside a name the answer copies
    if rnd.random() > .12: return s
    words = s.split(" ")
    i = rnd.randrange(len(words))
    w = words[i]
    if len(w) > 3 and w.isalpha() and w not in re.split(r"[ =|/.]+", line):
        j = rnd.randrange(1, len(w) - 1)
        words[i] = w[:j] + w[j + 1:] if rnd.random() < .5 else w[:j] + w[j] + w[j:]
    return " ".join(words)

SPECIAL = {"..": ["one level up", "the parent folder", "up a level", "the folder above"],
           "~": ["home", "my home folder", "the home directory"],
           "~/Desktop": ["the desktop", "my desktop"], "~/Documents": ["documents", "my documents"],
           "~/Downloads": ["downloads", "my downloads", "the downloads folder"]}

def make_folder(dirs, files):
    n = name(); go = rnd.random() < .3; place = "."
    if dirs and rnd.random() < .4: place = rnd.choice(dirs)
    verb = rnd.choice(["make", "create", "add", "set up", "new", "mkdir"])
    core = rnd.choice([f"{verb} a folder called {n}", f"{verb} a new folder named {n}", f"{verb} a directory called {n}",
                       f"{verb} folder {n}", f"{verb} a {n} folder", f"i need a folder named {n}", f"new folder {n}"])
    if place != ".": core += " " + rnd.choice(["in", "inside", "under", "within"]) + " " + place
    if go: core += rnd.choice([" and go into it", " and open it", " and cd into it", " then go there", " and move into it"])
    return core, f"make-folder | in={place} | name={n} | go={'yes' if go else 'no'}"

def make_file(dirs, files):
    n = fname() if rnd.random() < .85 else name(1); place = "."
    if dirs and rnd.random() < .35: place = rnd.choice(dirs)
    core = rnd.choice([f"create an empty file called {n}", f"make a file named {n}", f"touch {n}", f"new file {n}",
                       f"add an empty file {n}", f"create a blank file named {n}", f"make a new file called {n}"])
    if place != ".": core += " " + rnd.choice(["in", "inside", "under"]) + " " + place
    return core, f"make-file | in={place} | name={n}"

def go(dirs, files):
    if dirs and rnd.random() < .7:
        d = rnd.choice(dirs)
        core = rnd.choice([f"go to {d}", f"go into {d}", f"cd {d}", f"cd into {d}", f"take me to {d}", f"switch to {d}",
                           f"enter the {d} folder", f"move into {d}", f"go inside {d}"])
        return core, f"go | to={d}"
    p = rnd.choice(list(SPECIAL)); phrase = rnd.choice(SPECIAL[p])
    return rnd.choice([f"go to {phrase}", f"take me to {phrase}", f"cd to {phrase}", f"go {phrase}" if p in ("..", "~") else f"go to {phrase}"]), f"go | to={p}"

def show(dirs, files):
    r = rnd.random()
    if dirs and r < .6:
        d = rnd.choice(dirs)
        return rnd.choice([f"what is in {d}", f"list {d}", f"show me what's in {d}", f"list the files in {d}",
                           f"what's inside {d}", f"show the contents of {d}"]), f"show | in={d}"
    if r < .85:
        return rnd.choice(["what's here", "list the files here", "show me what is in this folder", "what is in here",
                           "list this folder", "show everything here"]), "show | in=."
    p = rnd.choice(["~/Desktop", "~/Documents", "~/Downloads"]); phrase = rnd.choice(SPECIAL[p])
    return rnd.choice([f"what is on {phrase}", f"list {phrase}", f"show me {phrase}"]), f"show | in={p}"

def pick(dirs, files, want_dir=None):
    pool = [d for d in dirs] if want_dir else (files + dirs if want_dir is None else files)
    return rnd.choice(pool) if pool else None

def said(entry): return entry.split("/")[-1]    # a nested file is named by its own name

def open_(dirs, files):
    e = pick(dirs, files)
    if not e: return None
    w = said(e)
    core = rnd.choice([f"open {w}", f"open {w} in its app", f"show {w} in finder" if e in dirs else f"open the file {w}",
                       f"launch {w}", f"open up {w}"])
    return core, f"open | what={e}"

def trash(dirs, files):
    e = pick(dirs, files)
    if not e: return None
    w = said(e)
    core = rnd.choice([f"delete {w}", f"remove {w}", f"trash {w}", f"throw away {w}", f"get rid of {w}",
                       f"move {w} to the trash", f"bin {w}", f"delete the {w} folder" if e in dirs else f"delete the file {w}"])
    return core, f"trash | what={e}"

def rename(dirs, files):
    e = pick(dirs, files)
    if not e: return None
    w = said(e); n = (fname() if "." in w else name(rnd.choice([1, 1, 2])))
    core = rnd.choice([f"rename {w} to {n}", f"change the name of {w} to {n}", f"call {w} {n} instead",
                       f"rename {w} as {n}", f"{w} should be named {n}"])
    return core, f"rename | what={e} | name={n}"

def move_copy(kind):
    def f(dirs, files):
        if not dirs: return None
        e = pick(dirs, files); d = rnd.choice(dirs)
        if not e or e == d or e.startswith(d + "/"): return None
        w = said(e)
        if kind == "move":
            core = rnd.choice([f"move {w} into {d}", f"move {w} to {d}", f"put {w} in {d}", f"move {w} over to {d}"])
        else:
            core = rnd.choice([f"copy {w} to {d}", f"copy {w} into {d}", f"duplicate {w} into {d}", f"make a copy of {w} in {d}"])
        return core, f"{kind} | what={e} | to={d}"
    return f

def clear(dirs, files):
    return rnd.choice(["clear the screen", "clear", "clear the terminal", "clean the screen", "wipe the screen",
                       "clear all this text", "empty the screen", "reset the screen"]), "clear"

def none(dirs, files):
    e = said(rnd.choice(files + dirs)) if files + dirs else fname()
    return rnd.choice([
        f"don't delete {e}", f"do not move {e}", f"never rename {e}", f"leave {e} alone", f"i already deleted {e}",
        f"i moved {e} yesterday", f"where did {e} come from", f"how big is {e}", f"who made {e}",
        "how do i delete a file", "what does mkdir do", "how do i rename things", "hi", "hello there",
        "thank you", "you are great", "what's the weather today", "git status", "git commit everything", "npm install",
        f"don't zip {e}", f"never edit {e}", "how do i use grep", "what does tar do", "explain the find command",
        "run the build", "start the server", "push to github", "install python", "update my mac", "tell me a story",
        "what can you do", "open google", "send an email to my boss", "what is 2 plus 2", "play some music",
    ]), "none"

# The common terminal commands (pwd, whoami, date, cd -, cat, head, tail, grep, find, tar, nano): code builds each line.
def fixed(kind, phrases):
    return lambda dirs, files: (rnd.choice(phrases), kind)

where = fixed("where", ["where am i", "what folder am i in", "print the working directory", "pwd", "which directory is this",
                        "show me the current path", "what's the current directory", "what is the full path of this folder"])
whoami = fixed("whoami", ["who am i", "whoami", "which user am i", "what user is logged in", "what's my username",
                          "which account is this"])
date = fixed("date", ["what time is it", "what's the date", "show the date", "date", "what day is it today", "tell me the time",
                      "current date and time", "what's the time now"])
back = fixed("back", ["go back to the previous folder", "back to where i was before", "cd -", "return to the last directory",
                      "go back to the folder i was in", "previous directory please", "take me back to the last folder"])

def a_file(files, ends=None):
    pool = [f for f in files if not ends or f.lower().endswith(ends)]
    return rnd.choice(pool) if pool else None

def read(dirs, files):
    e = a_file(files)
    if not e: return None
    w = said(e)
    return rnd.choice([f"show me {w}", f"read {w}", f"cat {w}", f"what's in {w}", f"print {w}", f"display the contents of {w}",
                       f"show the contents of {w}", f"what does {w} say"]), f"read | what={e}"

def head_tail(kind):
    def f(dirs, files):
        e = a_file(files)
        if not e: return None
        w = said(e); n = rnd.choice([3, 5, 10, 15, 20, 50])
        first, end = ("first", "beginning") if kind == "head" else ("last", "end")
        if rnd.random() < .6:
            return rnd.choice([f"show the {first} {n} lines of {w}", f"{first} {n} lines of {w}", f"{kind} -n {n} {w}",
                               f"print the {first} {n} lines in {w}", f"give me the {first} {n} lines of {w}"]), f"{kind} | what={e} | n={n}"
        return rnd.choice([f"{kind} {w}", f"show the {end} of {w}", f"the {first} lines of {w}", f"peek at the {end} of {w}"]), f"{kind} | what={e}"
    return f

def search(dirs, files):
    t = name(rnd.choice([1, 1, 2]))
    r = rnd.random()
    if dirs and r < .45:
        d = rnd.choice(dirs)
        return rnd.choice([f"search for {t} in {d}", f"grep {t} in {d}", f"look for {t} inside {d}", f"which files in {d} mention {t}",
                           f"find the text {t} in {d}"]), f"search | text={t} | in={d}"
    e = a_file(files)
    if e and r < .75:
        w = said(e)
        return rnd.choice([f"search {w} for {t}", f"grep {t} in {w}", f"find the word {t} in {w}", f"does {w} mention {t}",
                           f"look for {t} in {w}"]), f"search | text={t} | what={e}"
    return rnd.choice([f"search for {t}", f"grep {t}", f"which files mention {t}", f"find the word {t} in these files",
                       f"look for the text {t} here"]), f"search | text={t} | in=."

def find(dirs, files):
    n = name(rnd.choice([1, 1, 2]))
    if dirs and rnd.random() < .4:
        d = rnd.choice(dirs)
        return rnd.choice([f"find {n} in {d}", f"find files named {n} in {d}", f"locate {n} inside {d}",
                           f"search {d} for a file called {n}"]), f"find | name={n} | in={d}"
    return rnd.choice([f"find {n}", f"find files named {n}", f"where is {n}", f"locate {n}", f"search for a file called {n}",
                       f"find anything named {n}"]), f"find | name={n} | in=."

def zip_(dirs, files):
    e = pick(dirs, [f for f in files if not f.endswith((".zip", ".tar.gz", ".tgz"))])
    if not e: return None
    w = said(e)
    return rnd.choice([f"zip {w}", f"compress {w}", f"make a tarball of {w}", f"pack {w} into an archive", f"archive {w}",
                       f"tar up {w}"]), f"zip | what={e}"

def unzip(dirs, files):
    e = a_file(files, (".zip", ".tar.gz", ".tgz"))
    if not e: return None
    w = said(e)
    return rnd.choice([f"unzip {w}", f"extract {w}", f"unpack {w}", f"decompress {w}", f"open up the archive {w}"]), f"unzip | what={e}"

def edit(dirs, files):
    e = a_file(files)
    if not e: return None
    w = said(e)
    return rnd.choice([f"edit {w}", f"nano {w}", f"open {w} in nano", f"change the text in {w}", f"edit the file {w}",
                       f"let me edit {w}"]), f"edit | what={e}"

JOBS = [(make_folder, 14), (make_file, 11), (go, 11), (show, 9), (open_, 8), (trash, 9), (rename, 8),
        (move_copy("move"), 7), (move_copy("copy"), 6), (clear, 4), (none, 13),
        (where, 3), (whoami, 2), (date, 3), (back, 3), (read, 6), (head_tail("head"), 4), (head_tail("tail"), 4),
        (search, 6), (find, 6), (zip_, 4), (unzip, 4), (edit, 4)]

def main(count, seeds=None):
    held = {json.loads(l)["say"].lower() for f in HERE.glob("eval*.jsonl") for l in f.read_text().splitlines()}   # every exam
    out, seen = [], set()
    fns = [f for f, w in JOBS for _ in range(w)]
    while len(out) < count:
        dirs, files, entries = state()
        r = rnd.choice(fns)(dirs, files)
        if not r: continue
        core, line = r
        say = typo(polite(core), line) if line != "none" or rnd.random() < .5 else core
        if say.lower() in held or (say, tuple(entries)) in seen: continue
        seen.add((say, tuple(entries)))
        out.append({"prompt": prompt(entries, say), "completion": " " + line + "\n"})
    if seeds:                                                # for the teacher on GCP: synthetic rows only, never usage
        Path(seeds).write_text("".join(json.dumps(x) + "\n" for x in out)); print(f"seeds {len(out)}"); return
    usage = HERE / "data" / "usage-labelled.jsonl"          # what real use taught, each example three times
    extra = [json.loads(l) for l in usage.read_text().splitlines()] if usage.exists() else []
    extra = [{"prompt": prompt(x["entries"], x["say"]), "completion": " " + x["line"] + "\n"} for x in extra
             if x["say"].lower() not in held]
    rows = out + extra * 3
    rnd.shuffle(rows)
    (HERE / "data").mkdir(exist_ok=True)
    cut = max(50, len(rows) // 25)
    for part, data in (("valid", rows[:cut]), ("train", rows[cut:])):
        (HERE / "data" / f"{part}.jsonl").write_text("".join(json.dumps(x) + "\n" for x in data))
    print(f"train {len(rows) - cut}, valid {cut}, from usage {len(extra)}")

if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 6000, sys.argv[2] if len(sys.argv) > 2 else None)
