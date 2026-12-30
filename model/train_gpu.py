"""Fine-tune a Qwen3.5 base on the terminal data on a GPU machine, then answer both exams.
The loss covers only the answer tokens, and the 248k-word output layer runs only there, which is what lets a 2B model
train in full on one 40 GB card. The epoch with the lowest valid loss is kept (the exams never choose), and it is saved
in the base checkpoint's own layout, so the Mac tools (mlx_lm, ollama) load it as they load the base.
Usage: python train_gpu.py BASE DATA_DIR OUT --mode full|lora --lr 2e-5 [--epochs 3] [--batch 32] [--rank 32]"""
import argparse, json, math, os, random, shutil, time
from pathlib import Path
import torch, torch.nn.functional as F
from huggingface_hub import snapshot_download
from safetensors.torch import load_file, save_file
from transformers import AutoModelForCausalLM, AutoTokenizer, get_cosine_schedule_with_warmup

ap = argparse.ArgumentParser()
ap.add_argument("base"); ap.add_argument("data"); ap.add_argument("out")
ap.add_argument("--mode", choices=["full", "lora"], required=True); ap.add_argument("--lr", type=float, required=True)
ap.add_argument("--seed", type=int, default=0); ap.add_argument("--epochs", type=int, default=3); ap.add_argument("--batch", type=int, default=32); ap.add_argument("--rank", type=int, default=32)
a = ap.parse_args(); out = Path(a.out); out.mkdir(parents=True, exist_ok=True)
torch.manual_seed(a.seed); rnd = random.Random(a.seed); dev = os.environ.get("DEV", "cuda")   # DEV=cpu: a dry run of the code paths

tok = AutoTokenizer.from_pretrained(a.base)
def encode(r):                                     # prompt and answer apart, as the terminal sends the prompt alone
    p = tok(r["prompt"], add_special_tokens=False)["input_ids"]; c = tok(r["completion"], add_special_tokens=False)["input_ids"]
    return p + c, len(p)
load = lambda f: [encode(json.loads(l)) for l in open(Path(a.data) / f)]
train, valid = load("train.jsonl"), load("valid.jsonl")

def batches(rows, shuffle):
    idx = list(range(len(rows)))
    if shuffle: rnd.shuffle(idx)
    chunks = [sorted(idx[i:i + a.batch * 50], key=lambda j: len(rows[j][0])) for i in range(0, len(idx), a.batch * 50)]
    bs = [c[i:i + a.batch] for c in chunks for i in range(0, len(c), a.batch)]
    if shuffle: rnd.shuffle(bs)
    for b in bs:
        n = max(len(rows[j][0]) for j in b)
        ids = torch.full((len(b), n), tok.pad_token_id); am = torch.zeros((len(b), n), dtype=torch.long); lab = torch.full((len(b), n), -100)
        for k, j in enumerate(b):
            x, p = rows[j]; ids[k, :len(x)] = torch.tensor(x); am[k, :len(x)] = 1; lab[k, p:len(x)] = torch.tensor(x[p:])
        yield ids.to(dev), am.to(dev), lab.to(dev)

model = AutoModelForCausalLM.from_pretrained(a.base, dtype=torch.float32 if a.mode == "full" else torch.bfloat16).to(dev)
model.gradient_checkpointing_enable(); model.config.use_cache = False
if a.mode == "lora":
    from peft import LoraConfig, get_peft_model
    model.enable_input_require_grads()
    model = get_peft_model(model, LoraConfig(r=a.rank, lora_alpha=2 * a.rank, lora_dropout=0.0, target_modules="all-linear"))
core = model.get_base_model() if a.mode == "lora" else model
print(f"trainable {sum(p.numel() for p in model.parameters() if p.requires_grad) / 1e6:.1f}M", flush=True)

def loss_of(ids, am, lab):
    with torch.autocast(dev, dtype=torch.bfloat16):
        h = core.model(input_ids=ids, attention_mask=am).last_hidden_state[:, :-1]
        m = lab[:, 1:] != -100
        logits = core.lm_head(h[m])
    return F.cross_entropy(logits.float(), lab[:, 1:][m])

