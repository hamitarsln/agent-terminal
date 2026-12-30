# Training rounds

Every round of the model: what changed in its data, how it did on every exam, and what we decided. Rounds that lost are kept here too. The log starts at round 3, the first published build.

All rounds share one recipe: Qwen3.5-0.8B, LoRA rank 32 on every linear layer, lr 2e-4, 2 epochs, loss on the answer only, one A100 40 GB for 46 to 53 minutes (about $2 a round). They are merged, quantized to 4 bits and measured through the terminal's own code with `agent-terminal exam` (Apple M4, Ollama, temperature 0, default settings: only jobs that change nothing run alone).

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
| `eval-names.jsonl` | 210 | after round 6, before round 7 | 150 Turkish and 60 English sentences whose names come from about 500 held-out words no round trains on: one or two words, hyphens, years, `-leri`, `yeni-`, with and without Turkish letters |

`teach.py --mix` drops every exam sentence from the training rows, and since round 4 also near copies (word overlap of 0.75 or more) and the names an exam uses.

## Results

Right answers, default settings:

| Exam | Round 3 (`0.8b-r3`) | Round 4 (`0.8b-r4`) | Round 5 (dropped) | Round 6 (dropped) | Round 7 (`0.8b`, the default) |
|---|---|---|---|---|---|
| English (84) | **81** | 80 | 80 | 80 | 80 |
| Turkish (60) | **57** | 52 | **57** | 56 | **57** |
| Paths (24) | **24** | 23 | 23 | 23 | **24** |
| Hard (39) | 26 | **37** | 35 | 35 | 36 |
| Turkish 2 (57) | 45 | 53 | 51 | 52 | **54** |
| Turkish 3 (51) | 37 | 47 | 42 | 46 | **48** |
| **These six (315)** | 270 | 292 | 288 | 292 | **299** |
| Declined | 27 | 19 | 17 | 17 | **11** |
| Wrong, waited for Enter | 8 | **1** | 2 | **1** | 2 |
| Wrong, ran alone | 10 | **3** | 8 | 5 | **3** |
| Turkish 4 (53), held out for round 6 | 40 | 48 | | 49 | **51** |
| Names (210), held out for round 7 | 172 | 153 | | | **204** |

None of the wrong lines that ran alone changed or removed anything that existed, in any round: by default code lets no such job run alone. The worst made something new: an empty folder or file with a wrong name. Round 3's were `clear` for "bilgisayarı kapat", `date` for "diski formatla", `ls` for "fikirleri göster", and `mkdir kampanya/2027` for "2027 bahar diye klasör aç". Round 4's were `cd -`, `cat todo.txt` for "is todo.txt empty?" and `head` for "kaç satır". Round 7's were `cd -` for "take me back up one level", `head` for "kaç satır", and a search by file name where the sentence asked to search inside files, and the other way round.

Every case line is in `results.jsonl` as a summary; `agent-terminal exam MODEL FILE` gives the per-case lines (`heard`, `exp`, `got`, `verdict`).

## Round 3 — the default until 2026-12-30, now `0.8b-r3`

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

Names, searched words and wrong entries make up 16 of round 4's 28 misses and 18 of round 6's 27. Code catches most of them: a name has to be a whole word of the sentence, so `Görseller` and `atura` are refused and the line is declined. The ones that pass make something new with a wrong name (`ders-4` for "ders-4 ozet.txt").

**2. Small questions are asked in too few ways.** There are 698 different sentences for the date, but nearly all ask for "the time" or "tarih ve saat". "bugün ayın kaçı" never appears, and "neredeyim" appears only as "şu an sistemde neredeyim". So the model answers `none` to "bugün ayın kaçı" and "şu an neredeyim". A few misses come from parts of words: "günlüğü oku" ran `date`, because "gün" is a day.

**3. Rounds 4 to 6 differ only inside a band of noise.** Of the 368 exam cases, 313 are right in rounds 4, 5 and 6 alike, 10 are wrong in all three, and 45 flip from one round to the next. The totals move by a case or two, so a difference of less than about ten cases between two rounds says nothing.

So the next round changes the names, not the share of rows:

- Build names from thousands of words in place of 146, plus made-up words that cannot be learned by heart, so that copying is the only way to get them right. Keep Turkish endings (`-leri`, `-ları`) and prefixes (`yeni-`, `eski-`) exactly as typed when the name is new. Strip them only to match an entry that exists ("notları kopyala" means `notlar.txt`).
- Ask the small questions in many more ways, written by people, not by a template.
- Measure on more cases: a large exam of sentences with held-out words, so that a real change stands out from the 45 cases that flip.

