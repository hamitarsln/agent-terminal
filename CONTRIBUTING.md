# Contributing

Thanks for helping. The most useful things, in order:

1. **Report a wrong answer.** A sentence that did the wrong thing is the best bug report this project gets: it becomes an exam case, and the next model or code change is measured against it. Use the *Wrong answer* issue form.
2. **Add exam cases**, especially Turkish as people really type it, other languages, and attacks.
3. **Run it on Linux and Windows** and tell us what breaks.
4. **Change the code**: the planner, the shell glue, the app.
5. **Improve the model**: training data, training, quantization, other runtimes.

Questions and ideas go to [Discussions](https://github.com/hamitarsln/agent-terminal/discussions). A way to make it run something it should not is a security report: see [SECURITY.md](SECURITY.md).

## Set up

```sh
git clone https://github.com/hamitarsln/agent-terminal && cd agent-terminal
cargo build --release                   # stable Rust; the binary is target/release/agent-terminal
ollama pull hamitarsln/agent-terminal:0.8b   # 444 MB; any Ollama chat model works too
eval "$(target/release/agent-terminal init zsh)"     # try it in this shell only
AT_STEPS=true abi burada neler var      # show-steps: what was offered, what the model said, why it runs or waits
```

`AT_ANSWER='show | in=.'` stands in for the model, so the planner can be tested without Ollama.

## Where things are

| Path | What it does |
|---|---|
| `cli/src/plan.rs` | The job table (`JOBS`), what is offered to the model, the checks on its answer, the command for POSIX shells and PowerShell. Most changes land here |
| `cli/src/main.rs` | Settings, the Ollama call, `init`, `plan`, `exam` |
| `cli/shell/` | The glue: a zsh widget, a bash `bind -x` macro, a PSReadLine Enter handler |
| `cli/tests/` | The glue tests, each in a real shell (tmux for bash) |
| `app/` | The desktop app: Tauri 2 in `src-tauri/`, the window in `web/` |
| `model/` | Training data, training and the exams |

## The rules the planner keeps

A change must keep all of them. The README's *What code checks* table has the case behind each one.

- The model never writes shell. It picks a job from `JOBS` and fills slots. Code builds the command.
- Every file or folder slot is one of the entries code offered, or nothing.
- A pick runs alone only if the job is set to run alone **and** the sentence carries the pick's name. Otherwise it waits on the prompt.
- New names come from words that stand together in the sentence, and are never paths.
- Names are data: quoted by `q_posix` or `q_ps`, after `--` or as `./-name`, `-LiteralPath` in PowerShell.
- Nothing is lost: the Trash, `mv -n`, `cp -n`. Where no Trash command exists, `rm -ri` asks about every file; nothing deletes without asking.

## Adding a job

1. A row in `JOBS` (`cli/src/plan.rs`): its name, its slots, and one line that says what it does, with the words people use for it.
2. Its command in `plan()`, for POSIX and for PowerShell, and its line in the `heard` match.
3. A unit test in `plan.rs`, with a fake model answer.
4. Exam cases in `model/eval.jsonl` and `model/eval-tr.jsonl`.
5. Sentences for it in `model/gen.py`, so the next model learns it.

## Exams

One JSON object per line:

```json
{"say": "notları projelere kopyala", "entries": ["notlar.txt", "projeler/"], "want": "copy | what=notlar.txt | to=projeler"}
```

`entries` is exactly what exists, folders ending in `/`. `want` is the one right answer line, or `none` when nothing should happen. Optional: `cwd`, `{home}` inside `say` for the case's home folder, and `group`. Run one:

```sh
target/release/agent-terminal exam agent-terminal:0.8b model/eval-hard.jsonl | tail -1
```

Each case line gets `heard`, `exp`, `got` and a `verdict`: right, declined, wrong-waited or wrong-ran. `teach.py --mix` drops every exam sentence from the training data, so an exam case never trains the model it measures.

## Before a pull request

```sh
cargo test
zsh -f cli/tests/glue.zsh target/release/agent-terminal
bash cli/tests/glue-bash.sh target/release/agent-terminal /path/to/bash5   # needs tmux
pwsh -NoProfile -File cli/tests/glue.ps1 target/release/agent-terminal
```

If the change touches the planner, the prompt or the model, run the four exams before and after and put both summaries in the pull request. A change that makes `wrong-ran` go up needs a reason.

Commit messages say what changed and why, with the sentence that shows it, as the existing history does.

## The model

`model/gen.py` writes template sentences over random folder states. `model/teach.py` has a larger model (Qwen3.5-27B, on one GPU with vLLM) rewrite them the way people type, and keeps a rewrite only if a blind pass gives the same answer line. `teach.py --mix` joins them and adds Turkish names. `model/train_gpu.py` trains a LoRA (rank 32, lr 2e-4, 2 epochs) on Qwen3.5-0.8B and merges it. For Ollama, the merged weights are quantized with `mlx_lm convert -q --q-bits 4 --q-group-size 64` and loaded with `ollama create`.

The training data and the merged weights are on Hugging Face (see the README). A better model is one that scores higher on the exams without a higher `wrong-ran`.

## License

Apache 2.0. By contributing you agree that your contribution is licensed under it.
