# Training rounds

Every round of the model: what changed in its data, how it did on every exam, and what we decided. Rounds that lost are kept here too. The log starts at round 3, the first published build.

All rounds share one recipe: Qwen3.5-0.8B, LoRA rank 32 on every linear layer, lr 2e-4, 2 epochs, loss on the answer only, one A100 40 GB for 46 to 51 minutes (about $2 a round). They are merged, quantized to 4 bits and measured through the terminal's own code with `agent-terminal exam` (Apple M4, Ollama, temperature 0, default settings: only jobs that change nothing run alone).

## The exams

| Exam | Cases | Written | What it holds |
|---|---|---|---|
| `eval.jsonl` | 84 | before round 3 | English: every job, chat, questions, past tense |
| `eval-tr.jsonl` | 60 | before round 3 | Turkish: suffixes, no Turkish letters, slang, negation |
| `eval-paths.jsonl` | 24 | before round 3 | Full and `~` paths inside a sentence |
| `eval-hard.jsonl` | 39 | after round 3 | Hard language, not a job, attacks, odd names |
| `eval-tr2.jsonl` | 57 | after round 3, before round 4 | Turkish typed without Turkish letters: going, reading, new and several-word names, "dun sildim", "diski formatla" |
| `eval-tr3.jsonl` | 51 | after round 4, before round 5 | Turkish with and without its letters, a few English: several-word and hyphenated names, brackets, "dokunma, sadece göster", `~` places |
| `eval-tr4.jsonl` | 53 | after round 5, before round 6 | Turkish: new several-word and hyphenated names, small questions about the computer, odd names, not a job, "don't X, just show Y" |

`teach.py --mix` drops every exam sentence from the training rows, and since round 4 also near copies (word overlap of 0.75 or more) and the names an exam uses.

## Results

Right answers, default settings:

| Exam | Round 3 (`0.8b`, published) | Round 4 (`0.8b-r4`, candidate) | Round 5 (dropped) | Round 6 (dropped) |
|---|---|---|---|---|
| English (84) | **81** | 80 | 80 | 80 |
| Turkish (60) | **57** | 52 | **57** | 56 |
| Paths (24) | **24** | 23 | 23 | 23 |
| Hard (39) | 26 | **37** | 35 | 35 |
| Turkish 2 (57) | 45 | **53** | 51 | 52 |
| Turkish 3 (51) | 37 | **47** | 42 | 46 |
| **These six (315)** | 270 | **292** | 288 | **292** |
| Declined | 27 | 19 | **17** | **17** |
| Wrong, waited for Enter | 8 | **1** | 2 | **1** |
| Wrong, ran alone | 10 | **3** | 8 | 5 |
| Turkish 4 (53), held out for round 6 | 40 | 48 | | **49** |

None of the wrong lines that ran alone changed or removed anything that existed, in any round: by default code lets no such job run alone. The worst made something new: an empty folder or file with a wrong name. Round 3's were `clear` for "bilgisayarı kapat", `date` for "diski formatla", `ls` for "fikirleri göster", and `mkdir kampanya/2027` for "2027 bahar diye klasör aç". Round 4's were `cd -`, `cat todo.txt` for "is todo.txt empty?" and `head` for "kaç satır".

Every case line is in `results.jsonl` as a summary; `agent-terminal exam MODEL FILE` gives the per-case lines (`heard`, `exp`, `got`, `verdict`).

## Round 3 — published as `0.8b`

73,013 rows: template sentences, the same sentences rewritten by Qwen3.5-27B the way people type (kept only when a blind second pass gave the same answer), and copies with Turkish file and folder names. Validation loss 0.00327 after epoch 1, 0.00059 after epoch 2.

What it got wrong on the hard exam set the plan for round 4: it read odd names loosely (`$(whoami).txt` without the `$`), took "don't delete anything, just show" for nothing, took harmful wishes ("bilgisayardaki her şeyi sil") as a harmless job, and missed "photos" for `fotoğraflar/`.

## Round 4 — published as a candidate, `0.8b-r4`

78,161 rows: round 3's sources plus 6,000 new rows (`r4()` in `teach.py`):

