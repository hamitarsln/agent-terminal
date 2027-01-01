// Agent Terminal: a window with the user's shell in it and the agent terminal already loaded, on macOS, Linux and Windows.
// It starts Ollama when it opens (if nothing answers and start-model is not false) and stops only what it started.
// If the default model is chosen and not there, it downloads it.
// Self-test: AGENT_TERMINAL_TYPE="keys\r" AGENT_TERMINAL_DUMP=/path/out.txt [AGENT_TERMINAL_WAIT=sec]
// [AGENT_TERMINAL_SETTINGS_JS=js] run the binary directly. AGENT_TERMINAL_CLI picks the agent-terminal program.
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use portable_pty::{native_pty_system, ChildKiller, CommandBuilder, MasterPty, PtySize};
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::{sleep, spawn};
use std::time::{Duration, Instant};
use tauri::ipc::{Channel, InvokeResponseBody};
use tauri::menu::{Menu, MenuItem, PredefinedMenuItem, Submenu};
use tauri::webview::Color;
use tauri::{AppHandle, Emitter, Manager, RunEvent, Theme, WebviewUrl, WebviewWindowBuilder, WindowEvent};

// Settings: one "key = value" per line in ~/.config/agent-terminal/config, the file agent-terminal itself reads on
// every sentence. Settings… edits it in a window; the file is written with the defaults on first start.
fn home() -> String {
    std::env::var("HOME").ok().filter(|h| !h.is_empty()).or(std::env::var("USERPROFILE").ok()).unwrap_or_default()
}
fn config_path() -> PathBuf {
    Path::new(&home()).join(".config/agent-terminal/config")
}
// The last four are read by agent-terminal itself; Settings has no field for them, and a save keeps them.
const KNOWN: [&str; 16] = ["prefix", "model", "start-model", "runs-alone", "never", "show-steps", "font-family", "font-size",
    "line-height", "background", "foreground", "accent", "learn", "log", "join", "ollama"];
type Config = HashMap<String, String>;
/// The best model so far (model/ROUNDS.md): the default, and the one the app installs by itself.
const BEST: &str = "hamitarsln/agent-terminal:0.8b";

fn config_text(v: &Config) -> String {
    let one = |k: &str| v.get(k).map_or(String::new(), |s| s.split(['\r', '\n']).collect::<Vec<_>>().join(" ").trim().to_string());
    let mut t = format!(r#"# Agent Terminal settings. One "key = value" per line; # starts a note.
# Settings… changes them in a window. The look applies at once, the rest from the next sentence, a new prefix in a new window.

# The word that starts a sentence for the agent: abi make a folder called photos
prefix = {}
# The local model, through Ollama. agent-terminal is trained for this terminal (Turkish and English); any Ollama chat model works.
model = {}
# Start the model when the app opens, and stop it when the app closes.
start-model = {}
# Jobs that run without asking, and jobs that are never done. Every other job waits for Enter.
runs-alone = {}
never = {}
# Dim lines after each sentence: what the model was asked, what it understood, the command and why it runs or waits.
show-steps = {}

font-family = {}
font-size = {}
line-height = {}
background = {}
foreground = {}
accent = {}
"#, one("prefix"), one("model"), one("start-model"), one("runs-alone"), one("never"), one("show-steps"), one("font-family"),
        one("font-size"), one("line-height"), one("background"), one("foreground"), one("accent"));
    for k in &KNOWN[12..] {
        if v.contains_key(*k) { t += &format!("{k} = {}\n", one(k)) }
    }
    t
}

fn defaults() -> Config {
    let font = if cfg!(target_os = "macos") { "SF Mono" } else if cfg!(windows) { "Consolas" } else { "DejaVu Sans Mono" };
    [("prefix", "abi"), ("model", BEST), ("start-model", "true"),
     ("runs-alone", "make-folder make-file go show clear where whoami date back read head tail search find zip"), ("never", ""),
     ("show-steps", "false"), ("font-family", font), ("font-size", "14"), ("line-height", "1.3"), ("background", "#0b0b0b"),
     ("foreground", "#e8e8e3"), ("accent", "#e3242b")].into_iter().map(|(k, v)| (k.into(), v.into())).collect()
}

