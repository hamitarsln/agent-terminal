//! agent-terminal, an agent-based terminal: a sentence in plain words becomes one shell command, checked by code.
//!
//!   agent-terminal init zsh|bash|powershell   the glue for a shell: eval "$(agent-terminal init zsh)"
//!   agent-terminal plan [--shell posix|powershell] SENTENCE
//!       stdout, three lines: how it runs (0 waits for Enter, 1 runs, 2 runs and its output is the point),
//!       the command, and for a line that waits what use teaches once Enter decides. stderr: messages, steps.
//!       Exit 1: nothing to do. AT_SAY can carry the sentence instead, AT_ANSWER fakes the model's line.
//!   agent-terminal exam MODEL FILE            every case of an exam file through this code, then a summary
//!   agent-terminal fetch                      the model file for the built-in engine, fetched once (541 MB)
//!
//! The model runs inside the program (llama.cpp, the answer limited by a grammar) unless Ollama is asked for:
//! engine = ollama, or a model named in the settings.
//!
//! Settings come from ~/.config/agent-terminal/config (key = value); AT_* variables override them.

#[cfg(feature = "builtin")]
mod engine;
mod plan;
use plan::{Ctx, Shell};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

fn home() -> String {
    let h = std::env::var("HOME").ok().filter(|h| !h.is_empty()).or(std::env::var("USERPROFILE").ok()).unwrap_or_default();
    if cfg!(windows) { h.replace('\\', "/") } else { h }
}

/// One setting: the AT_ variable if set, else the config file's key.
struct Settings(HashMap<String, String>);
impl Settings {
    fn load() -> Self {
        let text = std::fs::read_to_string(format!("{}/.config/agent-terminal/config", home())).unwrap_or_default();
        Settings(text.lines().filter_map(|l| {
            let l = l.trim();
            if l.starts_with('#') { return None }
            let (k, v) = l.split_once('=')?;
            Some((k.trim().to_string(), v.trim().to_string()))
        }).collect())
    }
    fn get(&self, var: &str, key: &str) -> Option<String> {
        std::env::var(var).ok().or_else(|| self.0.get(key).cloned())
    }
    fn on(&self, var: &str, key: &str, default: bool) -> bool {
        self.get(var, key).map_or(default, |v| matches!(v.as_str(), "1" | "true" | "yes"))
    }
    fn jobs(&self, var: &str, key: &str, default: &[&str]) -> Vec<String> {
        self.get(var, key).map_or(default.iter().map(|s| s.to_string()).collect(), |v| v.split_whitespace().map(String::from).collect())
    }
    /// The built-in engine, unless engine = ollama or a model is named (an Ollama model, as before the engine existed).
    fn builtin(&self) -> bool {
        cfg!(feature = "builtin") && match self.get("AT_ENGINE", "engine").as_deref() {
            Some("ollama") => false,
            Some("builtin") => true,
            _ => self.get("AT_MODEL", "model").filter(|m| !m.is_empty()).is_none(),
        }
    }
    fn prefix(&self) -> String { self.get("AT_PREFIX", "prefix").filter(|p| !p.is_empty()).unwrap_or("abi".into()) }
    fn log(&self) -> String { self.get("AT_LOG", "log").unwrap_or(format!("{}/.local/share/agent-terminal/usage.jsonl", home())) }
    fn ctx(&self, shell: Shell) -> Ctx {
        Ctx {
            home: home(),
            model: match self.get("AT_MODEL", "model").filter(|m| !m.is_empty()) {
                Some(m) => m,
                None if self.builtin() => "agent-terminal-0.8b (built in)".into(),
                None => "hamitarsln/agent-terminal:0.8b".into(),
            },
            shell,
            auto: self.jobs("AT_AUTO", "runs-alone", &plan::AUTO),
            never: self.jobs("AT_NEVER", "never", &[]),
            join: self.get("AT_JOIN", "join").unwrap_or("-".into()),
        }
    }
}

/// The model's answer line: from the built-in engine, llama-server (AT_LLAMA) or Ollama, or AT_ANSWER in its place.
fn ollama(url: &str, builtin: bool) -> impl FnMut(&Value) -> Result<String, String> + '_ {
    let agent: ureq::Agent = ureq::Agent::config_builder().timeout_global(Some(Duration::from_secs(60))).proxy(None).build().into();
    move |req: &Value| {
        if let Ok(a) = std::env::var("AT_ANSWER") { return Ok(a) }
        #[cfg(feature = "builtin")]
        if builtin && req["raw"] == true {   // a model trained for this terminal; any other goes to Ollama
            let g = if std::env::var("AT_GRAMMAR").as_deref() == Ok("0") { None } else { req["grammar"].as_str() };
            return engine::answer(&home(), req["prompt"].as_str().unwrap_or(""), g);
        }
        let _ = builtin;
        // llama.cpp's server, for measuring against the engine inside
        if let Ok(l) = std::env::var("AT_LLAMA") {
            let o = &req["options"];
            let mut body = json!({"prompt": req["prompt"], "n_predict": o["num_predict"], "temperature": 0, "stop": o["stop"], "cache_prompt": true});
            if std::env::var("AT_GRAMMAR").as_deref() != Ok("0") && req["grammar"].is_string() { body["grammar"] = req["grammar"].clone() }
            let mut r = agent.post(&format!("{}/completion", l.trim_end_matches('/'))).send_json(&body).map_err(|e| format!(" ({e})"))?;
            let v: Value = r.body_mut().read_json().map_err(|e| format!(" ({e})"))?;
            return v["content"].as_str().map(String::from).ok_or_else(|| format!(" ({})", v["error"]));
        }
        let mut req = req.clone();
        if let Some(o) = req.as_object_mut() { o.remove("grammar"); }
        let mut r = agent.post(&format!("{url}/api/generate")).send_json(&req).map_err(|e| format!(" ({e})"))?;
        let v: Value = r.body_mut().read_json().map_err(|e| format!(" ({e})"))?;
        v["response"].as_str().map(String::from).ok_or_else(|| format!(" ({})", v["error"].as_str().unwrap_or("no response")))
    }
}

