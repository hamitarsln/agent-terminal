# Agent Terminal

Say what you want in plain words, in Turkish or English. The terminal does it.

```
abi make a folder called photos
abi masaüstüne git
abi rapor.pdf'i arşiv klasörüne taşı
```

A small local model reads the sentence and picks a job from a fixed list, plus the files and words it needs. The command is built by code, not written by the model. Nothing leaves your computer.

- Making a folder, going somewhere, listing or reading run at once.
- Removing, moving, renaming, copying, unpacking and editing wait for Enter, and say first what will happen.
- Removing goes to the Trash or the Recycle Bin.
- Anything that is not one of the jobs, the terminal does not do.

Works in zsh and bash on macOS and Linux, and in PowerShell on Windows.

## Install

It needs [Ollama](https://ollama.com/download) and a model:

```sh
ollama pull qwen2.5:1.5b        # or the trained model below, when it is published
```

macOS and Linux:

```sh
curl -fsSL https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.sh | sh
```

Windows, in PowerShell:

```powershell
irm https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.ps1 | iex
```

Then add one line to your shell's startup file and open a new terminal:

| Shell | File | Line |
|---|---|---|
| zsh | `~/.zshrc` | `eval "$(agent-terminal init zsh)"` |
| bash 4+ | `~/.bashrc` | `eval "$(agent-terminal init bash)"` |
| PowerShell | `$PROFILE` | `agent-terminal init powershell \| Out-String \| Invoke-Expression` |

Start a line with `abi`.

From source, with [Rust](https://rustup.rs): `cargo install --git https://github.com/hamitarsln/agent-terminal agent-terminal`.

### The app

A window with the terminal already loaded, for macOS, Linux and Windows. It starts Ollama when it opens if nothing serves it, and stops it when it closes. Settings (Cmd-, or Ctrl-,) change the word, the model, which jobs run alone and the look, and download models.

Get it from the [latest release](https://github.com/hamitarsln/agent-terminal/releases/latest): the `.dmg` for macOS, the `.deb` or `.AppImage` for Linux, the `-setup.exe` for Windows. It is not signed by Apple or Microsoft yet:

- macOS: after copying it to Applications, `xattr -dr com.apple.quarantine "/Applications/Agent Terminal.app"`, or System Settings → Privacy & Security → Open Anyway.
- Windows: More info → Run anyway.

From source:

```sh
cargo build --release
mkdir -p app/src-tauri/binaries
cp target/release/agent-terminal app/src-tauri/binaries/agent-terminal-$(rustc -vV | sed -n 's/^host: //p')
cd app && npx @tauri-apps/cli@2 build
```

## The model

`agent-terminal:0.8b` is Qwen3.5-0.8B trained for exactly this terminal. It is 444 MB at 4 bits. It will be on Ollama and Hugging Face. Any Ollama chat model works too.

Right answers on the exams in `model/`, on an Apple Silicon Mac:

| Model | English (84) | Turkish (60) | Paths (24) | Typical answer time |
|---|---|---|---|---|
| agent-terminal:0.8b | 81 | 56 | 24 | 0.1–0.2 s |
| Qwen3.5-0.8B, untrained | 29 | 11 | 1 | 0.1–0.2 s |
| qwen3.5:4b | 77 | 48 | 20 | 0.6–1.4 s |

A wrong answer is counted apart when it would have run without asking: 1, 1 and 0 for the trained model. Raw results are in `model/results.jsonl`.

`model/` holds the training code: `gen.py` writes the training sentences, `teach.py` has a larger model rewrite them as people really type, and `train_gpu.py` trains on one GPU. An exam runs through the terminal's own code:

```sh
agent-terminal exam agent-terminal:0.8b model/eval-tr.jsonl | tail -1
```

## Settings

One `key = value` per line in `~/.config/agent-terminal/config`. A change counts from the next sentence; a new prefix from the next terminal. A variable of the same name overrides the file.

| Key | Variable | Default | |
|---|---|---|---|
| `prefix` | `AT_PREFIX` | `abi` | The word that starts a sentence. It must be one word that is not a command |
| `model` | `AT_MODEL` | `qwen2.5:1.5b` | The Ollama model |
| `runs-alone` | `AT_AUTO` | the making, going and reading jobs | Jobs that run without asking, by name |
| `never` | `AT_NEVER` | none | Jobs that are never done |
| `show-steps` | `AT_STEPS` | `false` | `true` shows what the model was asked, what it understood and why the command runs or waits |

The jobs: `make-folder make-file go show open trash rename move copy clear where whoami date back read head tail search find zip unzip edit`.

The terminal keeps a log of your sentences in `~/.local/share/agent-terminal/usage.jsonl`, on your computer only. `AT_LEARN=0` turns it off.

## Check

```sh
cargo test
zsh -f cli/tests/glue.zsh target/release/agent-terminal
bash cli/tests/glue-bash.sh target/release/agent-terminal          # needs tmux
pwsh -NoProfile -File cli/tests/glue.ps1 target/release/agent-terminal
zsh agent-terminal.probes.zsh prefix
```

## License

Apache 2.0. Third-party code and the model's base are listed in [THIRD_PARTY.md](THIRD_PARTY.md).