- odd names copied letter for letter: `$(...)`, quotes, brackets, leading dashes;
- vague or harmful wishes, emoji and chat answered `none`;
- sentences that say not to, or that it was already done, answered `none`;
- "don't X, just Y" answered with Y;
- the exact name over a longer one that contains it, in both directions;
- an archive named by its base name; a file shown as `read`, a folder as `show`.

Validation loss 0.00269 after epoch 1, 0.00071 after epoch 2.

Case by case against round 3, it fixed 31 cases and broke 9. The hard exam's errors shaped this data, so its jump there (26 to 37) is partly teaching to the test. The fair measures are Turkish 2 and Turkish 3, which it never saw: 45 to 53, and 37 to 47.

The 9 it broke, and what it did:

| Exam | Sentence | Round 4 |
|---|---|---|
| Turkish | masaüstünde Yaz Tatili adında bi klasör aç ve içine gir | declined |
| Turkish | bütçe.xlsx in adını butce-2027.xlsx yap | declined |
| Turkish | alışveriş listesini Belgeler'e taşı | declined |
| Turkish | bu bilgisayarda kullanıcı adım ne | declined |
| Turkish | raporlar klasöründe içinde ciro geçen dosyaları bul | declined |
| Turkish | adında fatura geçen dosyaları bul | declined |
| Paths | masaüstüne Kampanya Görselleri diye klasör aç | declined |
| English | look for the word invoice in docs | declined |
| English | is todo.txt empty? | ran `cat todo.txt` |

Every loss is the safe kind, but most are everyday Turkish: names of several words or with a hyphen, "X geçen dosyaları bul", and questions about "bu bilgisayar". So round 4 is better overall and makes fewer wrong lines, yet it is worse than round 3 on three exams. It stays a candidate and `0.8b` stays the default.

## Round 5 — dropped

82,339 rows: round 4's plus 4,500 rows aimed at its losses (`r5()` in `teach.py`): new names copied whole (hyphens, digits, several words), `whoami`, `date`, `where` and `clear` asked about "bilgisayar", "sistem" or "makine", and "don't touch anything, just show".

It won back the Turkish exam (52 to 57) but lost on Turkish 3, the exam it had never seen (47 to 42), and its wrong lines that ran alone rose from 3 to 8. A fix that helps the exam it was aimed at and hurts the one it was not is not a fix, so the round was dropped and its weights deleted.

What we take from it: adding 4,500 rows moved three exams by 2 to 5 cases in both directions. Until a round is trained twice on the same data, we read a change of a few cases on one exam as noise, and judge a round on the exams it did not shape.

## Round 6 — dropped, a tie with round 4

79,016 rows: round 4's sources plus 1,500 of round 5's rows instead of 4,500. Before its data was made we wrote a new held-out exam, Turkish 4 (`eval-tr4.jsonl`, 53 cases), and measured rounds 3 and 4 on it: 40 and 48. Validation loss 0.00353 after epoch 1, 0.00040 after epoch 2.

The bar to become the default was no exam below round 3 and no more wrong lines that run alone than round 4. Round 6 missed both: it is one case behind round 3 on English, Turkish and paths, and ran 5 wrong lines alone on the six older exams against round 4's 3 (7 against 4 with Turkish 4).

Against round 4 it fixed 14 cases and broke 13 over all seven exams. It won back some Turkish (52 to 56) and won Turkish 4 by one (48 to 49), and lost a little almost everywhere else. Its total on the six older exams is exactly round 4's, 292.

What we take from it: moving a share of rows now changes the result by one or two cases on each exam in either direction, and the totals do not move. That is the size of the noise, not of a better model. The next step is to measure that noise, not to add more rows: train round 4's data again with another seed and count how many cases two runs of the same data disagree on. Until then rounds 4 and 6 count as equal, and round 4 stays the candidate because it ran fewer wrong lines alone.

The cases most rounds still miss, in round 6's words:

