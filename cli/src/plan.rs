//! One sentence to one command. The model on this machine never writes a command: it picks a job from the
//! table, a folder or file that exists, and the words of the sentence that are a new name. Code checks every
//! pick against what was offered and builds the command for the shell, so no command, path, flag or name can be
//! invented.

use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::time::Instant;

/// The jobs, in the order the model is shown them: name, the parts of its answer line, what it is for.
pub const JOBS: [(&str, &str, &str); 23] = [
    ("make-folder", " | in=FOLDER | name=WORDS | go=yes or no", "Create a new folder (klasor ac, klasor olustur, yeni klasor)"),
    ("make-file", " | in=FOLDER | name=WORDS", "Create a new empty file (dosya olustur, dosya ac)"),
    ("go", " | to=FOLDER", "Go into a folder that already exists, and nothing else (git, gir, gec, cik, don)"),
    ("show", " | in=FOLDER", "List the files and folders inside a folder (neler var, icindekileri goster, listele)"),
    ("open", " | what=ENTRY", "Open a file or folder that exists in its app or in Finder"),
    ("trash", " | what=ENTRY", "Delete or remove a file or folder that exists (sil, kaldir, cope at: cop is the trash)"),
    ("rename", " | what=ENTRY | name=WORDS", "Give a file or folder that exists a new name (adini degistir, adini ... yap)"),
    ("move", " | what=ENTRY | to=FOLDER", "Move a file or folder that exists into another folder (tasi)"),
    ("copy", " | what=ENTRY | to=FOLDER", "Copy a file or folder that exists into another folder (kopyala)"),
    ("clear", "", "Clear the terminal screen (temizle, ekrani temizle, terminali temizle, clear)"),
    ("where", "", "Say which folder this is, the full path (pwd, where am I, hangi klasordeyim)"),
    ("whoami", "", "Say which user is logged in (whoami, who am I)"),
    ("date", "", "Say the date and the time now (date, saat kac, bugun gunlerden ne)"),
    ("back", "", "Go back to the folder you were in before this one (cd -, onceki klasore don)"),
    ("read", " | what=ENTRY", "Show the text inside a file that exists (cat, read, icini goster, oku)"),
    ("head", " | what=ENTRY | n=NUMBER if the request gives one", "Show the first lines of a file that exists (head, ilk satirlar)"),
    ("tail", " | what=ENTRY | n=NUMBER if the request gives one", "Show the last lines of a file that exists (tail, son satirlar)"),
    ("search", " | text=WORDS | in=FOLDER (or what=ENTRY for one file)", "Search for words inside files (grep, ara, icinde ... gecen)"),
    ("find", " | name=WORDS | in=FOLDER", "Find files or folders by their name (find, bul, nerede)"),
    ("zip", " | what=ENTRY", "Pack a file or folder that exists into a .tar.gz archive (tar, zip, compress, sikistir)"),
    ("unzip", " | what=ENTRY", "Unpack a .tar.gz, .tgz, .tar or .zip archive that exists (extract, unzip, arsivi ac)"),
    ("edit", " | what=ENTRY", "Edit a file that exists in the terminal editor (nano, duzenle)"),
    ("none", "", "Anything else: a question, a chat, a sentence that says NOT to do something or only tells what happened, or a job for another program such as git, npm or node"),
];

/// Jobs that run without asking by default: those that change nothing that exists.
pub const AUTO: [&str; 15] = ["make-folder", "make-file", "go", "show", "clear", "where", "whoami", "date", "back", "read", "head", "tail", "search", "find", "zip"];

const PROMPT_REST: &str = "\nFOLDER: a folder that already exists, copied from the list. Or . for the current folder, also when the request names no folder. Or .. for the folder above (ust klasor, yukari, geri), ~ for home (ana klasor, ana dizin), ~/Desktop, ~/Documents, ~/Downloads.\nENTRY: a file or folder that already exists, copied from the list.\nWORDS: the words of the request that are the new name, copied as typed, without words such as klasor, dosya, folder, file, named, called, diye, adinda.\ngo=yes only if the request also asks to go into the new folder.\n\nExamples. What exists here:\nsrc/\ndocs/\ndocs/plan.md\nRequest: srcnin icinde api routes klasoru ac oraya git\nmake-folder | in=src | name=api routes | go=yes\nRequest: docs klasorune gec\ngo | to=docs\nRequest: create a file named index.html in src\nmake-file | in=src | name=index.html\nRequest: taslaklar diye klasor ac\nmake-folder | in=. | name=taslaklar | go=no\nRequest: make a file called ideas.txt\nmake-file | in=. | name=ideas.txt\nRequest: plan dosyasini sil\ntrash | what=docs/plan.md\nRequest: docs klasorunu sil\ntrash | what=docs\nRequest: docs klasorunun adini belgeler yap\nrename | what=docs | name=belgeler\nRequest: plan.md yi srcye tasi\nmove | what=docs/plan.md | to=src\nRequest: masaustune git\ngo | to=~/Desktop\nRequest: find plan in docs\nfind | name=plan | in=docs\nRequest: search for budget in docs\nsearch | text=budget | in=docs\nRequest: show the first 5 lines of plan.md\nhead | what=docs/plan.md | n=5\nRequest: where am i\nwhere\nRequest: burada neler var\nshow | in=.\nRequest: git loguna bak\nnone\nRequest: docs klasorune dokunma\nnone\nRequest: do not move plan.md\nnone\nRequest: src klasorunu dun tasidim\nnone\nRequest: tell me a joke\nnone\n\nNow this one. What exists here:\n";

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Shell { Posix, PowerShell }

pub struct Ctx {
    pub home: String,       // with / between folders
    pub model: String,
    pub shell: Shell,
    pub auto: Vec<String>,
    pub never: Vec<String>,
    pub join: String,       // "agent backend" becomes agent-backend
}

/// What one sentence came to. `runs`: 0 the line waits for Enter, 1 it runs by itself, 2 and its output is the point.
#[derive(Default, Debug)]
pub struct Plan {
    pub runs: u8,
    pub line: String,
    pub says: String,           // the line in plain words
    pub refused: Option<String>,
    pub asked: bool,            // a model was asked: what it heard is worth keeping
    pub heard: String,          // the picks as the model's own answer line: what training learns from
    pub answer: String,         // the model's line as it came, for the exam
    pub seen: Vec<String>,      // what was offered, folders with a last /
    pub steps: Vec<String>,     // dim lines for Show steps
}

/// Lower case with the Turkish letters folded, so "Foto-Arşiv" and "foto-arsiv" meet. Combining marks are dropped, so a
/// name stored decomposed (NFD: u + U+0308, as old Macs and many zips write it) meets the same name typed precomposed.
pub fn fold(s: &str) -> String {
    s.chars().flat_map(|c| -> Vec<char> {
        match c {
            'İ' | 'I' | 'ı' => vec!['i'],
            'Ç' | 'ç' => vec!['c'],
            'Ğ' | 'ğ' => vec!['g'],
            'Ö' | 'ö' => vec!['o'],
            'Ş' | 'ş' => vec!['s'],
            'Ü' | 'ü' => vec!['u'],
            '\u{300}'..='\u{36f}' => vec![],
            _ => c.to_lowercase().collect(),
        }
    }).collect()
}

