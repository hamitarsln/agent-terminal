# Agent Terminal

Say what you want in plain words, in Turkish or English. The terminal does it.

```
abi make a folder called photos
abi masaüstüne git
abi rapor.pdf'i arşiv klasörüne taşı
```

A small local model reads the sentence and picks a job from a fixed list, plus the files and words it needs. The command is built by code, not written by the model. Nothing leaves your Mac.

- Making a folder, going somewhere, listing or reading run at once.
- Removing, moving, renaming, copying, unpacking and editing wait for Enter, and say first what will happen.
- Removing goes to the Trash.
- Anything that is not one of the jobs, the terminal does not do.

## Install

Needs macOS 15 or later and [Ollama](https://ollama.com).

```sh
git clone https://github.com/hamitarsln/agent-terminal ~/agent-terminal
ollama pull qwen2.5:1.5b        # or the trained model below, when it is published
echo 'source ~/agent-terminal/agent-terminal.zsh' >> ~/.zshrc
```

Open a new terminal and start a line with `abi`.

### The app

A window with the terminal already loaded. It starts the model when it opens and stops it when it closes. Settings (Cmd-,) change the word, the model, which jobs run alone and the look.

```sh
zsh app/build.sh                # needs the Xcode command line tools
open "app/Agent Terminal.app"
```

## The model

`agent-terminal:0.8b` is Qwen3.5-0.8B trained for exactly this terminal. It is 444 MB at 4 bits. It will be on Ollama and Hugging Face. Any Ollama chat model works too: set `AT_MODEL`, or pick one in Settings.

Right answers on the exams in `model/`, on an Apple Silicon Mac:

| Model | English (84) | Turkish (60) | Paths (24) | Typical answer time |
|---|---|---|---|---|
| agent-terminal:0.8b | 81 | 56 | 24 | 0.1–0.2 s |
| Qwen3.5-0.8B, untrained | 29 | 11 | 1 | 0.1–0.2 s |
| qwen3.5:4b | 77 | 48 | 20 | 0.6–1.4 s |

A wrong answer is counted apart when it would have run without asking: 1, 1 and 0 for the trained model. Raw results are in `model/results.jsonl`.

`model/` holds the training code: `gen.py` writes the training sentences, `teach.py` has a larger model rewrite them as people really type, `train_gpu.py` trains on one GPU, and `eval.zsh` runs an exam through the terminal's own code.

```sh
zsh model/eval.zsh agent-terminal:0.8b model/eval-tr.jsonl | tail -1
```

## Settings

In the shell, set these before the `source` line:

| Variable | Default | |
|---|---|---|
| `AT_PREFIX` | `abi` | The word that starts a sentence |
| `AT_MODEL` | `agent-terminal:0.8b` | The Ollama model |
| `AT_AUTO` | making, going, reading jobs | Jobs that run without asking |
| `AT_NEVER` | empty | Jobs that never run |
| `AT_STEPS` | `0` | `1` shows what the model was asked and why a command runs or waits |

The terminal keeps a log of your sentences in `~/.local/share/agent-terminal/usage.jsonl`, on your Mac only. `AT_LEARN=0` turns it off.

## Check

```sh
zsh agent-terminal.zsh --check
zsh agent-terminal.probes.zsh prefix
```

## License

Apache 2.0. Third-party code and the model's base are listed in [THIRD_PARTY.md](THIRD_PARTY.md).