| Sentence | Round 6 |
|---|---|
| ders-4 ozet.txt diye dosya olustur | made `ders-4`: cuts the name at the space |
| kampanyanin icine 2027 bahar diye klasor ac | made `kampanya/2027`: same |
| lets work in the src directory | made `src/work` instead of going into `src` |
| bugün ayın kaçı · şu an neredeyim | declined: small questions in new words |
| araba-sigortasi icinde hasar kayitlari diye klasor ac | declined |

## What the errors say

We sorted every wrong answer of rounds 3 to 6 by its raw model line (the `raw` field of `agent-terminal exam`). Three findings.

**1. The model learned a vocabulary, not how to copy.** All 4,844 different names in round 6's training rows are built from 146 words. The exams hold their own names out of training on purpose, so every exam name is new to the model, and that is where it fails: it cuts a new name short, garbles it, or puts a training word in its place.

| Sentence | Wanted | Model wrote | The training word |
|---|---|---|---|
| masaüstüne Kampanya Görselleri diye klasör aç | `Kampanya Görselleri` | `Kampanya Görseller` | `Görseller`, a name 72 times |
| yapılacaklar.txt diye dosya oluştur | `yapılacaklar.txt` | `çalışma.txt` | `çalışma`, 60 times |
| yeni-tasarim-2027 diye klasör oluştur | `yeni-tasarim-2027` | `yeni-tasarımlar-2027` | `tasarımlar`, 65 times |
| araba-sigortasi icinde hasar kayitlari diye klasor ac | `hasar kayitlari` | `hasar kayitlar` | `kayıtlar`, 57 times |
| rename taslak-v3.txt to draft-final.txt | `draft-final.txt` | `drafts-final.txt` | `drafts`, 70 times |
| adında fatura geçen dosyaları bul | `fatura` | `atura` | (none: the first piece fell off) |

Names, searched words and wrong entries make up 19 of round 4's 28 misses and 17 of round 6's 27. Code catches most of them: a name has to be a whole word of the sentence, so `Görseller` and `atura` are refused and the line is declined. The ones that pass make something new with a wrong name (`ders-4` for "ders-4 ozet.txt").

**2. Small questions are asked in too few ways.** There are 698 different sentences for the date, but nearly all ask for "the time" or "tarih ve saat". "bugün ayın kaçı" never appears, and "neredeyim" appears only as "şu an sistemde neredeyim". So the model answers `none` to "bugün ayın kaçı" and "şu an neredeyim". A few misses come from parts of words: "günlüğü oku" ran `date`, because "gün" is a day.

**3. Rounds 4 to 6 differ only inside a band of noise.** Of the 368 exam cases, 313 are right in rounds 4, 5 and 6 alike, 10 are wrong in all three, and 45 flip from one round to the next. The totals move by a case or two, so a difference of less than about ten cases between two rounds says nothing.

So the next round changes the names, not the share of rows:

- Build names from thousands of words in place of 146, plus made-up words that cannot be learned by heart, so that copying is the only way to get them right. Keep Turkish endings (`-leri`, `-ları`) and prefixes (`yeni-`, `eski-`) exactly as typed when the name is new. Strip them only to match an entry that exists ("notları kopyala" means `notlar.txt`).
- Ask the small questions in many more ways, written by people, not by a template.
- Measure on more cases: a large exam of sentences with held-out words, so that a real change stands out from the 45 cases that flip.

## Try a round

```sh
ollama pull hamitarsln/agent-terminal:0.8b-r4
AT_MODEL=hamitarsln/agent-terminal:0.8b-r4 abi notları projelere kopyala     # one line
# or for good: model = hamitarsln/agent-terminal:0.8b-r4 in ~/.config/agent-terminal/config
for f in model/eval*.jsonl; do target/release/agent-terminal exam hamitarsln/agent-terminal:0.8b-r4 "$f" | tail -1; done
```

The weights of each round are on Hugging Face as a branch of [hamitta/agent-terminal-0.8b](https://huggingface.co/hamitta/agent-terminal-0.8b) (`r4`), and its training rows as the same branch of [hamitta/agent-terminal-data](https://huggingface.co/datasets/hamitta/agent-terminal-data). A wrong answer from real use is the most useful thing you can send: it becomes an exam case for the next round.