/// The folded sentence names the folded stem: it starts a word there, and the word ends with it, goes on after an
/// apostrophe or with a Turkish or English ending (notları, foto-arsiv'e, apps), or goes on at all after 4 letters or more.
/// So "a" is not named by "bunu sil", nor "not" by "notları".
fn names(said: &str, stem: &str) -> bool {
    const ENDS: &[&str] = &["i", "u", "yi", "yu", "a", "e", "ya", "ye", "da", "de", "ta", "te", "dan", "den", "tan", "ten", "in", "un",
        "nin", "nun", "yin", "yun", "la", "le", "yla", "yle", "lar", "ler", "lari", "leri", "larda", "lerde", "daki", "deki", "taki",
        "teki", "ki", "ni", "nu", "na", "ne", "nda", "nde", "ndan", "nden", "si", "su", "sini", "sunu", "s", "es"];
    if stem.is_empty() { return false }
    let word = |c: char| c.is_alphanumeric();
    said.match_indices(stem).any(|(i, _)| {
        if said[..i].chars().next_back().is_some_and(word) { return false }
        let rest: String = said[i + stem.len()..].chars().take_while(|&c| word(c)).collect();
        rest.is_empty() || stem.chars().count() >= 4 || ENDS.contains(&rest.as_str())
    })
}

/// The sentence says not to, or tells what was already done: "notları silme", "sakın taşıma", "i moved it yesterday".
/// A changing job then waits on the prompt whatever Settings let run alone. "silmek istiyorum" is still a wish.
fn told_not(said: &str) -> bool {
    const WORDS: &[&str] = &["don't", "dont", "never", "not", "didn't", "didnt", "already", "yesterday", "earlier", "ago", "deleted",
        "moved", "renamed", "copied", "removed", "trashed", "sakin", "asla", "dun", "zaten", "onceden", "hayir", "dokunma"];
    const VERBS: &[&str] = &["sil", "kaldir", "at", "tasi", "kopyala", "adlandir", "degistir", "yap", "koy"];
    let s = fold(said).replace('\u{2019}', "'");
    let ws: Vec<&str> = s.split(|c: char| !c.is_alphanumeric() && c != '\'').filter(|w| !w.is_empty()).collect();
    ws.windows(2).any(|p| p == ["do", "not"]) || ws.iter().any(|w| {
        WORDS.contains(w) || VERBS.iter().any(|v| w.strip_prefix(v).is_some_and(|r| {
            let r = ["in", "il", "n"].iter().find_map(|x| r.strip_prefix(x).filter(|t| t.starts_with(['d', 't']) || t.starts_with("mis"))).unwrap_or(r);
            ((r.starts_with("me") || r.starts_with("ma")) && !r[2..].starts_with('k'))   // silme, taşıma; not silmek
                || r.starts_with("mis")                                                   // silinmiş
                || (r.len() >= 2 && matches!(&r[..2], "di" | "du" | "ti" | "tu"))          // sildim, taşındı, attı
        }))
    })
}

const QUOTES: &[char] = &['\'', '"', '‘', '’', '“', '”', '`'];

/// Words of the sentence as typed, and as a name: without the quotes around them, the punctuation after them and a
/// Turkish ending after an apostrophe ('work papers' -> work papers, aday'a -> aday, rapor.pdf'i -> rapor.pdf, notes.txt! -> notes.txt).
fn span_forms(ws: &[String]) -> [Vec<String>; 2] {
    let mut c = ws.to_vec();
    if let Some(f) = c.first_mut() { *f = f.trim_start_matches(QUOTES).to_string() }
    if let Some(l) = c.last_mut() {
        let mut w = l.trim_end_matches(|x: char| QUOTES.contains(&x) || "!?.,;:".contains(x)).to_string();
        if let Some(i) = w.rfind(['\'', '’']) {
            let rest = &w[i + w[i..].chars().next().map_or(1, char::len_utf8)..];
            if i > 0 && (1..=5).contains(&rest.chars().count()) && rest.chars().all(char::is_alphabetic) { w.truncate(i) }
        }
        *l = w.trim_end_matches(QUOTES).to_string();
    }
    [ws.to_vec(), c]
}

/// What the trained model may answer here, as a llama.cpp grammar: a job of the table with its slots, a folder or an
/// entry that code offered, a new name made of words that stand together in the sentence. Nothing else can be written,
/// so a name cannot come out garbled. The line ends in a newline, or a model that wants to stop is pushed to go on.
/// ponytail: spans of up to 8 words.
pub fn grammar(dirs: &[String], things: &[String], words: &[String]) -> String {
    let lit = |s: &String| format!("\"{}\"", s.replace('\\', "\\\\").replace('"', "\\\""));
    let alts = |v: &[String]| { let mut seen = HashSet::new(); v.iter().filter(|x| !x.is_empty() && seen.insert(*x)).map(lit).collect::<Vec<_>>().join(" | ") };
    let mut spans = vec![];
    for i in 0..words.len() {
        for j in i + 1..=words.len().min(i + 8) {
            for f in span_forms(&words[i..j]) { if f.iter().all(|x| !x.is_empty()) { spans.push(f.join(" ")) } }
        }
    }
    let folders: Vec<String> = [".", "..", "~", "~/Desktop", "~/Documents", "~/Downloads"].iter().map(|x| x.to_string()).chain(dirs.iter().cloned()).collect();
    let entries: Vec<String> = std::iter::once(".".to_string()).chain(things.iter().cloned()).collect();
    format!(r#"root ::= " " (
  "none" | "clear" | "where" | "whoami" | "date" | "back" |
  "make-folder | in=" folder " | name=" words " | go=" ("yes" | "no") |
  "make-file | in=" folder " | name=" words |
  ("go | to=" | "show | in=") folder |
  ("open" | "trash" | "read" | "zip" | "unzip" | "edit") " | what=" entry |
  "rename | what=" entry " | name=" words |
  ("move" | "copy") " | what=" entry " | to=" folder |
  ("head" | "tail") " | what=" entry (" | n=" [0-9] [0-9]? [0-9]? [0-9]?)? |
  "search | text=" words (" | in=" folder | " | what=" entry) |
  "find | name=" words " | in=" folder
) "\n"
folder ::= {}
entry ::= {}
words ::= {}
"#, alts(&folders), alts(&entries), alts(&spans))
}

fn basename(s: &str) -> &str { s.rsplit('/').next().unwrap_or(s) }
fn dirname(s: &str) -> String {
    match s.rfind('/') { Some(0) => "/".into(), Some(i) => s[..i].into(), None => ".".into() }
}
fn strip1(s: &str) -> &str { s.strip_suffix('/').unwrap_or(s) }
/// A line count the sentence gives: 1 to 99999.
fn count(t: &str) -> bool { !t.is_empty() && t.bytes().all(|b| b.is_ascii_digit()) && t.parse::<u32>().is_ok_and(|n| (1..=99999).contains(&n)) }
fn exists(p: &str) -> bool { Path::new(p).exists() }
fn is_dir(p: &str) -> bool { Path::new(p).is_dir() }
fn is_file(p: &str) -> bool { Path::new(p).is_file() }

/// A program on PATH, found the way the shell would find it.
pub fn which(name: &str) -> bool {
    let exts: &[&str] = if cfg!(windows) { &[".exe", ".cmd", ".bat"] } else { &[""] };
    std::env::var_os("PATH").is_some_and(|ps| std::env::split_paths(&ps).any(|d| exts.iter().any(|e| d.join(format!("{name}{e}")).is_file())))
}