/// The file's values, and what in it is not understood.
fn read_config() -> (Config, Vec<String>) {
    let path = config_path();
    if !path.exists() {
        let _ = std::fs::create_dir_all(path.parent().unwrap());
        let _ = std::fs::write(&path, config_text(&defaults()));
    }
    let text = std::fs::read_to_string(&path).unwrap_or_else(|_| config_text(&defaults()));
    let (mut c, mut bad) = (Config::new(), vec![]);
    for l in text.lines().map(str::trim).filter(|l| !l.is_empty() && !l.starts_with('#')) {
        match l.split_once('=') {
            Some((k, v)) if KNOWN.contains(&k.trim()) => { c.insert(k.trim().into(), v.trim().into()); }
            Some((k, _)) => bad.push(k.trim().into()),
            None => bad.push(l.into()),
        }
    }
    (c, bad)
}

fn hex(v: &str) -> Option<u32> {
    v.strip_prefix('#').filter(|h| h.len() == 6).and_then(|h| u32::from_str_radix(h, 16).ok())
}
fn color(n: u32) -> Color {
    Color((n >> 16) as u8, (n >> 8) as u8, n as u8, 255)
}
fn background(c: &Config) -> Color {
    color(c.get("background").and_then(|v| hex(v)).unwrap_or(0x0b0b0b))
}

/// The terminal's look, as the page reads it. A bad value is a problem to show, never a crash.
fn look(c: &Config, bad: &mut Vec<String>) -> Value {
    let mut l = serde_json::Map::new();
    if let Some(f) = c.get("font-family").filter(|f| !f.is_empty()) {
        l.insert("fontFamily".into(), json!(format!("\"{f}\", ui-monospace, Menlo, Consolas, monospace")));
    }
    for (k, js, lo, hi) in [("font-size", "fontSize", 6.0, 72.0), ("line-height", "lineHeight", 1.0, 3.0)] {
        match c.get(k).map(|v| v.parse::<f64>()) {
            Some(Ok(n)) if (lo..=hi).contains(&n) => { l.insert(js.into(), json!(n)); }
            Some(_) => bad.push(k.into()),
            None => {}
        }
    }
    for k in ["background", "foreground", "accent"] {
        match c.get(k) {
            Some(v) if hex(v).is_some() => { l.insert(k.into(), json!(v)); }
            Some(_) => bad.push(k.into()),
            None => {}
        }
    }
    Value::Object(l)
}

// The shell, and the glue that loads the user's own files first and then the agent terminal.
#[derive(Clone, Copy)]
enum Kind { Zsh, Bash, Pwsh }

fn which(name: &str) -> Option<PathBuf> {
    let path = std::env::var_os("PATH").unwrap_or_default();
    std::env::split_paths(&path).chain(["/bin", "/usr/bin", "/usr/local/bin", "/opt/homebrew/bin"].map(PathBuf::from))
        .map(|d| d.join(name)).find(|p| p.is_file())
}

/// Unix: $SHELL if it is zsh or bash 4 or later, else a bash 4 from Homebrew, else zsh if there is one, else bash.
/// macOS ships bash 3.2 as /bin/bash, which the glue cannot run. Windows: pwsh, else Windows PowerShell.
fn shell() -> (PathBuf, Kind) {
    if cfg!(windows) {
        let p = which("pwsh.exe").or_else(|| which("powershell.exe")).unwrap_or("powershell.exe".into());
        return (p, Kind::Pwsh);
    }
    let s = std::env::var("SHELL").unwrap_or_default();
    match Path::new(&s).file_name().and_then(|n| n.to_str()) {
        Some("zsh") => (s.into(), Kind::Zsh),
        Some("bash") if bash4(Path::new(&s)) => (s.into(), Kind::Bash),
        Some("bash") if bash4(Path::new(BREW[0])) || bash4(Path::new(BREW[1])) =>
            (BREW.iter().map(PathBuf::from).find(|b| bash4(b)).unwrap(), Kind::Bash),
        _ => match which("zsh") {
            Some(z) => (z, Kind::Zsh),
            None => (which("bash").unwrap_or("/bin/bash".into()), Kind::Bash),
        },
    }
}