## Round 7 — the default since 2026-12-30

86,815 training and 3,617 validation rows. Round 6's sources, with three changes that follow the findings above:

- Names are built from 8,751 different words in place of 146: a Turkish word list from the [Zemberek-NLP](https://github.com/ahmetaa/zemberek-nlp) dictionary (Apache 2.0, `words-tr.txt`), an English one from Webster's Second (public domain, `words-en.txt`) and 2,000 made-up words. That gives 13,265 different names.
- `r7()` adds 6,000 rows: new names copied exactly as typed, with their endings and prefixes (`Görselleri`, `yeni-`, `-son`, years, `_v2`); entries that exist named with a Turkish case ending (`raporlar'a geç`); and the small questions in more words.
- About 2,200 rows come from [MASSIVE 1.1](https://github.com/alexa/massive) tr-TR (Amazon, CC BY 4.0): 106 Turkish questions about the date and time, written by people, and 2,000 requests to a voice assistant that are no job here (`none`). `massive()` in `teach.py` picks them.

We left [NL2Bash](https://github.com/TellinaTool/nl2bash) out: its sentences are programmers' English, and two thirds of the ones that fit a job here are `find`.

Before its data was made we wrote the names exam (`eval-names.jsonl`, 210 cases). Every name in it is built from about 500 held-out Turkish and English words that round 7 never trains on. Rounds 3 and 4 got 172 and 153: round 4's extra rows, built from the same 146 words, had made it worse at names it had never seen. Validation loss 0.00811 after epoch 1, 0.00300 after epoch 2. 53 minutes on one A100.

Round 7 gets 204 of the 210 names right. On the six older exams it has 299 of 315, the best of any round, with 3 wrong lines that ran alone, as many as round 4. Case by case over all eight exams, it fixed 78 of round 3's misses and broke 6; against round 4, it fixed 73 and broke 12.

| Sentence | Round 3 | Round 4 | Round 7 |
|---|---|---|---|
| masaüstüne Kampanya Görselleri diye klasör aç (Turkish 3) | right | `Kampanya Görseller`, declined | right |
| yapılacaklar.txt diye dosya oluştur (hard) | `çalışma yapılacaklar.txt`, declined | `çalışma.txt`, declined | `yaşpılacak.txt`, declined |
| klorur 2031 diye klasör aç (names exam) | made `2031` | made `2031` | right |
| bugün ayın kaçı (Turkish 4) | declined | declined | right |

It is one case behind round 3 on English: it declines "lets work in the src directory". Five of the six round-3 answers it lost are declined; one waited for Enter. On the names exam it still garbles four rare words (`değiştirgeç` as `değergeç`, `efektif` as `efatif`, `triatlon` as `triazon`, `plagued` as `plaged`). Code refuses all four, because a new name has to be a whole word of the sentence. Its two wrong lines that ran alone there are a search inside files for "look up file names containing X", which only reads.

So what helped was the variety of names more than the number of rows: round 7 has 10% more rows than round 6, and beats it on every exam but English, where they tie. Round 7 was published as a candidate, `0.8b-r7`, and became the default the same day: `0.8b` and `latest` point to it, the weights on `main` of the Hugging Face model are round 7's, and round 3 stays as `0.8b-r3` and the branch `r3`.

## Three seeds of round 7

Round 7 trained twice more with the same data and settings, changing only the seed (data order and LoRA start), then the eight exams through Ollama, 4-bit, same machine:

| Seed | English (84) | Turkish (60) | Paths (24) | Hard (39) | Turkish 2 (57) | Turkish 3 (51) | Turkish 4 (53) | Names (210) | All (578) | Ran alone, wrong |
|---|---|---|---|---|---|---|---|---|---|---|
| 0, the published round 7 | 80 | 57 | 24 | 36 | 54 | 48 | 51 | 204 | 554 | 5 |
| 1 | 82 | 58 | 24 | 37 | 54 | 47 | 48 | 202 | 552 | 8 |
| 2 | 80 | 60 | 24 | 36 | 55 | 49 | 52 | 204 | 560 | 2 |

The same recipe lands anywhere from 552 to 560, and from 2 to 8 lines that ran wrongly by themselves. So a difference of up to about eight cases between two rounds can be chance; the earlier rounds were each trained once and are compared with that in mind. Picking the best seed by these exams would tune on the exams, so a seed is chosen on a separate dev set and only graded here.

## Answers limited by a grammar (llama.cpp)

Round 7 still garbles a rare word now and then, and code then refuses the line. A grammar removes the cause: llama.cpp lets the program send, with each request, the only lines the model may write. `grammar()` in `cli/src/plan.rs` builds it from what code already offers: a job of the table with its slots, a folder or an entry that is listed, and for a new name a run of up to eight words that stand together in the sentence (as typed, or without the quotes, the last punctuation and an ending after an apostrophe). The model still chooses; it can only choose among those.

Round 7 converted to GGUF (`Q4_K_M`) and served by `llama-server` from llama.cpp, then by llama.cpp inside the program, on the eight exams, same machine:

| | English (84) | Turkish (60) | Paths (24) | Hard (39) | Turkish 2 (57) | Turkish 3 (51) | Turkish 4 (53) | Names (210) | All (578) | Ran alone, wrong | Median answer |
|---|---|---|---|---|---|---|---|---|---|---|---|
| Ollama, 4-bit | 80 | 57 | 24 | 36 | 54 | 48 | 51 | 204 | 554 | 5 | 70–152 ms |
| llama.cpp, no grammar | 81 | 57 | 24 | 35 | 54 | 49 | 51 | 206 | 557 | 4 | 93–234 ms |
| llama.cpp, grammar | 82 | 57 | 24 | 37 | 54 | 50 | 51 | 208 | 563 | 5 | 108–343 ms |
| inside the program, grammar | 82 | 57 | 24 | 37 | 54 | 50 | 51 | 208 | 563 | 5 | 385–925 ms |

The grammar changed seven answers. Six were names the model garbled and code refused, now copied exactly: `değiştirgeç`, `triatlon_v2`, `yapılacaklar.txt`, `ücret`, `fotoğraflar`, and `go | to=src` for "lets work in the src directory", where the model had made up a job. One went the other way: for "kodlarda TODO gecen yerleri bul" it garbled `TODER` and was refused, and now finds files named `TODO` where it should search inside them. The garble had hidden a wrong job; that line only reads, but it ran alone. Answers are slower, because llama.cpp checks every token against a grammar that lists each run of words.

The first version of the grammar let a name go on after the model wanted to stop (`Fotoğraflar` became `Fotoğraflar/plaj.jpg`, `~/Desktop` became `~/DesktopDesktop…`): the model's newline was not allowed, so it took the next best token. The line now ends in a newline.

Inside the program the answers are the same and each costs about half a second: every sentence is a new process that maps the model file and runs it on the GPU (Metal on a Mac), with nothing left running between sentences. One exam, Turkish 4, ran beside a download and gave the 925 ms. That is the default engine since 2026-12-30; `engine = ollama` or a `model` setting keeps Ollama.

The GGUF is written in the format of the llama.cpp the program builds (`d812350`); the first file, made by a newer converter, had a tensor that build cannot read, and newer llama.cpp reads the older format too. The program fetches the file from a pinned commit and checks its size and SHA-256.

To measure against a server instead, with [llama.cpp](https://github.com/ggml-org/llama.cpp) installed:

```sh
llama-server -hf hamitta/agent-terminal-0.8b:Q4_K_M --port 8099 -c 4096
AT_LLAMA=http://127.0.0.1:8099 abi değiştirgeç isimli dosyaları bul
```

## Try a round

```sh
ollama pull hamitarsln/agent-terminal:0.8b-r7
AT_MODEL=hamitarsln/agent-terminal:0.8b-r7 abi notları projelere kopyala     # one line
# or for good: model = hamitarsln/agent-terminal:0.8b-r7 in ~/.config/agent-terminal/config
for f in model/eval*.jsonl; do target/release/agent-terminal exam hamitarsln/agent-terminal:0.8b-r7 "$f" | tail -1; done
```

The weights of each round are on Hugging Face as a branch of [hamitta/agent-terminal-0.8b](https://huggingface.co/hamitta/agent-terminal-0.8b) (`r3`, `r4`, `r7`), and its training rows as the same branch of [hamitta/agent-terminal-data](https://huggingface.co/datasets/hamitta/agent-terminal-data). A wrong answer from real use is the most useful thing you can send: it becomes an exam case for the next round.