steps = a.epochs * math.ceil(len(train) / a.batch)
opt = torch.optim.AdamW([p for p in model.parameters() if p.requires_grad], lr=a.lr, weight_decay=0.01)
sched = get_cosine_schedule_with_warmup(opt, int(0.04 * steps), steps)
log, best, best_state, t0, step = [], math.inf, None, time.time(), 0
for ep in range(1, a.epochs + 1):
    model.train(); run = 0.0
    for ids, am, lab in batches(train, True):
        loss = loss_of(ids, am, lab); loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0); opt.step(); sched.step(); opt.zero_grad(set_to_none=True)
        step += 1; run = 0.98 * run + 0.02 * loss.item() if step > 1 else loss.item()
        if step % 100 == 0: print(f"epoch {ep} step {step}/{steps} loss {run:.4f} {time.time() - t0:.0f}s", flush=True)
    model.eval()
    with torch.no_grad(): v = sum(loss_of(*b).item() * len(b[0]) for b in batches(valid, False)) / len(valid)
    log.append({"epoch": ep, "train_loss": round(run, 5), "valid_loss": round(v, 5), "seconds": round(time.time() - t0)}); print(log[-1], flush=True)
    if v < best:
        best = v; best_state = {k: t.detach().to("cpu", copy=True) for k, t in model.state_dict().items() if "lora_" in k or a.mode == "full"}
model.load_state_dict(best_state, strict=False)
if a.mode == "lora": model = model.merge_and_unload(); core = model

# Both exams, greedy, cut at the first newline as the terminal does.
tok.padding_side = "left"; model.config.use_cache = True
def answer(rows):
    got = []
    for i in range(0, len(rows), 32):
        ps = ["here:\n" + ("\n".join(r["entries"]) or "(nothing)") + "\nsay: " + r["say"] + "\ndo:" for r in rows[i:i + 32]]
        enc = tok(ps, return_tensors="pt", padding=True, add_special_tokens=False).to(dev)
        with torch.no_grad(), torch.autocast(dev, dtype=torch.bfloat16):
            g = model.generate(**enc, max_new_tokens=48, do_sample=False, pad_token_id=tok.pad_token_id)
        got += [tok.decode(x[enc["input_ids"].shape[1]:], skip_special_tokens=True).split("\n")[0].strip() for x in g]
    return got
summary = {"base": a.base, "seed": a.seed, "mode": a.mode, "lr": a.lr, "rank": a.rank if a.mode == "lora" else None, "train_rows": len(train), "epochs": log}
for name in ("eval.jsonl", "eval-tr.jsonl"):
    if not (Path(a.data) / name).exists(): print("no", name, "- exam skipped", flush=True); continue   # a missing exam never loses the trained model
    rows = [json.loads(l) for l in open(Path(a.data) / name)]
    heard = answer(rows)
    with open(out / f"exam-{name}", "w") as f:
        for r, h in zip(rows, heard): f.write(json.dumps({**r, "heard": h, "got": ""}, ensure_ascii=False) + "\n")
    summary[name] = f"{sum(h == r['want'] for r, h in zip(rows, heard))}/{len(rows)} exact"
print(json.dumps(summary), flush=True)

# Save in the base's own layout: its files, with the text weights replaced by the trained ones (bf16).
src = Path(snapshot_download(a.base)); trained = {k: v for k, v in core.state_dict().items()}
replaced = 0
for f in src.iterdir():
    if f.suffix == ".safetensors":
        t = load_file(f)
        for k in t:
            if k.startswith("model.language_model."):
                t[k] = trained["model." + k[len("model.language_model."):]].to(torch.bfloat16).cpu().contiguous(); replaced += 1
        save_file(t, out / f.name, metadata={"format": "pt"})
    elif f.is_file(): shutil.copy(f, out / f.name)
assert replaced == sum(1 for k in trained if k.startswith("model.")), (replaced, len(trained))
summary["saved_tensors"] = replaced; (out / "summary.json").write_text(json.dumps(summary, indent=1))
print("saved", out, flush=True)