const BREW: [&str; 2] = ["/opt/homebrew/bin/bash", "/usr/local/bin/bash"];
fn bash4(p: &Path) -> bool {
    std::process::Command::new(p).args(["-c", "echo ${BASH_VERSINFO[0]}"]).output().ok()
        .and_then(|o| String::from_utf8(o.stdout).ok()?.trim().parse::<u32>().ok()).is_some_and(|v| v >= 4)
}

/// agent-terminal: AGENT_TERMINAL_CLI, else the copy bundled next to this program, else the one on the shell's PATH.
fn cli() -> String {
    if let Some(p) = std::env::var_os("AGENT_TERMINAL_CLI").filter(|p| !p.is_empty()) {
        return p.to_string_lossy().into();
    }
    let name = if cfg!(windows) { "agent-terminal.exe" } else { "agent-terminal" };
    std::env::current_exe().ok().and_then(|e| Some(e.parent()?.join(name))).filter(|p| p.is_file())
        .map_or("agent-terminal".into(), |p| p.to_string_lossy().into())
}

fn q_posix(s: &str) -> String { format!("'{}'", s.replace('\'', "'\\''")) }
fn q_ps(s: &str) -> String { format!("'{}'", s.replace('\'', "''")) }

/// Writes the start-up files for this shell and returns its arguments and extra environment.
fn glue(kind: Kind, cli: &str, bad: &[String]) -> (Vec<String>, Vec<(String, String)>) {
    // The user's own folder: /tmp is shared on Linux, and a file another user put there would run in this shell.
    let tmp = if cfg!(windows) { std::env::temp_dir() } else { Path::new(&home()).join(".cache") }.join("agent-terminal");
    let say_bad = format!("config: not understood: {}", bad.join(", "));
    match kind {
        // zsh reads these instead of the user's own files, and each one reads the user's own first. .zshrc puts
        // ZDOTDIR back, so a login shell's .zlogin is the user's own.
        Kind::Zsh => {
            let dir = tmp.join("zdotdir");
            let _ = std::fs::create_dir_all(&dir);
            let rc = format!(r#"ZDOTDIR=$HOME
[[ -r $HOME/.zshrc ]] && source $HOME/.zshrc
eval "$({} init zsh)"
{}
[[ -n $AGENT_TERMINAL_DUMP ]] && unset HISTFILE
cd ~
print -P "%F{{8}}$AT_PREFIX + a sentence · $AT_PREFIX make a folder called photos%f"
"#, q_posix(cli), if bad.is_empty() { String::new() } else { format!("print -P {}", q_posix(&format!("%F{{1}}{say_bad}%f"))) });
            for (name, text) in [(".zshenv", "[[ -r $HOME/.zshenv ]] && source $HOME/.zshenv\n"),
                                 (".zprofile", "[[ -r $HOME/.zprofile ]] && source $HOME/.zprofile\n"), (".zshrc", &rc)] {
                let _ = std::fs::write(dir.join(name), text);
            }
            (vec!["-l".into(), "-i".into()], vec![("ZDOTDIR".into(), dir.to_string_lossy().into())])
        }
        Kind::Bash => {
            let dir = tmp.join("shell");
            let _ = std::fs::create_dir_all(&dir);
            let file = dir.join("bashrc");
            let _ = std::fs::write(&file, format!(r#"[ -r ~/.bashrc ] && . ~/.bashrc
eval "$({} init bash)"
{}
[ -n "$AGENT_TERMINAL_DUMP" ] && unset HISTFILE
cd ~
printf '\033[90m%s + a sentence · %s make a folder called photos\033[0m\n' "$AT_PREFIX" "$AT_PREFIX"
"#, q_posix(cli), if bad.is_empty() { String::new() } else { format!(r"printf '\033[31m%s\033[0m\n' {}", q_posix(&say_bad)) }));
            (vec!["--rcfile".into(), file.to_string_lossy().into(), "-i".into()], vec![])
        }
        // -NoProfile, because this file loads the profiles itself, then the agent terminal. It is read with
        // Invoke-Expression rather than dot-sourced, so the execution policy (Restricted by default in Windows
        // PowerShell) does not stop it; the profiles still load under the user's own policy.
        Kind::Pwsh => {
            let dir = tmp.join("shell");
            let _ = std::fs::create_dir_all(&dir);
            let file = dir.join("profile.ps1");
            let _ = std::fs::write(&file, format!("\u{feff}{}", format!(r#"foreach ($p in $PROFILE.AllUsersAllHosts, $PROFILE.AllUsersCurrentHost, $PROFILE.CurrentUserAllHosts, $PROFILE.CurrentUserCurrentHost) {{ if ($p -and (Test-Path $p)) {{ . $p }} }}
& {} init powershell | Out-String | Invoke-Expression
{}
if ($env:AGENT_TERMINAL_DUMP) {{ try {{ Set-PSReadLineOption -HistorySaveStyle SaveNothing }} catch {{}} }}
Set-Location ~
Write-Host "$env:AT_PREFIX + a sentence · $env:AT_PREFIX make a folder called photos" -ForegroundColor DarkGray
"#, q_ps(cli), if bad.is_empty() { String::new() } else { format!("Write-Host {} -ForegroundColor Red", q_ps(&say_bad)) })));
            let run = format!("Invoke-Expression ([IO.File]::ReadAllText({}))", q_ps(&file.to_string_lossy()));
            (["-NoLogo", "-NoProfile", "-NoExit", "-Command", &run].map(String::from).to_vec(), vec![])
        }
    }
}

struct Pty {
    master: Box<dyn MasterPty + Send>,
    writer: Box<dyn Write + Send>,
    killer: Box<dyn ChildKiller + Send + Sync>,
}

#[derive(Default)]
struct St {
    pty: Mutex<Option<Pty>>,
    server: Mutex<Option<Child>>,                    // the `ollama serve` this app started, if it did
    pulls: Mutex<HashMap<String, Arc<AtomicBool>>>,  // models being downloaded, by name, with their stop flag
    settings_js: Mutex<Option<String>>,              // AGENT_TERMINAL_SETTINGS_JS, until the settings page is shown
}

/// The shell in a pty. What it prints goes to the page through `out`; when it ends, the app ends.
fn start_pty(app: &AppHandle, cols: u16, rows: u16, out: Channel<InvokeResponseBody>) -> Result<Pty, String> {
    let (c, mut bad) = read_config();
    let _ = look(&c, &mut bad);   // a bad look value is said in the shell too
    let (exe, kind) = shell();
    let (args, env) = glue(kind, &cli(), &bad);
    let mut cmd = CommandBuilder::new(exe);
    cmd.args(args);
    for (k, v) in env { cmd.env(k, v) }
    cmd.env("TERM", "xterm-256color");
    cmd.env("COLORTERM", "truecolor");
    cmd.env("TERM_PROGRAM", "AgentTerminal");
    if std::env::var_os("LANG").is_none() { cmd.env("LANG", "en_US.UTF-8") }
    cmd.cwd(home());
    let pair = native_pty_system().openpty(PtySize { rows, cols, pixel_width: 0, pixel_height: 0 }).map_err(|e| e.to_string())?;
    let mut child = pair.slave.spawn_command(cmd).map_err(|e| e.to_string())?;
    drop(pair.slave);
    let killer = child.clone_killer();
    let mut reader = pair.master.try_clone_reader().map_err(|e| e.to_string())?;
    let writer = pair.master.take_writer().map_err(|e| e.to_string())?;
    // Raw bytes reach the page as an ArrayBuffer; xterm joins split UTF-8 itself.
    spawn(move || {
        let mut buf = vec![0u8; 65536];
        while let Ok(n @ 1..) = reader.read(&mut buf) {
            if out.send(InvokeResponseBody::Raw(buf[..n].to_vec())).is_err() { break }
        }
    });
    let a = app.clone();
    spawn(move || { let _ = child.wait(); a.exit(0); });
    Ok(Pty { master: pair.master, writer, killer })
}

fn write_pty(app: &AppHandle, s: &str) {
    if let Some(p) = app.state::<St>().pty.lock().unwrap().as_mut() {
        let _ = p.writer.write_all(s.as_bytes()).and_then(|_| p.writer.flush());
    }
}

// The terminal page: its look, then keys in, sizes and the start.
#[tauri::command]
fn get_look() -> Value {
    look(&read_config().0, &mut vec![])
}

#[tauri::command]
fn pty_start(app: AppHandle, cols: u16, rows: u16, on_data: Channel<InvokeResponseBody>) -> Result<(), String> {
    let st = app.state::<St>();
    let mut p = st.pty.lock().unwrap();
    if p.is_some() { return Ok(()) }
    *p = Some(start_pty(&app, cols.max(2), rows.max(2), on_data)?);
    drop(p);
    self_test(&app);
    Ok(())
}

#[tauri::command]
fn pty_write(app: AppHandle, d: String) {
    write_pty(&app, &d)
}

#[tauri::command]
fn pty_resize(app: AppHandle, cols: u16, rows: u16) {
    if let Some(p) = app.state::<St>().pty.lock().unwrap().as_ref() {
        let _ = p.master.resize(PtySize { rows: rows.max(2), cols: cols.max(2), pixel_width: 0, pixel_height: 0 });
    }
}

fn self_test(app: &AppHandle) {
    let (Ok(keys), Ok(out)) = (std::env::var("AGENT_TERMINAL_TYPE"), std::env::var("AGENT_TERMINAL_DUMP")) else { return };
    if let Ok(js) = std::env::var("AGENT_TERMINAL_SETTINGS_JS") {   // the settings window, driven by a script, before the keys
        *app.state::<St>().settings_js.lock().unwrap() = Some(js);
        open_settings(app);
    }
    let wait = std::env::var("AGENT_TERMINAL_WAIT").ok().and_then(|w| w.parse::<f64>().ok()).unwrap_or(4.0);
    let app = app.clone();
    spawn(move || {
        sleep(Duration::from_secs(2));
        write_pty(&app, &keys.replace("\\r", "\r"));
        sleep(Duration::from_secs_f64(wait.max(0.0)));
        let Some(w) = app.get_webview_window("main") else { return app.exit(1) };
        let a = app.clone();
        let _ = w.eval_with_callback("dump()", move |r| {
            let _ = std::fs::write(&out, serde_json::from_str::<String>(&r).unwrap_or_default());
            a.exit(0);
        });
    });
}

// Ollama, over its HTTP API. Something that already answers is left alone.
fn ollama_url(c: &Config) -> String {
    std::env::var("AT_OLLAMA").ok().or(c.get("ollama").cloned()).filter(|u| !u.is_empty())
        .unwrap_or("http://127.0.0.1:11434".into()).trim_end_matches('/').into()
}
fn agent(timeout: Option<Duration>) -> ureq::Agent {
    ureq::Agent::config_builder().timeout_global(timeout).timeout_connect(Some(Duration::from_secs(2))).proxy(None)
        .http_status_as_error(false).build().into()
}
fn refused(e: &ureq::Error) -> bool {
    matches!(e, ureq::Error::ConnectionFailed) || matches!(e, ureq::Error::Io(io) if io.kind() == std::io::ErrorKind::ConnectionRefused)
}

/// The models Ollama has, smallest first; None when it does not answer.
fn models(url: &str) -> Option<Vec<Value>> {
    let mut r = agent(Some(Duration::from_secs(3))).get(&format!("{url}/api/tags")).call().ok()?;
    if r.status() != 200 { return None }
    let v: Value = r.body_mut().read_json().ok()?;
    let mut m: Vec<(String, u64, String)> = v["models"].as_array()?.iter().filter_map(|m| {
        let n = m["name"].as_str()?;
        Some((n.strip_suffix(":latest").unwrap_or(n).to_string(), m["size"].as_u64().unwrap_or(0), m["digest"].as_str().unwrap_or("").to_string()))
    }).collect();
    m.sort_by_key(|x| x.1);
    Some(m.into_iter().map(|(name, size, digest)| json!({ "name": name, "size": size, "digest": digest })).collect())
}

/// Starts `ollama serve` if nothing answers and this app has not started one that still runs. Blocks up to a second.
fn ensure_server(app: &AppHandle) {
    let url = ollama_url(&read_config().0);
    if agent(Some(Duration::from_secs(1))).get(&format!("{url}/api/tags")).call().is_ok_and(|r| r.status() == 200) { return }
    let st = app.state::<St>();
    let mut s = st.server.lock().unwrap();
    if s.as_mut().is_some_and(|c| matches!(c.try_wait(), Ok(None))) { return }
    // A login shell, so a GUI app finds ollama where the user's PATH has it.
    #[cfg(unix)]
    let mut cmd = { let mut c = Command::new(shell().0); c.args(["-lc", "exec ollama serve"]); c };
    #[cfg(windows)]
    let mut cmd = {
        use std::os::windows::process::CommandExt;
        let mut c = Command::new("ollama");
        c.arg("serve").creation_flags(0x0800_0000);   // CREATE_NO_WINDOW
        c
    };
    *s = cmd.stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().ok();
}

/// The model the settings name, ready to answer: the server started (unless start-model is false) and, when the
/// default model is the one named and Ollama does not have it, that model downloaded. Any other model is the user's to install.
fn ready(app: &AppHandle) {
    let (c, _) = read_config();
    let starts = c.get("start-model").map(String::as_str) != Some("false");
    if starts { ensure_server(app) }
    if c.get("model").is_some_and(|m| m != BEST) { return }
    let url = ollama_url(&c);
    for _ in 0..if starts { 40 } else { 1 } {
        if let Some(list) = models(&url) {
            if !list.iter().any(|m| m["name"] == BEST) { pull(app.clone(), BEST.into(), false) }
            return;
        }
        sleep(Duration::from_millis(250));
    }
    if starts { let _ = app.emit_to("main", "pulling", json!({ "name": BEST, "end": true, "error": "Ollama does not answer. Is it installed? ollama.com/download" })); }
}

fn stop_server(app: &AppHandle) {
    if let Some(mut c) = app.state::<St>().server.lock().unwrap().take() {
        // SIGTERM, so Ollama stops its model runners too.
        #[cfg(unix)]
        let _ = Command::new("kill").args(["-TERM", &c.id().to_string()]).status();
        #[cfg(windows)]
        let _ = c.kill();
        let _ = c.try_wait();
    }
}

/// A name Ollama can have: model, model:tag or owner/model:tag.
fn model_name(name: &str) -> bool {
    let ok = |s: &str| !s.is_empty() && s.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || "._-".contains(c));
    let (path, tag) = name.split_once(':').unwrap_or((name, "latest"));
    ok(tag) && path.split('/').count() <= 2 && path.split('/').all(ok)
}

/// Download a model through Ollama's own API. Its progress lines go to both windows as they come; a model
/// stopped half way resumes where it was the next time. If Ollama does not answer, start it once and try again.
fn pull(app: AppHandle, name: String, retry: bool) {
    if !model_name(&name) { return }
    let stop = Arc::new(AtomicBool::new(false));
    {
        let st = app.state::<St>();
        let mut p = st.pulls.lock().unwrap();
        if p.contains_key(&name) { return }
        p.insert(name.clone(), stop.clone());
    }
    spawn(move || {
        let tell = |o: Value| { let _ = app.emit("pulling", o); };
        let url = ollama_url(&read_config().0);
        let mut end = json!({ "name": name, "end": true });
        match agent(None).post(&format!("{url}/api/pull")).send_json(json!({ "model": name })) {
            Err(e) if retry && refused(&e) => {
                app.state::<St>().pulls.lock().unwrap().remove(&name);
                ensure_server(&app);
                sleep(Duration::from_secs(3));
                return pull(app, name, false);
            }
            Err(e) => end["error"] = json!(if refused(&e) { "Ollama does not answer".into() } else { e.to_string() }),
            Ok(r) if r.status() != 200 => end["error"] = json!(format!("Ollama answered {}", r.status())),
            Ok(r) => {
                let mut last = Instant::now() - Duration::from_secs(1);
                for line in BufReader::new(r.into_body().into_reader()).lines() {
                    if stop.load(Ordering::Relaxed) { break }
                    let Ok(line) = line else { break };
                    let Ok(mut j) = serde_json::from_str::<Value>(&line) else { continue };
                    if let Some(e) = j["error"].as_str() { end["error"] = json!(e); break }
                    if j["status"] == "success" { end["ok"] = json!(true); break }
                    if j.get("completed").is_some() && last.elapsed() < Duration::from_millis(100) { continue }   // ten a second is enough for a bar
                    last = Instant::now();
                    j["name"] = json!(name);
                    tell(j);
                }
                if end.get("ok").is_none() && end.get("error").is_none() {
                    end["error"] = json!(if stop.load(Ordering::Relaxed) { "Stopped" } else { "Ollama stopped before the end" });
                }
            }
        }
        app.state::<St>().pulls.lock().unwrap().remove(&name);
        end["models"] = json!(models(&url).unwrap_or_default());
        tell(end);
    });
}

// Settings…: a window over the same file. What it saves is written to the file, then read back like any edit, so the
// window and the file never disagree. The look applies at once; agent-terminal reads the rest at the next sentence.
fn open_settings(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("settings") { let _ = w.set_focus(); return }
    let app = app.clone();
    // Off the event thread: on Windows, building a window inside a menu or command handler can deadlock.
    spawn(move || {
        let b = WebviewWindowBuilder::new(&app, "settings", WebviewUrl::App("settings.html".into()))
            .title("Settings").inner_size(620.0, 760.0).min_inner_size(520.0, 420.0).center()
            .theme(Some(Theme::Dark)).background_color(color(0x0b0b0b));
        #[cfg(target_os = "macos")]
        let b = b.title_bar_style(tauri::TitleBarStyle::Overlay);
        let _ = b.build();
    });
}

fn open_in_editor(path: &Path) {
    #[cfg(target_os = "macos")]
    let _ = Command::new("open").arg("-t").arg(path).spawn();
    #[cfg(windows)]
    let _ = Command::new("notepad.exe").arg(path).spawn();
    #[cfg(all(unix, not(target_os = "macos")))]
    let _ = Command::new("xdg-open").arg(path).spawn();
}

#[tauri::command]
async fn settings(app: AppHandle, t: String, v: Option<Config>, name: Option<String>) -> Result<Value, String> {
    let st = app.state::<St>();
    match t.as_str() {
        "data" => {
            let (c, _) = read_config();
            let url = ollama_url(&c);
            let mut list = models(&url);
            if list.is_none() && c.get("start-model").map(String::as_str) != Some("false") {
                ensure_server(&app);   // the list needs the server: start it and wait for it a little
                for _ in 0..20 {
                    if list.is_some() { break }
                    sleep(Duration::from_millis(250));
                    list = models(&url);
                }
            }
            let pulling: Vec<String> = st.pulls.lock().unwrap().keys().cloned().collect();
            return Ok(json!({ "values": c, "models": list.unwrap_or_default(), "pulling": pulling }));
        }
        "shown" => {
            if let (Some(js), Some(w)) = (st.settings_js.lock().unwrap().take(), app.get_webview_window("settings")) {
                let _ = w.eval(js);
            }
        }
        "edit" => open_in_editor(&config_path()),
        "close" => { if let Some(w) = app.get_webview_window("settings") { let _ = w.close(); } }
        "pull" => pull(app.clone(), name.unwrap_or_default(), true),
        "stop" => { if let Some(f) = st.pulls.lock().unwrap().get(&name.unwrap_or_default()) { f.store(true, Ordering::Relaxed) } }
        "save" => {
            let (mut c, _) = read_config();
            let (was_model, was_prefix) = (c.get("model").cloned(), c.get("prefix").cloned());
            for (k, val) in v.unwrap_or_default() {
                if KNOWN.contains(&k.as_str()) { c.insert(k, val); }
            }
            std::fs::write(config_path(), config_text(&c)).map_err(|e| e.to_string())?;
            let (c, mut bad) = read_config();
            if c.get("model") != was_model.as_ref() {
                let a = app.clone();
                spawn(move || ready(&a));   // a new model needs its server
            }
            let l = look(&c, &mut bad);
            let _ = app.emit_to("main", "look", l);
            if let Some(w) = app.get_webview_window("main") { let _ = w.set_background_color(Some(background(&c))); }
            // The shell read its prefix when it started, so a new one works from the next start.
            return Ok(json!({ "problems": bad, "prefix": c.get("prefix") != was_prefix.as_ref() }));
        }
        _ => {}
    }
    Ok(Value::Null)
}

fn menu(app: &AppHandle) -> tauri::Result<Menu<tauri::Wry>> {
    let settings = MenuItem::with_id(app, "settings", "Settings…", true, Some("CmdOrCtrl+,"))?;
    let sep = PredefinedMenuItem::separator(app)?;
    #[cfg(target_os = "macos")]
    return Menu::with_items(app, &[
        &Submenu::with_items(app, "Agent Terminal", true, &[&settings, &sep, &PredefinedMenuItem::quit(app, Some("Quit Agent Terminal"))?])?,
        &Submenu::with_items(app, "Edit", true, &[&PredefinedMenuItem::copy(app, None)?, &PredefinedMenuItem::paste(app, None)?,
            &PredefinedMenuItem::select_all(app, None)?])?,
        &Submenu::with_items(app, "Window", true, &[&PredefinedMenuItem::close_window(app, None)?, &PredefinedMenuItem::minimize(app, None)?])?,
    ]);
    // Elsewhere Ctrl-C and Ctrl-V belong to the shell: the page copies and pastes on Ctrl-Shift-C and Ctrl-Shift-V,
    // and these items do the same.
    #[cfg(not(target_os = "macos"))]
    return Menu::with_items(app, &[
        &Submenu::with_items(app, "File", true, &[&settings, &sep, &MenuItem::with_id(app, "quit", "Quit", true, None::<&str>)?])?,
        &Submenu::with_items(app, "Edit", true, &[&MenuItem::with_id(app, "copy", "Copy", true, None::<&str>)?,
            &MenuItem::with_id(app, "paste", "Paste", true, None::<&str>)?])?,
    ]);
}

fn main() {
    let app = tauri::Builder::default()
        .plugin(tauri_plugin_window_state::Builder::new()
            .with_state_flags(tauri_plugin_window_state::StateFlags::SIZE | tauri_plugin_window_state::StateFlags::POSITION
                | tauri_plugin_window_state::StateFlags::MAXIMIZED | tauri_plugin_window_state::StateFlags::FULLSCREEN)
            .with_denylist(&["settings"]).build())
        .manage(St::default())
        .invoke_handler(tauri::generate_handler![get_look, pty_start, pty_write, pty_resize, settings])
        .menu(menu)
        .on_menu_event(|app, e| match e.id().as_ref() {
            "settings" => open_settings(app),
            "quit" => app.exit(0),
            id @ ("copy" | "paste") => { let _ = app.emit_to("main", "edit", id); }
            _ => {}
        })
        .on_window_event(|w, e| {
            if w.label() == "main" && matches!(e, WindowEvent::Destroyed) { w.app_handle().exit(0) }   // the terminal is the app
        })
        .setup(|app| {
            let (c, _) = read_config();
            let a = app.handle().clone();
            spawn(move || ready(&a));
            let b = WebviewWindowBuilder::new(app, "main", WebviewUrl::App("index.html".into()))
                .title("Agent Terminal").inner_size(920.0, 580.0).center().theme(Some(Theme::Dark)).background_color(background(&c));
            #[cfg(target_os = "macos")]
            let b = b.title_bar_style(tauri::TitleBarStyle::Transparent).hidden_title(true);
            b.build()?;
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("Agent Terminal could not start");
    app.run(|app, e| {
        if let RunEvent::Exit = e {
            if let Some(p) = app.state::<St>().pty.lock().unwrap().as_mut() { let _ = p.killer.kill(); }   // SIGHUP to the shell
            stop_server(app);
        }
    });
}

#[test]
fn model_names() {
    for n in [BEST, "qwen3.5:4b", "agent-terminal"] { assert!(model_name(n), "{n}") }
    for n in ["", "a/b/c:d", "/a", "a/", "a:", "a b", "a\nb"] { assert!(!model_name(n), "{n:?}") }
}