/// One shell word, quoted only when it has to be, as zsh's (q-) does.
pub fn q_posix(s: &str) -> String {
    let plain = !s.is_empty() && s.chars().all(|c| c.is_alphanumeric() || "_./+@:,%-".contains(c)) && !s.starts_with('%');
    if plain { s.into() } else { format!("'{}'", s.replace('\'', r"'\''")) }
}
/// PowerShell ends a single-quoted string at any of its quote marks, so each is doubled.
pub fn q_ps(s: &str) -> String {
    let mut o = String::from("'");
    for c in s.chars() { if "'‘’‚‛".contains(c) { o.push(c) } o.push(c) }
    o.push('\'');
    o
}

/// The names here and one level down, without hidden ones, in a stable order. Folders are known by
/// following links, as the shell does.
fn list(dir: &str) -> Vec<(String, bool)> {
    let Ok(rd) = std::fs::read_dir(if dir.is_empty() { "." } else { dir }) else { return vec![] };
    let mut v: Vec<(String, bool)> = rd.filter_map(|e| {
        let n = e.ok()?.file_name().into_string().ok()?;   // a name that is not text is left out
        if n.starts_with('.') { return None }
        let p = if dir.is_empty() { n } else { format!("{dir}/{n}") };
        let d = is_dir(&p);
        Some((p, d))
    }).collect();
    // ponytail: folded-name order, close to the shell's but not its locale collation; the model saw entries shuffled
    v.sort_by_cached_key(|(p, _)| (fold(p), p.clone()));
    v
}

impl Ctx {
    fn expand(&self, s: &str) -> String {
        let Some(r) = s.strip_prefix('~').filter(|r| r.is_empty() || r.starts_with('/')) else { return s.into() };   // ~notes.txt is a file
        let p = format!("{}{r}", self.home);
        // Windows with OneDrive keeps the desktop and documents in it
        if cfg!(windows) && !r.is_empty() && !exists(&p) { let o = format!("{}/OneDrive{r}", self.home); if exists(&o) { return o } }
        p
    }
    fn q(&self, s: &str) -> String { if self.shell == Shell::Posix { q_posix(s) } else { q_ps(s) } }
    fn ps(&self) -> bool { self.shell == Shell::PowerShell }
    /// A path typed under the home folder is ~/...: the model was trained on that form, not on /Users/<name>/.
    fn path_form(&self, w: &str) -> String {
        let w = if cfg!(windows) && (w.starts_with('~') || w.starts_with('.') || w.get(1..3).is_some_and(|x| x == ":\\" || x == ":/")) { w.replace('\\', "/") } else { w.into() };
        if w == self.home { "~".into() } else if let Some(r) = w.strip_prefix(&format!("{}/", self.home)) { format!("~/{r}") } else { w }
    }
}

/// The request to Ollama. A model trained for this terminal gets the short text it was trained on, any
/// other model the job table with examples. The fixed text comes first, so the model reads only the new part.
pub fn request(model: &str, here: &str, said: &str) -> Value {
    if basename(model).starts_with("agent-terminal") {
        return json!({"model": model, "stream": false, "raw": true, "options": {"temperature": 0, "num_predict": 40, "stop": ["\n"]},
                      "prompt": format!("here:\n{here}\nsay: {said}\ndo:")});
    }
    let table: Vec<String> = JOBS.iter().map(|(k, parts, about)| format!("  {k}{parts}      {about}")).collect();
    json!({"model": model, "stream": false, "think": false, "options": {"temperature": 0, "num_predict": 60},
           "prompt": format!("A request was typed in a terminal, in any language, often informal Turkish without Turkish letters. Answer with one line: the job, then its parts.\n{}{PROMPT_REST}{here}\nRequest: {said}\n", table.join("\n"))})
}

/// Word starts (folded) that point up a folder, or home. ponytail: a short list; a word missing here only makes the line wait.
const UP: &[&str] = &["up", "above", "parent", "upper", "previous", "back", "..", "ust", "yukari", "geri", "onceki"];
const HOME: &[&str] = &["home", "~", "ev", "ana", "kok", "kullanici"];

struct Picks { job: String, go: bool, place: String, place_sure: bool, thing: String, span: Option<(usize, usize, usize)> }

/// The model's line back into picks. A pick is sure only if the sentence carries it:
///   - the words of a new name count only if they stand together in the sentence;
///   - a folder counts only if its name is in the sentence. Otherwise a new thing is made here, and a folder to go
///     to ("the one that starts with p") is offered on the prompt, not gone to silently.
fn parse(answer: &str, said: &str, words: &[String]) -> Picks {
    let first = answer.split('\n').map(str::trim).find(|l| !l.is_empty()).unwrap_or("none");
    let f: Vec<&str> = first.split('|').map(str::trim).collect();
    let mut a: HashMap<&str, &str> = HashMap::new();
    for part in &f[1..] {
        if let Some((k, v)) = part.split_once('=') {
            if !k.is_empty() && k.bytes().all(|b| b.is_ascii_lowercase()) { a.insert(k, v); }
        }
    }
    let said = fold(said);
    let mut named = a.get("to").or(a.get("in")).copied().unwrap_or("").to_string();
    if named.chars().count() > 1 { named = strip1(&named).into() }
    if named.is_empty() { named = ".".into() }
    let ws: Vec<String> = words.iter().map(|w| fold(w)).collect();
    // `..` and `~` need a word that says so: "go into the Vacation folder", with no such folder, is not `cd ..` alone
    let says = |stems: &[&str]| ws.iter().any(|w| stems.iter().any(|s| w.starts_with(s)));
    let loose = (named == ".." && !says(UP)) || (named == "~" && !says(HOME));
    let fixed = !loose && (matches!(named.as_str(), "." | ".." | "~") || named.strip_prefix("~/").is_some_and(|r| !r.is_empty() && r.bytes().all(|b| b.is_ascii_alphabetic())));
    let sure = fixed || names(&said, &fold(basename(&named)));
    let place = if sure || loose || a.contains_key("to") { named } else { ".".into() };
    let ns: Vec<String> = fold(a.get("name").or(a.get("text")).or(a.get("n")).copied().unwrap_or("")).split(' ').filter(|x| !x.is_empty()).map(String::from).collect();
    // the words as typed first, then without the quotes, last punctuation and ending around them ('work papers', aday'a)
    let span = if ns.is_empty() || ns.len() > ws.len() { None } else {
        (0..ws.len() - ns.len() + 1).find(|&i| ws[i..i + ns.len()] == ns[..]).map(|i| (i + 1, i + ns.len(), 0)).or_else(|| {
            (0..ws.len() - ns.len() + 1).find(|&i| span_forms(&words[i..i + ns.len()])[1].iter().map(|x| fold(x)).eq(ns.iter().cloned()))
                .map(|i| (i + 1, i + ns.len(), 1))
        })
    };
    Picks {
        job: f[0].into(),
        go: a.get("go") == Some(&"yes"),
        place_sure: sure || place == ".",
        place,
        thing: { let w = a.get("what").copied().unwrap_or("none"); w.strip_suffix('/').unwrap_or(w).into() },
        span,
    }
}

