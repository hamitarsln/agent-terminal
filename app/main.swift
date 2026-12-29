// Agent Terminal: a window with a real zsh in it, the agent terminal already loaded.
// It starts the local model when it opens (if nothing serves it yet) and stops it when it closes.
// Self-test: AGENT_TERMINAL_TYPE="keys\r" AGENT_TERMINAL_DUMP=/path/out.txt [AGENT_TERMINAL_WAIT=sec] [AGENT_TERMINAL_SETTINGS_JS=js] run the binary directly.
import Cocoa
import WebKit

let env = ProcessInfo.processInfo.environment
let project = env["AGENT_TERMINAL_PROJECT"] ?? (Bundle.main.object(forInfoDictionaryKey: "ProjectDir") as? String ?? "")
let web = Bundle.main.resourceURL!.appendingPathComponent("web")
let sh = { (s: String) in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

// Settings: one "key = value" per line in ~/.config/agent-terminal/config. Settings… (Cmd-,) edits them in a window;
// the file is written with the defaults on first start.
let configPath = NSHomeDirectory() + "/.config/agent-terminal/config"
func configText(_ v: [String: String]) -> String {
  let one = { (k: String) in (v[k] ?? "").components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
  return """
    # Agent Terminal settings. One "key = value" per line; # starts a note.
    # Settings… (Cmd-,) changes them in a window. Edited here, they apply when Agent Terminal opens again.

    # The word that starts a sentence for the agent: abi make a folder called photos
    prefix = \(one("prefix"))
    # The local model, through Ollama. agent-terminal is trained for this terminal (Turkish and English); any Ollama chat model works.
    model = \(one("model"))
    # Start the model when the app opens, and stop it when the app closes.
    start-model = \(one("start-model"))
    # Jobs that run without asking, and jobs that are never done. Every other job waits for Enter.
    runs-alone = \(one("runs-alone"))
    never = \(one("never"))
    # Dim lines after each sentence: what the model was asked, what it understood, the command and why it runs or waits.
    show-steps = \(one("show-steps"))

    font-family = \(one("font-family"))
    font-size = \(one("font-size"))
    line-height = \(one("line-height"))
    background = \(one("background"))
    foreground = \(one("foreground"))
    accent = \(one("accent"))

    """
}
let defaultConfig = configText(["prefix": "abi", "model": "qwen2.5:1.5b", "start-model": "true", "runs-alone": "make-folder make-file go show clear where whoami date back read head tail search find zip", "never": "", "show-steps": "false", "font-family": "SF Mono", "font-size": "14",
  "line-height": "1.3", "background": "#0b0b0b", "foreground": "#e8e8e3", "accent": "#e3242b"])
let known: Set = ["prefix", "model", "start-model", "runs-alone", "never", "show-steps", "font-family", "font-size", "line-height", "background", "foreground", "accent"]
var config: [String: String] = [:], problems: [String] = []
func readConfig() {
  config = [:]; problems = []
  let fm = FileManager.default
  if !fm.fileExists(atPath: configPath) {
    try? fm.createDirectory(atPath: (configPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? defaultConfig.write(toFile: configPath, atomically: true, encoding: .utf8)
  }
  for line in ((try? String(contentsOfFile: configPath, encoding: .utf8)) ?? defaultConfig).split(separator: "\n") {
    let l = line.trimmingCharacters(in: .whitespaces)
    if l.isEmpty || l.hasPrefix("#") { continue }
    guard let eq = l.firstIndex(of: "=") else { problems.append(l); continue }
    let k = l[..<eq].trimmingCharacters(in: .whitespaces), v = l[l.index(after: eq)...].trimmingCharacters(in: .whitespaces)
    if !known.contains(k) { problems.append(k) } else { config[k] = v }
  }
}
func hex(_ k: String) -> Int? {
  guard let v = config[k], v.count == 7, v.hasPrefix("#"), let n = Int(v.dropFirst(), radix: 16) else { return nil }
  return n
}

// zsh reads these instead of the user's own files, and each one reads the user's own first.
let zdot = NSTemporaryDirectory() + "agent-terminal-zdotdir"

// What can change while the shell runs. The shell reads this file before each prompt and at each Enter,
// and applies it only when its revision is newer than the one it has.
func writeSettings() {
  // Job names are words of a-z and -, so they go into the shell as they are; anything else is not understood.
  let jobs = { (v: String) -> String in
    v.split(separator: " ").map(String.init).filter { w in
      w.range(of: "^[a-z]+(-[a-z]+)*$", options: .regularExpression) != nil || { problems.append("job " + w); return false }()
    }.joined(separator: " ")
  }
  let rev = Int(Date().timeIntervalSince1970 * 1000)
  let text = """
    (( ${_at_rev:-0} < \(rev) )) || return 0
    _at_rev=\(rev)
    \(config["prefix"].map { "AT_PREFIX=" + sh($0) } ?? "")
    \(config["model"].map { "AT_MODEL=" + sh($0) } ?? "")
    \(config["runs-alone"].map { "AT_AUTO=(" + jobs($0) + ")" } ?? "")
    \(config["never"].map { "AT_NEVER=(" + jobs($0) + ")" } ?? "")
    \(config["show-steps"].map { "AT_STEPS=" + ($0 == "true" ? "1" : "0") } ?? "")

    """
  try? text.write(toFile: zdot + "/settings.zsh", atomically: true, encoding: .utf8)
}

func writeZdotdir() -> String {
  try? FileManager.default.createDirectory(atPath: zdot, withIntermediateDirectories: true)
  writeSettings()
  let files = [
    ".zshenv": "[[ -r $HOME/.zshenv ]] && source $HOME/.zshenv\n",
    ".zprofile": "[[ -r $HOME/.zprofile ]] && source $HOME/.zprofile\n",
    ".zshrc": """
      ZDOTDIR=$HOME
      [[ -r $HOME/.zshrc ]] && source $HOME/.zshrc
      _at_live() { source \(sh(zdot))/settings.zsh 2>/dev/null }
      _at_live
      source \(sh(project))/agent-terminal.zsh
      precmd_functions+=(_at_live)
      zle -A accept-line _at_live_prev; _at_live_accept() { _at_live; zle _at_live_prev }; zle -N accept-line _at_live_accept
      \(problems.isEmpty ? "" : "print -P " + sh("%F{1}config: not understood: " + problems.joined(separator: ", ") + "%f"))
      [[ -n $AGENT_TERMINAL_DUMP ]] && unset HISTFILE
      cd ~
      print -P "%F{8}$AT_PREFIX + a sentence · $AT_PREFIX make a folder called photos%f"

      """,
  ]
  for (name, text) in files { try? text.write(toFile: zdot + "/" + name, atomically: true, encoding: .utf8) }
  return zdot
}

// The models Ollama has on this Mac, from its manifests, so the list works before the server runs.
// ponytail: the default model folder only; OLLAMA_MODELS elsewhere is not read.
func installedModels() -> [[String: Any]] {
  let fm = FileManager.default, root = NSHomeDirectory() + "/.ollama/models/"
  var sizes: [String: Int] = [:]   // a newer manifest can be a list with no sizes: the larger of the two counts
  for lib in ["manifests-v2/ollama.com/library", "manifests/registry.ollama.ai/library"] {
    for m in (try? fm.contentsOfDirectory(atPath: root + lib)) ?? [] where !m.hasPrefix(".") {
      for tag in (try? fm.contentsOfDirectory(atPath: root + lib + "/" + m)) ?? [] where !tag.hasPrefix(".") && tag != "next" {
        guard let d = fm.contents(atPath: root + lib + "/" + m + "/" + tag),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
        let name = tag == "latest" ? m : m + ":" + tag
        sizes[name] = max(sizes[name] ?? 0, (j["layers"] as? [[String: Any]] ?? []).reduce(0) { $0 + ($1["size"] as? Int ?? 0) })
      }
    }
  }
  // MLX models in the Hugging Face cache, named org/name, once every weight file of theirs has come.
  let hub = NSHomeDirectory() + "/.cache/huggingface/hub/"
  for dir in (try? fm.contentsOfDirectory(atPath: hub)) ?? [] where dir.hasPrefix("models--") {
    let name = dir.dropFirst(8).replacingOccurrences(of: "--", with: "/")
    for snap in (try? fm.contentsOfDirectory(atPath: hub + dir + "/snapshots")) ?? [] {
      let at = hub + dir + "/snapshots/" + snap + "/"
      guard let c = fm.contents(atPath: at + "config.json"), let cj = try? JSONSerialization.jsonObject(with: c) as? [String: Any],
            name.hasPrefix("mlx-community/") || cj["quantization"] != nil else { continue }
      let index = (fm.contents(atPath: at + "model.safetensors.index.json")).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      let files = Set((index?["weight_map"] as? [String: String])?.values.map { $0 } ?? ["model.safetensors"])
      guard files.allSatisfy({ fm.fileExists(atPath: at + $0) }) else { continue }
      sizes[name] = files.reduce(0) { $0 + ((try? fm.attributesOfItem(atPath: URL(fileURLWithPath: at + $1).resolvingSymlinksInPath().path)[.size] as? Int) ?? 0) }
    }
  }
  return sizes.sorted { $0.value < $1.value }.map { ["name": $0.key, "size": $0.value] }
}

// Fixed-pitch font families on this Mac.
func monoFonts() -> [String] {
  let fm = NSFontManager.shared
  return fm.availableFontFamilies.filter { fam in
    guard let first = fm.availableMembers(ofFontFamily: fam)?.first, let name = first.first as? String else { return false }
    return NSFont(name: name, size: 12)?.isFixedPitch ?? false
  }
}

func json(_ o: Any) -> String { String(data: (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}" }

final class Pty {
  var fd: Int32 = -1
  var pid: pid_t = 0
  var source: DispatchSourceRead?

  func start(cols: Int, rows: Int, onData: @escaping (Data) -> Void, onExit: @escaping () -> Void) {
    setenv("TERM", "xterm-256color", 1); setenv("COLORTERM", "truecolor", 1); setenv("TERM_PROGRAM", "AgentTerminal", 1)
    setenv("ZDOTDIR", writeZdotdir(), 1)
    if env["LANG"] == nil { setenv("LANG", "en_US.UTF-8", 1) }
    var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(cols), ws_xpixel: 0, ws_ypixel: 0)
    var argv: [UnsafeMutablePointer<CChar>?] = ["/bin/zsh", "-l", "-i"].map { (a: String) in strdup(a) } + [nil]
    let home = strdup(NSHomeDirectory())
    pid = forkpty(&fd, nil, nil, &size)
    if pid == 0 { chdir(home); execv("/bin/zsh", &argv); _exit(127) }   // the child: nothing but exec
    let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
    src.setEventHandler { [unowned self] in
      var buf = [UInt8](repeating: 0, count: 65536)
      let n = read(self.fd, &buf, buf.count)
      if n > 0 { onData(Data(buf[0..<n])) } else { src.cancel(); var s: Int32 = 0; waitpid(self.pid, &s, 0); onExit() }
    }
    src.resume(); source = src
  }

  func write(_ s: String) { let d = Array(s.utf8); _ = d.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) } }

  func resize(cols: Int, rows: Int) {
    var size = winsize(ws_row: UInt16(rows), ws_col: UInt16(cols), ws_xpixel: 0, ws_ypixel: 0)
    _ = ioctl(fd, TIOCSWINSZ, &size)
  }
}

final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, WKScriptMessageHandler {
  let pty = Pty()
  var window: NSWindow!
  var view: WKWebView!
  var settingsWindow: NSWindow?
  var settingsView: WKWebView?
  var servers: [String: Process] = [:]   // the model servers this app started: "ollama", or the MLX model's name
  var pulls: [String: Task<Void, Never>] = [:]   // models being downloaded, by name

  // The terminal's look, as the page reads it. A bad value is a problem to show, never a crash.
  func look() -> [String: Any] {
    var look: [String: Any] = [:]
    if let f = config["font-family"], !f.isEmpty { look["fontFamily"] = "\"\(f)\", ui-monospace, Menlo, monospace" }
    if let v = config["font-size"].flatMap(Double.init), (6...72).contains(v) { look["fontSize"] = v } else if config["font-size"] != nil { problems.append("font-size") }
    if let v = config["line-height"].flatMap(Double.init), (1...3).contains(v) { look["lineHeight"] = v } else if config["line-height"] != nil { problems.append("line-height") }
    for k in ["background", "foreground", "accent"] {
      if hex(k) != nil { look[k] = config[k] } else if config[k] != nil { problems.append(k) }
    }
    return look
  }

  func paintWindow() {
    let bg = hex("background") ?? 0x0b0b0b
    window.backgroundColor = NSColor(srgbRed: CGFloat(bg >> 16 & 255) / 255, green: CGFloat(bg >> 8 & 255) / 255, blue: CGFloat(bg & 255) / 255, alpha: 1)
  }

  func applicationDidFinishLaunching(_ n: Notification) {
    readConfig()
    if config["start-model"] != "false" { startModelIfNeeded() }
    let cfg = WKWebViewConfiguration()
    cfg.userContentController.add(self, name: "pty")
    // The look goes to the page as JSON, read before its script runs.
    cfg.userContentController.addUserScript(WKUserScript(source: "window.CONFIG = \(json(look()))", injectionTime: .atDocumentStart, forMainFrameOnly: true))
    view = WKWebView(frame: .zero, configuration: cfg)
    view.setValue(false, forKey: "drawsBackground")
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 580),
                      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
    window.title = "Agent Terminal"
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.appearance = NSAppearance(named: .darkAqua)
    paintWindow()
    window.delegate = self
    window.contentView = view
    window.center()
    window.setFrameAutosaveName("main")
    view.loadFileURL(web.appendingPathComponent("index.html"), allowingReadAccessTo: web)
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
    guard let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
    if m.name == "settings" { return settingsMessage(t, b) }
    switch t {
    case "in": pty.write(b["d"] as? String ?? "")
    case "size": pty.resize(cols: b["cols"] as? Int ?? 80, rows: b["rows"] as? Int ?? 24)
    case "ready":
      guard pty.pid == 0 else { return }
      pty.start(cols: b["cols"] as? Int ?? 80, rows: b["rows"] as? Int ?? 24,
                onData: { [weak self] d in self?.view.evaluateJavaScript("out('\(d.base64EncodedString())')") },
                onExit: { NSApp.terminate(nil) })
      selfTest()
    default: break
    }
  }

  func startModelIfNeeded() {
    let m = config["model"] ?? ""
    startServer(m.contains("/") ? m : "ollama")
  }

  // Ollama, or mlx_lm server for an MLX model (named org/name, from the Hugging Face cache, no network).
  // Something that already answers on the port is left alone. One MLX model at a time: it holds gigabytes
  // of memory, so one this app started for another model stops first.
  func startServer(_ kind: String) {
    let mlx = kind != "ollama"
    if mlx { for (k, p) in servers where k != "ollama" && k != kind { p.terminate(); p.waitUntilExit(); servers[k] = nil } }
    var req = URLRequest(url: URL(string: mlx ? "http://127.0.0.1:8091/v1/models" : "http://127.0.0.1:11434/api/tags")!)
    req.timeoutInterval = 1
    URLSession.shared.dataTask(with: req) { _, resp, _ in
      guard (resp as? HTTPURLResponse)?.statusCode != 200 else { return }
      DispatchQueue.main.async {
        guard self.servers[kind] == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = mlx ? ["-c", "HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 exec \"$1\" -m mlx_lm server --model \"$2\" --host 127.0.0.1 --port 8091 --chat-template-args '{\"enable_thinking\":false}'",
                             "mlx", project + "/model/.venv/bin/python", kind]
                          : ["-lc", "exec ollama serve"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { self.servers[kind] = p }
      }
    }.resume()
  }

  func selfTest() {
    guard let keys = env["AGENT_TERMINAL_TYPE"], let out = env["AGENT_TERMINAL_DUMP"] else { return }
    if let js = env["AGENT_TERMINAL_SETTINGS_JS"] {   // the settings window, driven by a script, before the keys
      openSettings(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.settingsView?.evaluateJavaScript(js) }
    }
    let wait = Double(env["AGENT_TERMINAL_WAIT"] ?? "4") ?? 4
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.pty.write(keys.replacingOccurrences(of: "\\r", with: "\r")) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2 + wait) {
      self.view.evaluateJavaScript("dump()") { r, _ in
        try? (r as? String ?? "").write(toFile: out, atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
      }
    }
  }

  // Settings…: a window over the same file. What it saves is written to the file, then read back like any edit,
  // so the window and the file never disagree. The look applies at once, the shell part at the next prompt.
  @objc func openSettings(_ s: Any?) {
    if let w = settingsWindow { w.makeKeyAndOrderFront(nil); return }
    readConfig()
    let cfg = WKWebViewConfiguration()
    cfg.userContentController.add(self, name: "settings")
    let data: [String: Any] = ["values": config, "models": installedModels(), "fonts": monoFonts(), "pulling": Array(pulls.keys)]
    cfg.userContentController.addUserScript(WKUserScript(source: "window.SETTINGS = \(json(data))", injectionTime: .atDocumentStart, forMainFrameOnly: true))
    let v = WKWebView(frame: .zero, configuration: cfg)
    v.setValue(false, forKey: "drawsBackground")
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 760), styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                     backing: .buffered, defer: false)
    w.title = "Settings"; w.titlebarAppearsTransparent = true
    w.appearance = NSAppearance(named: .darkAqua)
    w.backgroundColor = NSColor(srgbRed: 11 / 255, green: 11 / 255, blue: 11 / 255, alpha: 1)
    w.minSize = NSSize(width: 520, height: 420)
    w.isReleasedWhenClosed = false
    w.delegate = self
    w.contentView = v
    w.center()
    v.loadFileURL(web.appendingPathComponent("settings.html"), allowingReadAccessTo: web)
    w.makeKeyAndOrderFront(nil)
    settingsWindow = w; settingsView = v
  }

  func settingsMessage(_ t: String, _ b: [String: Any]) {
    switch t {
    case "edit": _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["-t", configPath])
    case "close": settingsWindow?.performClose(nil)
    case "pull": pull(b["name"] as? String ?? "")
    case "stop": pulls[b["name"] as? String ?? ""]?.cancel()
    case "save":
      guard let v = b["v"] as? [String: String] else { return }
      try? configText(v).write(toFile: configPath, atomically: true, encoding: .utf8)
      let was = config["model"]
      readConfig(); writeSettings()
      if config["model"] != was && config["start-model"] != "false" { startModelIfNeeded() }   // a new model needs its server
      view.evaluateJavaScript("applyLook(\(json(look())))"); paintWindow()
      settingsView?.evaluateJavaScript("saved(\(json(problems)))")
    default: break
    }
  }

  // Download a model through Ollama's own API. Its progress lines go to the settings page as they come; a model
  // stopped half way resumes where it was the next time. If Ollama does not answer, start it once and try again.
  func pull(_ name: String, retry: Bool = true) {
    guard pulls[name] == nil, name.range(of: "^[a-z0-9._-]+(:[a-z0-9._-]+)?$", options: .regularExpression) != nil else { return }
    let tell = { [weak self] (o: [String: Any]) in DispatchQueue.main.async { self?.settingsView?.evaluateJavaScript("pulling(\(json(o)))") } }
    pulls[name] = Task { [weak self] in
      var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/pull")!)
      req.httpMethod = "POST"; req.httpBody = Data(json(["model": name]).utf8); req.timeoutInterval = 120
      var end: [String: Any] = ["name": name, "end": true], last = Date.distantPast
      do {
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        for try await line in bytes.lines {
          guard var j = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
          if let e = j["error"] as? String { end["error"] = e; break }
          if j["status"] as? String == "success" { end["ok"] = true; break }
          if j["completed"] != nil, Date().timeIntervalSince(last) < 0.1 { continue }   // ten a second is enough for a bar
          last = Date(); j["name"] = name; tell(j)
        }
        if end["ok"] == nil && end["error"] == nil { end["error"] = "Ollama stopped before the end" }
      } catch is CancellationError {
        end["error"] = "Stopped"
      } catch let e as URLError where e.code == .cannotConnectToHost && retry {
        DispatchQueue.main.async { self?.pulls[name] = nil; self?.startServer("ollama")
          DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.pull(name, retry: false) } }
        return
      } catch let e as URLError where e.code == .cancelled {
        end["error"] = "Stopped"
      } catch {
        end["error"] = (error as? URLError)?.code == .cannotConnectToHost ? "Ollama does not answer" : error.localizedDescription
      }
      DispatchQueue.main.async {
        self?.pulls[name] = nil
        end["models"] = installedModels()
        self?.settingsView?.evaluateJavaScript("pulling(\(json(end)))")
      }
    }
  }

  func windowWillClose(_ n: Notification) {
    guard let w = n.object as? NSWindow else { return }
    if w == window { NSApp.terminate(nil) }      // the terminal is the app
    if w == settingsWindow { settingsWindow = nil; settingsView = nil }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ n: Notification) {
    if pty.pid > 0 { kill(pty.pid, SIGHUP) }
    for p in servers.values { p.terminate() }
  }
}

// A menu, so that Cmd-C, Cmd-V, Cmd-W and Cmd-Q work.
func menu() -> NSMenu {
  let bar = NSMenu()
  let appItem = NSMenuItem(); bar.addItem(appItem)
  let appMenu = NSMenu()
  appMenu.addItem(withTitle: "Settings…", action: #selector(App.openSettings(_:)), keyEquivalent: ",")
  appMenu.addItem(.separator())
  appMenu.addItem(withTitle: "Quit Agent Terminal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
  appItem.submenu = appMenu
  let editItem = NSMenuItem(); bar.addItem(editItem)
  let edit = NSMenu(title: "Edit")
  edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
  edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
  edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
  editItem.submenu = edit
  let winItem = NSMenuItem(); bar.addItem(winItem)
  let win = NSMenu(title: "Window")
  win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
  win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
  winItem.submenu = win
  return bar
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.mainMenu = menu()
app.run()