/// Now as 2026-12-29T10:00:00Z, without a date library.
fn now_utc() -> String {
    let s = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs()) as i64;
    let (days, rem) = (s.div_euclid(86400), s.rem_euclid(86400));
    // days to civil date: Howard Hinnant's algorithm
    let z = days + 719468;
    let era = z.div_euclid(146097);
    let doe = z - era * 146097;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", rem / 3600, rem / 60 % 60, rem % 60)
}

fn append(path: &str, line: &str) {
    use std::io::Write;
    if let Some(dir) = std::path::Path::new(path).parent() { let _ = std::fs::create_dir_all(dir); }
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(path) { let _ = writeln!(f, "{line}"); }
}

fn cmd_plan(args: &[String]) -> i32 {
    let s = Settings::load();
    let mut shell = if cfg!(windows) { Shell::PowerShell } else { Shell::Posix };
    let mut rest = args;
    if rest.first().map(String::as_str) == Some("--shell") {
        shell = if rest.get(1).is_some_and(|x| x.starts_with("power") || x == "pwsh") { Shell::PowerShell } else { Shell::Posix };
        rest = &rest[2.min(rest.len())..];
    }
    if rest.first().map(String::as_str) == Some("--") { rest = &rest[1..] }
    let said = if rest.is_empty() { std::env::var("AT_SAY").unwrap_or_default() } else { rest.join(" ") };
    let ctx = s.ctx(shell);
    let url = s.get("AT_OLLAMA", "ollama").unwrap_or("http://127.0.0.1:11434".into());
    let p = plan::plan(&said, &ctx, &mut ollama(url.trim_end_matches('/'), s.builtin()));
    let prefix = s.prefix();
    if s.on("AT_STEPS", "show-steps", false) {
        for l in &p.steps { eprintln!("\x1b[2m  {l}\x1b[22m") }
    }
    // What use teaches stays on this machine: the sentence, what was offered, what the model heard, what came of it.
    let learn = p.asked && s.on("AT_LEARN", "learn", true);
    let rec = |outcome: Option<&str>| {
        let mut r = json!({"say": said, "entries": p.seen, "line": p.heard, "model": ctx.model, "at": now_utc()});
        if let Some(o) = outcome { r["outcome"] = o.into() }
        r.to_string()
    };
    if let Some(msg) = &p.refused {
        eprintln!("{prefix}: {msg}");
        if learn { append(&s.log(), &rec(Some("declined"))) }
        return 1;
    }
    if p.line.is_empty() { return 1 }
    if p.runs == 0 {
        eprintln!("{prefix}: {}? Enter does it, Ctrl-C drops it.", p.says);
    } else if learn {
        append(&s.log(), &rec(Some("ran")));
    }
    println!("{}\n{}\n{}", p.runs, p.line, if p.runs == 0 && learn { rec(None) } else { String::new() });
    0
}

/// The glue for one shell, with this program's path, the prefix and the log filled in.
fn cmd_init(shell: &str) -> i32 {
    let s = Settings::load();
    let bin = std::env::current_exe().map(|p| p.to_string_lossy().into_owned()).unwrap_or("agent-terminal".into());
    let (text, q): (&str, fn(&str) -> String) = match shell {
        "zsh" => (include_str!("../shell/agent-terminal.zsh"), plan::q_posix),
        "bash" => (include_str!("../shell/agent-terminal.bash"), plan::q_posix),
        "powershell" | "pwsh" => (include_str!("../shell/agent-terminal.ps1"), plan::q_ps),
        _ => { eprintln!("agent-terminal init: zsh, bash or powershell"); return 2 }
    };
    let log = if s.on("AT_LEARN", "learn", true) { s.log() } else { String::new() };
    print!("{}", text.replace("'@BIN@'", &q(&bin)).replace("'@PREFIX@'", &q(&s.prefix())).replace("'@LOG@'", &q(&log)));
    0
}