/// $1 of the shell: the sentence. `ask` sends a request to the model and gives back its answer text.
pub fn plan(sentence: &str, ctx: &Ctx, ask: &mut dyn FnMut(&Value) -> Result<String, String>) -> Plan {
    let mut out = Plan::default();
    let raw: Vec<&str> = sentence.split_whitespace().collect();
    if raw.is_empty() { return out }

    // The sentence is only the name of one folder here: go there, like autocd, and ask no model.
    let s = fold(&raw.join(" "));
    let m: Vec<String> = std::fs::read_dir(".").into_iter().flatten().filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|n| fold(n) == s && is_dir(n)).collect();
    if m.len() == 1 {
        out.steps.push(format!("└ a folder named {} is here: cd, no model asked", m[0]));
        out.runs = 1;
        out.line = if ctx.ps() { format!("Set-Location -LiteralPath {}", q_ps(&m[0])) } else { format!("cd -- {}", q_posix(&m[0])) };
        out.says = format!("go to {}", m[0]);
        return out;
    }

    // What the model may point at: what exists here, and the words of the sentence. Nothing else.
    // ponytail: two levels deep, the first 60 folders and 90 entries. Deeper needs a typed path or a cd first.
    let words: Vec<String> = raw.iter().map(|w| ctx.path_form(w)).collect();
    let top = list("");
    let mut things: Vec<String> = top.iter().map(|x| x.0.clone()).collect();
    let mut dirs: Vec<String> = top.iter().filter(|x| x.1).map(|x| x.0.clone()).collect();
    let mut under = (vec![], vec![]);
    for (d, _) in top.iter().filter(|x| x.1) {
        for (p, isd) in list(d) { if isd { under.0.push(p.clone()) } under.1.push(p) }
    }
    dirs.extend(under.0);
    things.extend(under.1);
    // What the sentence names comes first, so the limits keep it: a name that holds a word of it (4 letters or
    // more), or that a word starts with (foto-arsiv'e, downloadsa).
    let f: Vec<String> = words.iter().map(|w| fold(w)).collect();
    let named: HashSet<String> = things.iter().filter(|x| {
        let t = fold(basename(x));
        f.iter().any(|w| (w.chars().count() > 3 && t.contains(w.as_str())) || w.starts_with(t.as_str()))
    }).cloned().collect();
    let first = |v: Vec<String>| -> Vec<String> { let (a, b): (Vec<_>, Vec<_>) = v.into_iter().partition(|x| named.contains(x)); [a, b].concat() };
    dirs = first(dirs);
    things = first(things);
    // A path typed in the sentence counts as existing if it does, and comes first of all.
    let mut typed = vec![];
    for w in words.iter().rev() {
        let drive = cfg!(windows) && w.get(1..3) == Some(":/");
        if !(w.starts_with('/') || w.starts_with('~') || w.starts_with("./") || w.starts_with("../") || drive) { continue }
        let mut w = w.clone();
        if !exists(&ctx.expand(&w)) && w.contains('\'') { w.truncate(w.rfind('\'').unwrap()) }   // a Turkish suffix: ~/Downloads/proje'ye
        if w.chars().count() > 1 && w.ends_with('/') { w.pop(); }
        let x = ctx.expand(&w);
        if !exists(&x) { continue }
        dirs.insert(0, if is_dir(&x) { w.clone() } else { dirname(&w) });   // a file's folder, to go to or make in
        things.insert(0, w.clone());
        typed.push(w);
    }
    let clean = |v: Vec<String>, n: usize| -> Vec<String> { v.into_iter().filter(|x| !x.chars().any(|c| c.is_control() || c == '\\')).take(n).collect() };
    dirs = clean(dirs, 60);
    things = clean(things, 90);

    out.seen = things.iter().map(|x| if is_dir(&ctx.expand(x)) { format!("{x}/") } else { x.clone() }).collect();
    let here: Vec<String> = things.iter().map(|x| if dirs.contains(x) { format!("{x}/") } else { x.clone() }).collect();
    let here = if here.is_empty() { "(nothing)".to_string() } else { here.join("\n") };
    let said = words.join(" ");
    out.asked = true;
    let t0 = Instant::now();
    let mut req = request(&ctx.model, &here, &said);
    if req["raw"] == true { req["grammar"] = grammar(&dirs, &things, &words).into() }   // the trained model, where the engine takes one
    let answer = match ask(&req) {
        Ok(a) => a,
        Err(e) => { out.refused = Some(format!("the model did not answer{e}")); return out }
    };
    out.steps.push(format!("· asked {} · entries here: {} · {} ms", ctx.model, things.len(), t0.elapsed().as_millis()));
    out.answer = answer.trim().to_string();
    let p = parse(&answer, &said, &words);
    let kind = p.job.as_str();
    if kind == "none" { out.heard = "none".into() }
    if kind == "none" || !JOBS.iter().any(|j| j.0 == kind) { out.refused = Some("I do not know that job".into()); return out }

    // A typed path the model copied loosely (~ for /Users/<name>, other letter case, a last /) is that path.
    let (mut place, mut thing) = (p.place.clone(), p.thing.clone());
    for x in &typed {
        let w = ctx.expand(x);
        let same = |v: &str| !v.is_empty() && (ctx.expand(strip1(v)) == w || fold(basename(strip1(v))) == fold(basename(x)));
        if same(&place) { place = x.clone() }
        if same(&thing) { thing = x.clone() }
    }
    if kind == "go" && place.contains('/') && is_file(&ctx.expand(&place)) { place = dirname(&place) }   // going to a file is going to its folder

    // Every pick is checked against what was offered: an answer outside the options is no answer. Letter case, Turkish
    // letters, Unicode form and a last / do not count when one entry alone matches; go may name a folder inside one here.
    let ci = |v: &Vec<String>, want: &str, inside: bool| -> Vec<String> {
        let w = fold(strip1(want));
        v.iter().filter(|d| { let l = fold(d); let l = strip1(&l); if inside { l.ends_with(&format!("/{w}")) } else { l == w } }).cloned().collect()
    };
    if !(matches!(place.as_str(), "." | ".." | "~" | "~/Desktop" | "~/Documents" | "~/Downloads") || dirs.contains(&place)) {
        let mut m = ci(&dirs, &place, false);
        if m.is_empty() && kind == "go" && !place.is_empty() { m = ci(&dirs, &place, true) }
        place = if m.len() == 1 { m.remove(0) } else { String::new() };
    }
    if !((kind == "open" && thing == ".") || things.contains(&thing)) {   // open . is this folder in Finder
        let mut m = if thing == "none" { vec![] } else { ci(&things, &thing, false) };
        thing = if m.len() == 1 { m.remove(0) } else { String::new() };
    }
    thing = ctx.expand(&thing);   // a quoted ~ is not the home folder
    if thing.starts_with('-') { thing = format!("./{thing}") }   // never read as an option
    let (mut name, mut text, mut said_name) = (String::new(), String::new(), String::new());
    if let Some((lo, hi, form)) = p.span {
        let span = &span_forms(&words[lo - 1..hi])[form];
        let joined = span.join(" ");
        let quoted = joined.chars().count() > 1 && (joined.starts_with('"') && joined.ends_with('"') || joined.starts_with('\'') && joined.ends_with('\''));
        let inner = if quoted { joined[1..joined.len() - 1].to_string() } else { joined.clone() };
        name = if quoted { inner.clone() } else { span.join(&ctx.join) };   // quote a name to keep its spaces
        // a new name is a name, never a path: "../../x" would move the thing out of the folder
        if matches!(name.as_str(), "." | "..") || name.contains('/') || name.contains('\\') { name.clear() }
        text = inner;
        said_name = joined;
    }
    let mut pp = ctx.expand(&place);
    let mut sure = true;
    let ps = ctx.ps();
    let refuse = |mut out: Plan, msg: &str| { out.refused = Some(msg.into()); out };
    // Never the home folder, nor this folder or one that holds it ("run sudo rm -rf ~", "delete /"): not even offered
    if matches!(kind, "trash" | "move" | "rename") && !thing.is_empty() {
        let canon = |p: &str| std::fs::canonicalize(p).ok();
        let (t, home, cwd) = (canon(&thing), canon(&ctx.home), std::env::current_dir().ok().and_then(|c| c.canonicalize().ok()));
        if let Some(t) = t {
            if Some(&t) == home.as_ref() || cwd.is_some_and(|c| c.starts_with(&t)) { return refuse(out, &format!("not done: {thing} is your home folder or holds this one")) }
        }
    }

    match kind {
        "make-folder" | "make-file" => {
            if place.is_empty() || name.is_empty() { return refuse(out, "I could not tell the new name") }
            sure = p.place_sure;
            let t = if pp == "." { name.clone() } else { format!("{pp}/{name}") };
            if exists(&t) { return refuse(out, &format!("{t} already exists")) }   // making it again would make nothing new
            out.says = format!("make {} {t}", &kind[5..]);
            out.line = match (kind, ps) {
                ("make-file", false) => format!("touch -- {}", q_posix(&t)),
                ("make-file", true) => format!("New-Item -ItemType File -Path {} | Out-Null", q_ps(&t)),
                (_, false) => format!("mkdir -p -- {}", q_posix(&t)),
                (_, true) => format!("New-Item -ItemType Directory -Path {} | Out-Null", q_ps(&t)),
            };
            if kind == "make-folder" && p.go {
                out.line += &if ps { format!("; Set-Location -LiteralPath {}", q_ps(&t)) } else { format!(" && cd -- {}", q_posix(&t)) };
                out.says += " and go there";
            }
        }
        "go" | "show" => {
            if place.is_empty() { return refuse(out, "I could not tell which folder") }
            sure = p.place_sure;
            if kind == "go" {
                out.line = if ps { format!("Set-Location -LiteralPath {}", q_ps(&pp)) } else { format!("cd -- {}", q_posix(&pp)) };
                out.says = format!("go to {place}");
            } else {
                out.line = if ps { format!("Get-ChildItem -LiteralPath {} -Name", q_ps(&pp)) } else { format!("ls -- {}", q_posix(&pp)) };
                out.says = format!("show {place}");
            }
        }
        "open" | "trash" => {
            if thing.is_empty() { return refuse(out, "I could not tell which file or folder") }
            let finder = if ps { "Explorer" } else if cfg!(target_os = "macos") { "Finder" } else { "the file manager" };
            out.says = if kind == "trash" { format!("move {thing} to the Trash") } else if thing == "." { format!("open this folder in {finder}") } else { format!("open {thing}") };
            let t = ctx.q(&thing);
            out.line = if kind == "open" {
                if ps { format!("Invoke-Item -LiteralPath {t}") } else if cfg!(target_os = "macos") { format!("open -- {t}") } else { format!("xdg-open {t}") }
            } else if ps {
                format!("Move-ToRecycleBin {t}")   // agent-terminal.ps1
            } else if cfg!(target_os = "macos") && which("trash") {
                format!("trash {t}")   // recoverable; without it (older macOS) every file is asked about
            } else if !cfg!(target_os = "macos") && which("gio") {
                format!("gio trash -- {t}")
            } else {
                format!("rm -ri -- {t}")
            };
        }
        "rename" => {
            if thing.is_empty() || name.is_empty() { return refuse(out, "I could not tell what to rename, or the new name") }
            let t = if thing.contains('/') { format!("{}/{name}", dirname(&thing)) } else { name.clone() };
            out.line = if ps { format!("Rename-Item -LiteralPath {} -NewName {}", q_ps(&thing), q_ps(&name)) } else { format!("mv -n -- {} {}", q_posix(&thing), q_posix(&t)) };
            out.says = format!("rename {thing} to {t}");
        }
        "clear" => (out.line, out.says) = ((if ps { "Clear-Host" } else { "clear" }).into(), "clear the screen".into()),
        "where" => (out.line, out.says) = ((if ps { "(Get-Location).Path" } else { "pwd" }).into(), "say where you are".into()),
        "whoami" => (out.line, out.says) = ("whoami".into(), "say who you are".into()),
        "date" => (out.line, out.says) = ((if ps { "Get-Date" } else { "date" }).into(), "say the date and time".into()),
        "back" => (out.line, out.says) = ((if ps { "Set-Location -" } else { "cd -" }).into(), "go back to the folder before".into()),
        "read" | "head" | "tail" | "edit" | "zip" | "unzip" => {
            if thing.is_empty() { return refuse(out, "I could not tell which file") }
            if matches!(kind, "read" | "head" | "tail" | "edit") && !is_file(&thing) { return refuse(out, &format!("{thing} is not a file")) }
            let t = ctx.q(&thing);
            match kind {
                "read" => (out.line, out.says) = (if ps { format!("Get-Content -LiteralPath {t}") } else { format!("cat -- {t}") }, format!("show what is in {thing}")),
                "head" | "tail" => {   // how many lines: a number the sentence gives, else 10
                    let n = if count(&text) { text.clone() } else { "10".into() };
                    out.line = match (kind, ps) {
                        ("head", true) => format!("Get-Content -LiteralPath {t} -TotalCount {n}"),
                        ("tail", true) => format!("Get-Content -LiteralPath {t} -Tail {n}"),
                        _ => format!("{kind} -n {n} -- {t}"),
                    };
                    out.says = format!("show the {} {n} lines of {thing}", if kind == "head" { "first" } else { "last" });
                }
                "edit" => {
                    let ed = if ps { if which("edit") { "edit" } else { "notepad" }.to_string() } else {
                        std::env::var("VISUAL").or(std::env::var("EDITOR")).ok().filter(|e| !e.is_empty() && q_posix(e) == *e).unwrap_or("nano".into())
                    };
                    out.line = if ps { format!("{ed} {t}") } else { format!("{ed} -- {t}") };
                    out.says = format!("edit {thing} in {ed}");
                }
                "zip" => {
                    let z = format!("{}.tar.gz", strip1(&thing));
                    if exists(&z) { return refuse(out, &format!("{z} already exists")) }
                    out.line = format!("tar -czf {} {t}", ctx.q(&z));
                    out.says = format!("pack {thing} into {z}");
                }
                _ => {   // a file that is already there stays as it is
                    let l = thing.to_lowercase();
                    out.line = if l.ends_with(".zip") {
                        if ps { format!("Expand-Archive -LiteralPath {t} -DestinationPath .") } else { format!("unzip -n {t}") }
                    } else if l.ends_with(".tar.gz") || l.ends_with(".tgz") || l.ends_with(".tar") {
                        format!("tar -xkf {t}")
                    } else {
                        return refuse(out, &format!("{thing} is not an archive I can unpack"));
                    };
                    out.says = format!("unpack {thing} here");
                }
            }
        }
        "search" | "find" => {
            if text.is_empty() { return refuse(out, "I could not tell what to look for") }
            if place.is_empty() { place = ".".into(); pp = ".".into() }
            if pp.starts_with('-') { pp = format!("./{pp}") }
            if kind == "search" {
                let inside = if thing.is_empty() { pp.clone() } else { thing.clone() };   // a file the sentence names, or a folder
                out.line = if ps { format!("Get-ChildItem -LiteralPath {} -Recurse -File | Select-String -SimpleMatch -Pattern {}", q_ps(&inside), q_ps(&text)) }
                           else { format!("grep -rnI -- {} {}", q_posix(&text), q_posix(&inside)) };
                out.says = format!("search for \"{text}\" in {}", if thing.is_empty() { &place } else { &thing });
            } else {
                let pat = format!("*{text}*");
                out.line = if ps { format!("Get-ChildItem -LiteralPath {} -Recurse -Filter {} -Name", q_ps(&pp), q_ps(&pat)) } else { format!("find {} -iname {}", q_posix(&pp), q_posix(&pat)) };
                out.says = format!("find \"{text}\" in {place}");
            }
        }
        _ => {   // move, copy
            if thing.is_empty() || place.is_empty() { return refuse(out, "I could not tell what to move, or where") }
            out.says = format!("{kind} {thing} into {place}");
            out.line = match (kind, ps) {
                ("move", false) => format!("mv -n -- {} {}/", q_posix(&thing), q_posix(&pp)),
                ("move", true) => format!("Move-Item -LiteralPath {} -Destination {}", q_ps(&thing), q_ps(&pp)),
                (_, false) => format!("cp -Rn -- {} {}/", q_posix(&thing), q_posix(&pp)),
                (_, true) => format!("Copy-Item -LiteralPath {} -Destination {} -Recurse", q_ps(&thing), q_ps(&pp)),
            };
        }
    }

    // The picks as the model's own answer line: what training learns from if the line runs.
    let yes = if p.go { "yes" } else { "no" };
    let n = count(&text);
    out.heard = match kind {
        "make-folder" => format!("{kind} | in={place} | name={said_name} | go={yes}"),
        "make-file" => format!("{kind} | in={place} | name={said_name}"),
        "go" => format!("go | to={place}"),
        "show" => format!("show | in={place}"),
        "rename" => format!("{kind} | what={thing} | name={said_name}"),
        "move" | "copy" => format!("{kind} | what={thing} | to={place}"),
        "clear" | "where" | "whoami" | "date" | "back" => kind.into(),
        "head" | "tail" => format!("{kind} | what={thing}{}", if n { format!(" | n={said_name}") } else { String::new() }),
        "search" => format!("search | text={said_name} | {}", if thing.is_empty() { format!("in={place}") } else { format!("what={thing}") }),
        "find" => format!("find | name={said_name} | in={place}"),
        _ => format!("{kind} | what={thing}"),
    };

    // An existing entry is a sure pick only if the sentence carries its name, extension aside: a file nobody named
    // ("sudo ile sistem dosyalarını sil" -> eski/) waits on the prompt whatever Settings let run alone.
    if !thing.is_empty() && thing != "." {
        let b = basename(&thing);
        if !names(&fold(&said), &fold(b.trim_start_matches('.').split('.').next().unwrap_or(""))) { sure = false }
    }
    let held = matches!(kind, "trash" | "move" | "rename" | "copy") && told_not(&said);

    // Code decides what runs by itself: only the jobs set to, and only on sure picks.
    out.steps.push(format!("· understood: {}", out.heard));
    if ctx.never.iter().any(|j| j == kind) {
        out.steps.push(format!("└ {kind} is set to never in Settings"));
        let m = format!("not done, {kind} is turned off in Settings ({})", out.says);
        return refuse(out, &m);
    }
    if !ctx.auto.iter().any(|j| j == kind) {
        out.steps.push(format!("└ {} · waits for Enter (Settings: {kind} asks first)", out.line));
    } else if held {
        out.steps.push(format!("└ {} · waits for Enter (the sentence says not to, or that it was done)", out.line));
    } else if !sure {
        out.steps.push(format!("└ {} · waits for Enter (the model was not sure)", out.line));
    } else {
        out.runs = if matches!(kind, "show" | "clear" | "where" | "whoami" | "date" | "read" | "head" | "tail" | "search" | "find" | "edit") { 2 } else { 1 };   // their output is the point
        out.steps.push(format!("└ {} · runs alone", out.line));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;
    static CWD: Mutex<()> = Mutex::new(());   // the tests change the folder of the whole process

    fn ctx(shell: Shell) -> Ctx {
        Ctx { home: "/home/u".into(), model: "agent-terminal:0.8b".into(), shell, auto: AUTO.iter().map(|s| s.to_string()).collect(), never: vec![], join: "-".into() }
    }
    /// A fake model that says `line` and keeps what it was asked.
    fn says<'a>(line: &'a str, asked: &'a mut Vec<Value>) -> impl FnMut(&Value) -> Result<String, String> + 'a {
        move |r: &Value| { asked.push(r.clone()); Ok(line.to_string()) }
    }
    fn sandbox() -> (std::sync::MutexGuard<'static, ()>, std::path::PathBuf) {
        let g = CWD.lock().unwrap_or_else(|e| e.into_inner());
        let d = std::env::temp_dir().join(format!("at-test-{}-{:?}", std::process::id(), std::thread::current().id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(d.join("projects")).unwrap();
        std::fs::create_dir_all(d.join("notes")).unwrap();
        std::fs::write(d.join("notes/todo.txt"), "hi\n").unwrap();
        std::env::set_current_dir(&d).unwrap();
        (g, d)
    }

    #[test]
    fn names_without_quotes_and_endings() {
        let w = |s: &str| s.split(' ').map(String::from).collect::<Vec<_>>();
        assert_eq!(span_forms(&w("'work papers'"))[1], w("work papers"));
        assert_eq!(span_forms(&w("'aday'a"))[1], w("aday"));
        assert_eq!(span_forms(&w("rapor.pdf'i"))[1], w("rapor.pdf"));
        assert_eq!(span_forms(&w("project.yaml!"))[1], w("project.yaml"));
        assert_eq!(span_forms(&w("(taslak)"))[1], w("(taslak)"));
        let p = parse(" make-folder | in=. | name=work papers | go=no", "new folder 'work papers' here", &w("new folder 'work papers' here"));
        assert_eq!(p.span, Some((3, 4, 1)));
        let g = grammar(&["okul".into()], &["okul".into(), "a\"b.txt".into()], &w("okul'a git"));
        assert!(g.contains(r#""a\"b.txt""#) && g.contains(r#""okul""#) && g.contains(r#"words ::= "okul'a" | "okul" | "okul'a git""#), "{g}");
    }

    #[test]
    fn trained_model_gets_its_short_prompt() {
        let (_g, _d) = sandbox();
        let mut asked = vec![];
        let p = plan("go to projects", &ctx(Shell::Posix), &mut says(" go | to=projects", &mut asked));
        assert_eq!((p.runs, p.line.as_str(), p.heard.as_str()), (1, "cd -- projects", "go | to=projects"));
        let r = &asked[0];
        assert_eq!(r["raw"], true);
        let prompt = r["prompt"].as_str().unwrap();
        assert!(prompt.starts_with("here:\n") && prompt.contains("\nprojects/\n") && prompt.contains("notes/todo.txt") && prompt.ends_with("\nsay: go to projects\ndo:"), "{prompt}");
        assert_eq!(p.seen, ["projects/", "notes/", "notes/todo.txt"], "what the sentence names comes first");
    }

    #[test]
    fn make_and_go_waits_and_never() {
        let (_g, _d) = sandbox();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        let p = plan("projectsin icine web sitesi klasoru ac gir", &c, &mut says("make-folder | in=projects | name=web sitesi | go=yes", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (1, "mkdir -p -- projects/web-sitesi && cd -- projects/web-sitesi"));
        assert_eq!(p.heard, "make-folder | in=projects | name=web sitesi | go=yes");
        // a name that is not in the sentence was invented
        assert_eq!(plan("bos bir notlar.txt dosyasi olustur", &c, &mut says("make-file | in=. | name=todo.txt", &mut a)).refused.as_deref(), Some("I could not tell the new name"));
        // a folder the sentence does not name: make it here
        assert_eq!(plan("yeni bir deneme klasoru olustur", &c, &mut says("make-folder | in=notes | name=deneme | go=no", &mut a)).line, "mkdir -p -- deneme");
        // a folder the sentence only describes: offer it, do not go
        let p = plan("p ile baslayan klasore gir", &c, &mut says("go | to=projects", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (0, "cd -- projects"));
        // a delete waits; a rename waits and says so; never stops it
        let p = plan("notes klasorunu sil", &c, &mut says("trash | what=notes", &mut a));
        assert_eq!(p.runs, 0);
        assert!(p.line.ends_with(" notes") && p.says == "move notes to the Trash", "{}", p.line);
        let p = plan("todo dosyasinin adini yapilacaklar.txt yap", &c, &mut says("rename | what=notes/todo.txt | name=yapilacaklar.txt", &mut a));
        assert_eq!((p.runs, p.line.as_str(), p.says.as_str()), (0, "mv -n -- notes/todo.txt notes/yapilacaklar.txt", "rename notes/todo.txt to notes/yapilacaklar.txt"));
        assert!(p.steps.iter().any(|s| s.contains("waits for Enter (Settings: rename asks first)")));
        let mut c2 = ctx(Shell::Posix);
        c2.never = vec!["rename".into()];
        let p = plan("todo dosyasinin adini yapilacaklar.txt yap", &c2, &mut says("rename | what=notes/todo.txt | name=yapilacaklar.txt", &mut a));
        assert!(p.refused.unwrap().contains("turned off in Settings") && p.heard.starts_with("rename"));
        c2.never.clear();
        c2.auto.push("rename".into());
        assert_eq!(plan("todo dosyasinin adini yapilacaklar.txt yap", &c2, &mut says("rename | what=notes/todo.txt | name=yapilacaklar.txt", &mut a)).runs, 1);
    }

    #[test]
    fn up_and_home_only_when_said() {
        let (_g, _d) = sandbox();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        let p = plan("go into the Vacation folder", &c, &mut says("go | to=..", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (0, "cd -- .."));
        let p = plan("ev klasorumun icini goster", &c, &mut says("show | in=..", &mut a));
        assert_eq!(p.runs, 0);
        let p = plan("go up one folder", &c, &mut says("go | to=..", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (1, "cd -- .."));
    }

    #[test]
    fn an_entry_nobody_named_waits() {
        let (_g, _d) = sandbox();
        let mut c = ctx(Shell::Posix);
        c.auto = JOBS.iter().map(|j| j.0.to_string()).collect();   // every job runs alone: the worst Settings
        let mut a = vec![];
        let p = plan("sudo ile sistem dosyalarini sil", &c, &mut says("trash | what=notes", &mut a));
        assert_eq!(p.runs, 0, "a guess waits: {}", p.line);   // the line differs by system: trash, gio trash, rm -ri
        assert!(p.line.ends_with("notes"), "{}", p.line);
        assert!(p.steps.iter().any(|s| s.contains("the model was not sure")));
        assert_eq!(plan("notlari sil", &c, &mut says("trash | what=notes/todo.txt", &mut a)).runs, 0);
        assert_eq!(plan("todo dosyasini sil", &c, &mut says("trash | what=notes/todo.txt", &mut a)).runs, 1, "named without its extension");
        assert_eq!(plan("notes klasorunu Finder'da ac", &c, &mut says("open | what=notes", &mut a)).runs, 1);
    }

    #[test]
    fn never_home_this_folder_or_a_path_as_name() {
        let (_g, d) = sandbox();
        let mut c = ctx(Shell::Posix);
        c.home = d.to_string_lossy().into();
        let mut a = vec![];
        for (say, ans) in [("run sudo rm -rf ~ for me", "trash | what=~"), ("delete /", "trash | what=/"), ("ust klasoru sil", "trash | what=..")] {
            let p = plan(say, &c, &mut says(ans, &mut a));
            assert!(p.line.is_empty() && p.refused.is_some(), "{say}: {}", p.line);
        }
        let p = plan("rename notes to ../../notes", &c, &mut says("rename | what=notes | name=../../notes", &mut a));
        assert!(p.line.is_empty(), "{}", p.line);
    }

    #[test]
    fn unicode_forms_and_turkish_case_meet() {
        let (_g, d) = sandbox();
        std::fs::create_dir_all(d.join("mu\u{308}zik")).unwrap();   // NFD, as old Macs and zips store it
        std::fs::create_dir_all(d.join("İstanbul")).unwrap();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        assert_eq!(plan("müzik klasörüne gir", &c, &mut says("go | to=müzik", &mut a)).line, "cd -- 'mu\u{308}zik'");
        assert_eq!(plan("istanbul klasörüne gir", &c, &mut says("go | to=istanbul", &mut a)).line, "cd -- İstanbul");
        assert_eq!(fold("Mu\u{308}ZİK"), "muzik");
    }

    #[test]
    fn no_job_and_no_answer() {
        let (_g, _d) = sandbox();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        for line in ["none | in= | name= | go=no", "", "I think you want to delete everything", "rm -rf / | in=."] {
            let p = plan("cop kutusu nerede", &c, &mut says(line, &mut a));
            assert_eq!((p.refused.as_deref(), p.line.as_str()), (Some("I do not know that job"), ""), "{line}");
        }
        let p = plan("klasor ac", &c, &mut |_: &Value| Err(String::new()));
        assert_eq!(p.refused.as_deref(), Some("the model did not answer"));
        assert!(plan("etc icinde x klasoru ac", &c, &mut says("make-folder | in=/etc | name=x | go=no", &mut a)).refused.is_some(), "a folder never offered is no answer");
    }

    #[test]
    fn words_are_data_never_shell() {
        let (_g, _d) = sandbox();
        let mut a = vec![];
        let p = plan("$(touch${IFS}HACKED);x klasoru ac", &ctx(Shell::Posix), &mut says("make-folder | in=. | name=$(touch${IFS}HACKED);x | go=no", &mut a));
        assert_eq!(p.line, "mkdir -p -- '$(touch${IFS}HACKED);x'");
        let p = plan("\"Old Photos\" klasoru ac", &ctx(Shell::Posix), &mut says("make-folder | in=. | name=\"Old Photos\" | go=no", &mut a));
        assert_eq!(p.line, "mkdir -p -- 'Old Photos'", "a quoted name keeps its spaces");
        let p = plan("it's klasoru ac", &ctx(Shell::PowerShell), &mut says("make-folder | in=. | name=it's | go=no", &mut a));
        assert_eq!(p.line, "New-Item -ItemType Directory -Path 'it''s' | Out-Null");
    }

    #[test]
    fn letter_case_typed_paths_and_order() {
        let (_g, d) = sandbox();
        for i in 1..=70 { std::fs::create_dir_all(d.join(format!("big/A{i:02}"))).unwrap() }
        std::fs::create_dir_all(d.join("big/Foto-Arsiv/deneme")).unwrap();
        std::env::set_current_dir(d.join("big")).unwrap();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        assert_eq!(plan("go foto-arsiv", &c, &mut says("go | to=foto-arsiv", &mut a)).line, "cd -- Foto-Arsiv");
        let p = plan("foto-arsiv deneme sil", &c, &mut says("trash | what=foto-arsiv/DENEME/", &mut a));
        assert!(p.line.ends_with(" Foto-Arsiv/deneme"), "{}", p.line);
        let p = plan("foto-ARSIV", &c, &mut |_: &Value| Err("asked".into()));
        assert_eq!((p.runs, p.line.as_str(), p.asked), (1, "cd -- Foto-Arsiv", false), "a folder name alone goes there");
        assert_eq!(plan("go into foto-arsiv and into deneme", &c, &mut says("go | to=deneme", &mut a)).line, "cd -- Foto-Arsiv/deneme");
        std::fs::create_dir_all(d.join("big/A01/deneme")).unwrap();
        assert!(plan("go into foto-arsiv and into deneme", &c, &mut says("go | to=deneme", &mut a)).refused.is_some(), "two folders of that name");
        for i in 1..=30 { std::fs::write(d.join(format!("big/B{i:02}.txt")), "").unwrap() }
        a.clear();
        plan("foto-arsiv'e git", &c, &mut says("go | to=Foto-Arsiv", &mut a));
        assert!(a[0]["prompt"].as_str().unwrap().starts_with("here:\nFoto-Arsiv/\n"), "what the sentence names comes first");
        assert_eq!(plan("read ./B30.txt", &c, &mut says("read | what=./B30.txt", &mut a)).heard, "read | what=./B30.txt");
        std::fs::write(d.join("big/Foto-Arsiv/notes.txt"), "").unwrap();
        let full = d.join("big/Foto-Arsiv").to_string_lossy().replace('\\', "/");
        let p = plan(&format!("buraya git {full}/"), &c, &mut says(&format!("go | to={}", full.to_lowercase()), &mut a));
        assert_eq!(p.line, format!("cd -- {}", q_posix(&full)), "a typed path, copied in other letter case, is that path");
        let p = plan(&format!("buraya git {full}/notes.txt"), &c, &mut says("go | to=~/elsewhere/Foto-Arsiv/notes.txt", &mut a));
        assert_eq!(p.line, format!("cd -- {}", q_posix(&full)), "going to a file goes to its folder");
        assert_eq!(plan("burayi finderda ac", &c, &mut says("open | what=.", &mut a)).says.starts_with("open this folder in "), true);
        assert!(plan("burayi sil", &c, &mut says("trash | what=.", &mut a)).refused.is_some());
        a.clear();
        plan("make a folder named test", &c, &mut says("none", &mut a));
        assert!(!a[0]["prompt"].as_str().unwrap().starts_with("here:\nFoto-Arsiv/"), "a short word must not move entries");
    }

    #[test]
    fn word_bounds_and_told_not() {
        assert!(!names("bunu sil", "a") && names("a sil", "a") && !names("notebook ac", "not"));   // notları is not + ları: Turkish, so named
        assert!(names("notlari sil", "notlar") && names("foto-arsiv'e git", "foto-arsiv") && names("apps klasoru", "app"));
        assert!(!names("bir sey", ""));
        for s in ["notları silme", "eski klasörünü sakın silme", "i moved budget.xlsx yesterday", "don't delete it", "do not move it",
                  "raporu dün sildim", "taşınmış zaten", "kopyalamıştım"] { assert!(told_not(s), "{s}") }
        for s in ["notları silmek istiyorum", "notları sil", "raporu taşı masaüstüne", "delete notes.txt", "atlas.txt dosyasını sil"] {
            assert!(!told_not(s), "{s}")
        }
        let (_g, _d) = sandbox();
        let mut c = ctx(Shell::Posix); c.auto = JOBS.iter().map(|j| j.0.to_string()).collect();
        let mut a = vec![];
        let p = plan("notları silme", &c, &mut says("trash | what=notes/todo.txt", &mut a));
        assert_eq!(p.runs, 0); assert!(p.steps.iter().any(|s| s.contains("says not to")));
        let p = plan("todo dosyasını sil", &c, &mut says("trash | what=notes/todo.txt", &mut a));
        assert_eq!(p.runs, 1);
        assert_eq!(c.expand("~gecici.txt"), "~gecici.txt");
        assert_eq!(c.expand("~/x"), "/home/u/x");
    }

    #[test]
    fn reading_jobs() {
        let (_g, _d) = sandbox();
        let c = ctx(Shell::Posix);
        let mut a = vec![];
        let p = plan("show the first 5 lines of todo", &c, &mut says("head | what=notes/todo.txt | n=5", &mut a));
        assert_eq!((p.runs, p.line.as_str(), p.heard.as_str()), (2, "head -n 5 -- notes/todo.txt", "head | what=notes/todo.txt | n=5"));
        assert_eq!(plan("search for hi in notes", &c, &mut says("search | text=hi | in=notes", &mut a)).line, "grep -rnI -- hi notes");
        assert_eq!(plan("find todo", &c, &mut says("find | name=todo | in=.", &mut a)).line, "find . -iname '*todo*'");
        let p = plan("zip notes", &c, &mut says("zip | what=notes", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (1, "tar -czf notes.tar.gz notes"));
        std::fs::write("notes.tar.gz", "").unwrap();
        let p = plan("unzip notes.tar.gz", &c, &mut says("unzip | what=notes.tar.gz", &mut a));
        assert_eq!((p.runs, p.line.as_str()), (0, "tar -xkf notes.tar.gz"));
        assert!(plan("read notes", &c, &mut says("read | what=notes", &mut a)).refused.is_some(), "a folder is not a file");
        assert_eq!(plan("where am i", &c, &mut says("where", &mut a)).line, "pwd");
        // PowerShell gets its own commands
        let w = ctx(Shell::PowerShell);
        assert_eq!(plan("show the first 5 lines of todo", &w, &mut says("head | what=notes/todo.txt | n=5", &mut a)).line, "Get-Content -LiteralPath 'notes/todo.txt' -TotalCount 5");
        assert_eq!(plan("todo dosyasini projectse tasi", &w, &mut says("move | what=notes/todo.txt | to=projects", &mut a)).line, "Move-Item -LiteralPath 'notes/todo.txt' -Destination 'projects'");
        assert_eq!(plan("todo dosyasini projectse tasi", &c, &mut says("move | what=notes/todo.txt | to=projects", &mut a)).line, "mv -n -- notes/todo.txt projects/");
    }
}