/// The exam: each case {say, entries, want, cwd?} gets a fresh folder holding exactly its entries, which is also the
/// home folder ({home} in say is its path). The right command is what this code builds from want; the model's is compared.
fn cmd_exam(model: &str, file: &str) -> i32 {
    let Ok(text) = std::fs::read_to_string(file) else { eprintln!("exam: cannot read {file}"); return 2 };
    let s = Settings::load();
    let url = s.get("AT_OLLAMA", "ollama").unwrap_or("http://127.0.0.1:11434".into());
    let mut ask = ollama(url.trim_end_matches('/'), s.builtin());
    let root = std::env::temp_dir().join(format!("agent-terminal-exam-{}", std::process::id()));
    // The jobs that run alone: the defaults, or AT_AUTO to measure other settings (all jobs is the worst case)
    let auto: Vec<String> = std::env::var("AT_AUTO").map(|v| v.split_whitespace().map(String::from).collect())
        .unwrap_or_else(|_| plan::AUTO.iter().map(|x| x.to_string()).collect());
    let (mut n, mut ms) = (0, vec![]);
    let mut count: HashMap<&str, u32> = HashMap::new();
    for (i, line) in text.lines().filter(|l| !l.trim().is_empty()).enumerate() {
        let Ok(mut c) = serde_json::from_str::<Value>(line) else { continue };
        let h = root.join(format!("c{i}"));
        for e in c["entries"].as_array().into_iter().flatten().filter_map(Value::as_str).filter(|e| !e.is_empty()) {
            let p = h.join(e.trim_end_matches('/'));
            if e.ends_with('/') { let _ = std::fs::create_dir_all(&p); } else {
                let _ = std::fs::create_dir_all(p.parent().unwrap());
                let _ = std::fs::write(&p, "");
            }
        }
        let _ = std::fs::create_dir_all(&h);
        let hs = h.to_string_lossy().replace('\\', "/");
        let say = c["say"].as_str().unwrap_or("").replace("{home}", &hs);
        let _ = std::env::set_current_dir(h.join(c["cwd"].as_str().unwrap_or(".")));
        let ctx = Ctx { home: hs.clone(), model: model.into(), ..s.ctx(if cfg!(windows) { Shell::PowerShell } else { Shell::Posix }) };
        let ctx = Ctx { auto: auto.clone(), never: vec![], join: "-".into(), ..ctx };
        let want = c["want"].as_str().unwrap_or("").to_string();
        let exp = if want.is_empty() { String::new() } else { plan::plan(&say, &ctx, &mut |_: &Value| Ok(want.clone())).line };
        let t = std::time::Instant::now();
        let got = plan::plan(&say, &ctx, &mut ask);
        ms.push(t.elapsed().as_millis());
        let v = if want.is_empty() { "label" }
            else if want != "none" && exp.is_empty() { "bad-case" }
            else if got.line == exp { "right" }
            else if got.line.is_empty() { "declined" }
            else if got.runs > 0 { "wrong-ran" }   // did the wrong thing by itself
            else { "wrong-waited" };               // the wrong line waited for Enter
        *count.entry(v).or_default() += 1;
        n += 1;
        c["got"] = got.line.into(); c["runs"] = got.runs.into(); c["exp"] = exp.into(); c["heard"] = got.heard.into(); c["raw"] = got.answer.into(); c["verdict"] = v.into();
        println!("{c}");
    }
    let _ = std::env::set_current_dir(std::env::temp_dir());
    let _ = std::fs::remove_dir_all(&root);
    ms.sort();
    let k = |v| count.get(v).copied().unwrap_or(0);
    println!("{}", json!({"summary": true, "model": model, "runs_alone": if std::env::var("AT_AUTO").is_ok() { auto.join(" ") } else { "default".into() }, "n": n, "right": k("right"), "declined": k("declined"), "wrong-waited": k("wrong-waited"),
                         "wrong-ran": k("wrong-ran"), "bad-case": k("bad-case"), "median_ms": ms.get(ms.len().saturating_sub(1) / 2).copied().unwrap_or(0)}));
    0
}

fn cmd_fetch() -> i32 {
    #[cfg(feature = "builtin")]
    return match engine::fetch(&home()) { Ok(p) => { println!("{}", p.display()); 0 } Err(e) => { eprintln!("agent-terminal: fetch failed{e}"); 1 } };
    #[cfg(not(feature = "builtin"))]
    { eprintln!("agent-terminal: this build has no built-in engine; it uses Ollama"); 2 }
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let code = match args.first().map(String::as_str) {
        Some("plan") => cmd_plan(&args[1..]),
        Some("init") => cmd_init(args.get(1).map_or("", String::as_str)),
        Some("exam") if args.len() == 3 => cmd_exam(&args[1], &args[2]),
        Some("fetch") => cmd_fetch(),
        Some("--version") => { println!("agent-terminal {}", env!("CARGO_PKG_VERSION")); 0 }
        _ => {
            eprintln!("agent-terminal init zsh|bash|powershell · agent-terminal plan SENTENCE · agent-terminal exam MODEL FILE · agent-terminal fetch");
            2
        }
    };
    std::process::exit(code);
}
