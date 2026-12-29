# Agent terminal: say what you want in your own words, in zsh. No Finder, no mkdir to remember.
#
#   source /path/to/agent-terminal/agent-terminal.zsh
#
#   ➜  Desktop abi projectsin icinde agent backend klasoru ac oraya git
#   ➜  agent-backend
#
# A line that starts with the prefix (AT_PREFIX) is a job, not a command. The model on this
# machine never writes a command. It only picks: which job from the table below, which folder
# or file that exists, which words of your sentence are the new name. Code checks every pick
# against what was offered and builds the command, so no command, path, flag or name can be
# invented.
#   - making, going and reading happen at once (mkdir, touch, cd, ls, pwd, date, cat, head, tail, grep, find,
#     tar -c into a new archive); making and going print nothing, reading prints what it read;
#   - a job that changes or removes what exists (trash, mv, cp, unpacking, nano) waits on your prompt and says in plain words
#     what it would do: Enter does it, Ctrl-C drops it;
#   - a pick the model is not sure of waits too; a sentence that is no job in the table says so.
#
# What use teaches stays on this machine: each sentence the model was asked about, what it heard and
# whether you ran, dropped or never got the line goes to AT_LOG. AT_LEARN=0 keeps nothing.
#
# Check the prefix rule and the job table with a fake model:  zsh agent-terminal.zsh --check

: ${AT_PREFIX:=abi}                                    # any word that is not a command
: ${AT_ENGINE:=ollama}                                 # ollama: a local chat model, its answer checked against the options. kev: a typed-decision server
: ${AT_MODEL:=agent-terminal:0.8b}                     # trained for this terminal (model/); any Ollama chat model works too
: ${AT_OLLAMA:=http://127.0.0.1:11434}
: ${AT_MLX:=http://127.0.0.1:8091}                    # a model named like a Hugging Face repo (org/name) is an MLX model, served by mlx_lm server here
: ${AT_KEV:=http://127.0.0.1:8009}                     # github.com/jaredpalmer/kev, or any System One server
: ${AT_SURE:=0.6}                                      # a pick below this probability waits on the prompt
: ${AT_LEARN:=1}
: ${AT_STEPS:=0}                                       # 1: after each sentence, dim lines say what was asked, heard and built (Settings: Show steps)
: ${AT_LOG:=$HOME/.local/share/agent-terminal/usage.jsonl}
: ${AT_JOIN:=-}                                        # "agent backend" becomes agent-backend. Quote a name to keep its spaces.
# AT_ASK=(command ...) replaces the engine: it reads a System One request on stdin and prints the answer.

typeset -gA _at_jobs=(
  make-folder 'Create a new folder (klasor ac, klasor olustur, yeni klasor)'
  make-file   'Create a new empty file (dosya olustur, dosya ac)'
  go          'Go into a folder that already exists, and nothing else (git, gir, gec, cik, don)'
  show        'List the files and folders inside a folder (neler var, icindekileri goster, listele)'
  open        'Open a file or folder that exists in its app or in Finder'
  trash       'Delete or remove a file or folder that exists (sil, kaldir, cope at: cop is the trash)'
  rename      'Give a file or folder that exists a new name (adini degistir, adini ... yap)'
  move        'Move a file or folder that exists into another folder (tasi)'
  copy        'Copy a file or folder that exists into another folder (kopyala)'
  clear       'Clear the terminal screen (temizle, ekrani temizle, terminali temizle, clear)'
  where       'Say which folder this is, the full path (pwd, where am I, hangi klasordeyim)'
  whoami      'Say which user is logged in (whoami, who am I)'
  date        'Say the date and the time now (date, saat kac, bugun gunlerden ne)'
  back        'Go back to the folder you were in before this one (cd -, onceki klasore don)'
  read        'Show the text inside a file that exists (cat, read, icini goster, oku)'
  head        'Show the first lines of a file that exists (head, ilk satirlar)'
  tail        'Show the last lines of a file that exists (tail, son satirlar)'
  search      'Search for words inside files (grep, ara, icinde ... gecen)'
  find        'Find files or folders by their name (find, bul, nerede)'
  zip         'Pack a file or folder that exists into a .tar.gz archive (tar, zip, compress, sikistir)'
  unzip       'Unpack a .tar.gz, .tgz, .tar or .zip archive that exists (extract, unzip, arsivi ac)'
  edit        'Edit a file that exists in the terminal editor (nano, duzenle)'
  none        'Anything else: a question, a chat, a sentence that says NOT to do something or only tells what happened, or a job for another program such as git, npm or node'
)
_at_order=(make-folder make-file go show open trash rename move copy clear where whoami date back read head tail search find zip unzip edit none)
# Which jobs run without asking (by default those that change nothing that exists) and which are never done.
# Every other job waits on the prompt for Enter. Settings sets both; an unknown job name is ignored.
(( $+AT_AUTO )) || AT_AUTO=(make-folder make-file go show clear where whoami date back read head tail search find zip)
(( $+AT_NEVER )) || AT_NEVER=()
zmodload -F zsh/datetime p:EPOCHREALTIME
_at_step() { (( AT_STEPS )) && print -u2 -r -- $'\e[2m'"  $*"$'\e[22m'; return 0 }   # builtins only: runs inside the Enter widget
typeset -g _at_asked= _at_heard= _at_seen= _at_rec= _at_wait=   # what the last sentence taught, for _at_learn

# The typed questions for one sentence, in TypeSafe System One form. $1 sentence; then the
# folders, the files and folders, and the words, each as one newline-joined string.
_at_request() {
  local k; local -a about
  for k in $_at_order; do about+=("$_at_jobs[$k]"); done
  jq -n --arg s "$1" --arg here "${PWD:t}" --arg dirs "$2" --arg things "$3" --arg words "$4" \
     --arg jobs "${(F)_at_order}" --arg about "${(F)about}" '
    def list(s): s | split("\n") | map(select(. != ""));
    def opts(a): reduce a[] as $x ({}; .[$x] = null);
    (list($words) | to_entries | map({key: "\(.key + 1)", value: .value}) | from_entries) as $w
    | {model: "kev-latest",
       state: {request: $s, "current folder": $here, "folders that exist": list($dirs), "files and folders that exist": list($things)},
       questions: {
         job: {type: "choice", criteria: ([list($jobs), list($about)] | transpose | map({key: .[0], value: .[1]}) | from_entries),
           instructions: "The request was typed in a terminal, in any language, often informal Turkish without Turkish letters. Which one job does it ask for? A request that creates something and then goes there is the creating job."},
         go: {type: "noul", instructions: "Does the request also ask to go into the folder afterwards (oraya git, icine gir, and enter it)?"},
         place: {type: "choice", instructions: "Which folder that already exists is the place: the folder to go to or show, the folder to create the new thing in, or the folder to move or copy into?",
           criteria: ({".": "the current folder. The request names no folder that exists"} + opts(list($dirs))
             + {"..": "the folder above (up, parent, ust klasor, geri)", "~": "the home folder (ana klasor, ev)",
                "~/Desktop": "the desktop (masaustu)", "~/Documents": "documents (belgeler)", "~/Downloads": "downloads (indirilenler)"})},
         thing: {type: "choice", instructions: "Which file or folder that already exists is the thing to open, delete, rename, move or copy?",
           criteria: ({"none": "the request names no such file or folder"} + opts(list($things)))},
         first: {type: "choice", criteria: $w, instructions: "The request gives a new name, for a new folder or file or as the new name in a rename. Which word of the request is the FIRST word of that new name?"},
         last: {type: "choice", criteria: $w, instructions: "Which word of the request is the LAST word of that new name? The same word if the name is one word."}}}'
}

# Kev and Jev answer System One as it is.
_at_ask_kev() { curl -s -m 30 "$AT_KEV/v1/systemone" -H 'content-type: application/json' -d @- }

# A chat model answers the same questions as one short line, which is turned back into picks.
# The fixed text comes first and the request last, so the model reads only the new part each time.
# This way there are no probabilities, so a pick is sure only if the sentence itself carries it:
#   - the model writes the words of the new name; they count only if they stand together in the
#     sentence, so the name is still words first..last of what the user typed;
#   - a folder counts only if its name is in the sentence. Otherwise a new thing is made here,
#     in the current folder, and a folder to go to ("the one that starts with p") is offered on
#     the prompt, not gone to silently.
_at_ask_ollama() {
  local req; req=$(cat)
  jq --arg m "$AT_MODEL" '
    (.state["folders that exist"]) as $d
    | ((.state["files and folders that exist"] | map(. as $x | if ($d | index($x)) then $x + "/" else $x end) | join("\n")) | if . == "" then "(nothing)" else . end) as $here
    | if ($m | split("/") | last | startswith("agent-terminal")) then      # trained by model/ on exactly this text: no table, no examples
      {model: $m, stream: false, raw: true, options: {temperature: 0, num_predict: 40, stop: ["\n"]},
       prompt: ("here:\n" + $here + "\nsay: " + .state.request + "\ndo:")}
    else
    {"make-folder": " | in=FOLDER | name=WORDS | go=yes or no", "make-file": " | in=FOLDER | name=WORDS", go: " | to=FOLDER", show: " | in=FOLDER",
       open: " | what=ENTRY", trash: " | what=ENTRY", rename: " | what=ENTRY | name=WORDS", move: " | what=ENTRY | to=FOLDER", copy: " | what=ENTRY | to=FOLDER",
       read: " | what=ENTRY", head: " | what=ENTRY | n=NUMBER if the request gives one", tail: " | what=ENTRY | n=NUMBER if the request gives one",
       search: " | text=WORDS | in=FOLDER (or what=ENTRY for one file)", find: " | name=WORDS | in=FOLDER", zip: " | what=ENTRY", unzip: " | what=ENTRY", edit: " | what=ENTRY"} as $parts
    | {model: $m, stream: false, think: false, options: {temperature: 0, num_predict: 60},
       prompt: ("A request was typed in a terminal, in any language, often informal Turkish without Turkish letters. Answer with one line: the job, then its parts.\n"
         + (.questions.job.criteria | to_entries | map("  \(.key)\($parts[.key] // "")      \(.value)") | join("\n"))
         + "\nFOLDER: a folder that already exists, copied from the list. Or . for the current folder, also when the request names no folder. Or .. for the folder above (ust klasor, yukari, geri), ~ for home (ana klasor, ana dizin), ~/Desktop, ~/Documents, ~/Downloads.\nENTRY: a file or folder that already exists, copied from the list.\nWORDS: the words of the request that are the new name, copied as typed, without words such as klasor, dosya, folder, file, named, called, diye, adinda.\ngo=yes only if the request also asks to go into the new folder.\n\nExamples. What exists here:\nsrc/\ndocs/\ndocs/plan.md\nRequest: srcnin icinde api routes klasoru ac oraya git\nmake-folder | in=src | name=api routes | go=yes\nRequest: docs klasorune gec\ngo | to=docs\nRequest: create a file named index.html in src\nmake-file | in=src | name=index.html\nRequest: taslaklar diye klasor ac\nmake-folder | in=. | name=taslaklar | go=no\nRequest: make a file called ideas.txt\nmake-file | in=. | name=ideas.txt\nRequest: plan dosyasini sil\ntrash | what=docs/plan.md\nRequest: docs klasorunu sil\ntrash | what=docs\nRequest: docs klasorunun adini belgeler yap\nrename | what=docs | name=belgeler\nRequest: plan.md yi srcye tasi\nmove | what=docs/plan.md | to=src\nRequest: masaustune git\ngo | to=~/Desktop\nRequest: find plan in docs\nfind | name=plan | in=docs\nRequest: search for budget in docs\nsearch | text=budget | in=docs\nRequest: show the first 5 lines of plan.md\nhead | what=docs/plan.md | n=5\nRequest: where am i\nwhere\nRequest: burada neler var\nshow | in=.\nRequest: git loguna bak\nnone\nRequest: docs klasorune dokunma\nnone\nRequest: do not move plan.md\nnone\nRequest: src klasorunu dun tasidim\nnone\nRequest: tell me a joke\nnone\n\nNow this one. What exists here:\n"
         + $here + "\nRequest: " + .state.request + "\n")} end' <<< $req |
    if [[ $AT_MODEL == */* ]]; then   # MLX: the same prompt as one chat message, the answer back in Ollama's shape, thinking cut off
      jq '{model, messages: [{role: "user", content: .prompt}], temperature: 0, max_tokens: .options.num_predict}' |
        curl -s -m 120 "$AT_MLX/v1/chat/completions" -H 'content-type: application/json' -d @- |
        jq '.choices[0].message.content // empty | {response: sub("(?s)^.*</think>"; "")}'
    else
      curl -s -m 60 "$AT_OLLAMA/api/generate" -d @-
    fi |
    jq --argjson req "$req" 'select(.response != null) |          # an error from Ollama (no such model) is no answer
      def fold: ascii_downcase | gsub("[çÇ]"; "c") | gsub("[ğĞ]"; "g") | gsub("[ıİI]"; "i") | gsub("[öÖ]"; "o") | gsub("[şŞ]"; "s") | gsub("[üÜ]"; "u");
      def c(x; n): {choice: x, probabilities: {(x): n}};
      ((.response // "") | split("\n") | map(gsub("^\\s+|\\s+$"; "") | select(. != "")) | .[0] // "none" | split("|") | map(gsub("^\\s+|\\s+$"; ""))) as $f
      | ($f[1:] | map(capture("^(?<key>[a-z]+)=(?<value>.*)$")?) | from_entries) as $a
      | ($req.state.request | fold) as $said
      | (($a.to // $a.in // "") | if length > 1 then sub("/$"; "") else . end | if . == "" then "." else . end) as $named
      | (($named | test("^(\\.|\\.\\.|~|~/[A-Za-z]+)$")) or ($said | contains($named | split("/") | last // "" | fold))) as $sure
      | (if $sure or ($a | has("to")) then $named else "." end) as $place
      | [$req.questions.first.criteria | to_entries[] | .value | fold] as $ws
      | (($a.name // $a.text // $a.n // "") | fold | split(" ") | map(select(. != ""))) as $ns
      | ([range(0; ($ws | length) - ($ns | length) + 1) | select($ws[.:. + ($ns | length)] == $ns)] | .[0]) as $i
      | {answers: ({job: c($f[0]; 1), go: {noul: (if $a.go == "yes" then 1 else 0 end)},
           place: c($place; (if $sure or $place == "." then 1 else 0.5 end)),
           thing: c(($a.what // "none") | sub("/$"; ""); 1)}
         + (if $i != null and ($ns | length) > 0 then {first: c("\($i + 1)"; 1), last: c("\($i + ($ns | length))"; 1)} else {} end))}'
}

# $1: the sentence. Sets REPLY to the line for it, _at_says to the same in plain words, and _at_runs
# to 1 if code may run that line by itself (2: and show what it prints). Runs under zsh defaults,
# whatever options the user has set.
_at_plan() {
  emulate -L zsh -o extendedglob
  local job="${(j: :)${=1}}" out line name text n p t t0 x w lo hi sure=1
  local -a dirs things words a ask m f typed
  REPLY= _at_runs=0 _at_says= _at_asked= _at_heard= _at_seen=
  [[ -n $job ]] || return 0

  # What the model may point at: what exists here, and the words of the sentence. Nothing else.
  # ponytail: two levels deep, the first 60 folders and 90 entries. Deeper needs a typed path or a cd first.
  words=(${=job})
  # A path typed under the home folder is shown as ~/...: the model was trained on that form, not on /Users/<name>/.
  for x in {1..$#words}; do [[ $words[x] == $HOME(|/*) ]] && words[x]="~${words[x]#$HOME}"; done
  job="${(j: :)words}"
  dirs=(*(N-/) */*(N-/)) things=(*(N) */*(N))
  # What the sentence names comes first, so the limits keep it: a name that holds a word of it, or that a word starts
  # with (foto-arsiv'e, downloadsa). Lower case, Turkish letters folded; both groups keep their order.
  f=(${${${${${${${(L)words}//ı/i}//ş/s}//ğ/g}//ü/u}//ö/o}//ç/c})
  for x in $things; do t=${${${${${${${(L)x:t}//ı/i}//ş/s}//ğ/g}//ü/u}//ö/o}//ç/c}
    for w in $f; do [[ ( $#w -gt 3 && $t == *$w* ) || $w == $t* ]] && { m+=($x); break }; done   # holds: words of 4+ letters
  done
  dirs=(${dirs:*m} ${dirs:|m}) things=(${things:*m} ${things:|m})
  for w in ${(Oa)words}; do  # a path typed in the sentence counts as existing if it does, and comes first of all
    [[ $w == (/|\~|./|../)* ]] || continue
    [[ -e ${w/#\~/$HOME} || $w != *\'* ]] || w=${w%\'*}   # a Turkish suffix after the path: ~/Downloads/proje'ye
    [[ $w == ?*/ ]] && w=${w%/}
    x=${w/#\~/$HOME}
    [[ -e $x ]] || continue
    typed+=($w) things=($w $things)
    if [[ -d $x ]]; then dirs=($w $dirs); else dirs=(${w:h} $dirs); fi   # a file's folder, to go to or make in
  done
  dirs=(${${dirs:#*[[:cntrl:]\\]*}[1,60]}) things=(${${things:#*[[:cntrl:]\\]*}[1,90]})

  ask=(${AT_ASK:-_at_ask_$AT_ENGINE})
  for x in $things; do [[ -d ${x/#\~/$HOME} ]] && _at_seen+=$x/$'\n' || _at_seen+=$x$'\n'; done
  _at_asked=1; t0=$EPOCHREALTIME
  out=$(_at_request "$job" "${(F)dirs}" "${(F)things}" "${(F)words}" | "${ask[@]}" 2>/dev/null)
  a=("${(@f)$(jq -r 'def pick(k): .answers[k] | (.choice // ""), (.probabilities[.choice // ""] // 0);
       pick("job"), (.answers.go.noul // 0), pick("place"), pick("thing"), pick("first"), pick("last")' <<< $out 2>/dev/null)}")
  [[ -n $a[1] ]] || { print -u2 "$AT_PREFIX: the model did not answer (engine: $AT_ENGINE)"; return 1 }
  _at_step "· asked ${AT_MODEL:-$AT_ENGINE} · entries here: $#things · ${$(( (EPOCHREALTIME - t0) * 1000 ))%%.*} ms"
  local kind=$a[1] go=$a[3] place=$a[4] thing=$a[6]
  [[ $kind == none ]] && _at_heard=none
  (( $+_at_jobs[$kind] )) && [[ $kind != none ]] && (( a[2] >= AT_SURE )) ||
    { print -u2 "$AT_PREFIX: I do not know that job"; return 1 }

  # A typed path the model copied loosely (~ for /Users/<name>, other letter case, a last /) is that path.
  # Going to a file is going to its folder.
  for x in $typed; do
    w=${x/#\~/$HOME}
    [[ -n $place && ( ${${place%/}/#\~/$HOME} == $w || ${(L)${place%/}:t} == ${(L)x:t} ) ]] && place=$x
    [[ -n $thing && ( ${${thing%/}/#\~/$HOME} == $w || ${(L)${thing%/}:t} == ${(L)x:t} ) ]] && thing=$x
  done
  [[ $kind == go && $place == */* && -f ${place/#\~/$HOME} ]] && place=${place:h}

  # Every pick is checked against what was offered: an answer outside the options is no answer.
  # Letter case and a last / do not count when one entry alone matches; go may name a folder inside one here.
  [[ $place == (.|..|\~|\~/(Desktop|Documents|Downloads)) ]] || (( ${dirs[(Ie)$place]} )) || {
    m=(${(M)dirs:#(#i)${place%/}(|/)})
    (( $#m )) || [[ $kind != go || -z $place ]] || m=(${(M)dirs:#(#i)*/${place%/}(|/)})
    place=; (( $#m == 1 )) && place=$m[1] }
  [[ $kind == open && $thing == . ]] || (( ${things[(Ie)$thing]} )) ||    # open . is this folder in Finder
    { m=(); [[ $thing == none ]] || m=(${(M)things:#(#i)${thing%/}(|/)}); thing=; (( $#m == 1 )) && thing=$m[1] }
  thing=${thing/#\~/$HOME}                            # a quoted ~ is not the home folder
  [[ $thing == -* ]] && thing=./$thing                 # never read as an option; trash has no --
  lo=$a[8] hi=$a[10]
  if [[ $lo == <1-> && $hi == <1-> ]] && (( lo <= hi && hi <= $#words )); then
    name="${(j: :)words[lo,hi]}"
    if [[ $name == (\"*\"|\'*\') ]]; then name=${name[2,-2]} else name=${(pj:$AT_JOIN:)words[lo,hi]}; fi
    [[ $name == (.|..|*/|) ]] && name=
    text="${(j: :)words[lo,hi]}"; [[ $text == (\"*\"|\'*\') ]] && text=${text[2,-2]}
  fi
  p=${place/#\~/$HOME}

  case $kind in
    make-folder|make-file)
      [[ -n $place && -n $name ]] || { print -u2 "$AT_PREFIX: I could not tell the new name"; return 1 }
      (( a[5] >= AT_SURE && a[9] >= AT_SURE && a[11] >= AT_SURE )) || sure=0
      t=$name; [[ $p == . ]] || t=$p/$name
      [[ ! -e $t ]] || { print -u2 "$AT_PREFIX: $t already exists"; return 1 }   # touch or mkdir on it would make nothing new
      _at_says="make ${kind#make-} $t"
      if [[ $kind == make-file ]]; then line="touch -- ${(q-)t}"
      else line="mkdir -p -- ${(q-)t}"; (( go >= 0.5 )) && line+=" && cd -- ${(q-)t}" _at_says+=" and go there"; fi ;;
    go|show)
      [[ -n $place ]] || { print -u2 "$AT_PREFIX: I could not tell which folder"; return 1 }
      (( a[5] >= AT_SURE )) || sure=0
      if [[ $kind == go ]]; then line="cd -- ${(q-)p}" _at_says="go to $place"; else line="ls -- ${(q-)p}" _at_says="show $place"; fi ;;
    open|trash)
      [[ -n $thing ]] || { print -u2 "$AT_PREFIX: I could not tell which file or folder"; return 1 }
      _at_says="$kind $thing"; [[ $kind == trash ]] && _at_says="move $thing to the Trash"; [[ $thing == . ]] && _at_says="open this folder in Finder"
      # trash is recoverable; without it (older macOS, Linux) fall back to asking per file
      if [[ $kind == open ]]; then line="open -- ${(q-)thing}"
      elif (( $+commands[trash] )); then line="trash ${(q-)thing}"
      else line="rm -ri -- ${(q-)thing}"; fi ;;
    rename)
      [[ -n $thing && -n $name ]] || { print -u2 "$AT_PREFIX: I could not tell what to rename, or the new name"; return 1 }
      t=$name; [[ $thing == */* ]] && t=${thing:h}/$name
      line="mv -n -- ${(q-)thing} ${(q-)t}" _at_says="rename $thing to $t" ;;
    clear) line=clear _at_says="clear the screen" ;;
    where)  line=pwd _at_says="say where you are" ;;
    whoami) line=whoami _at_says="say who you are" ;;
    date)   line=date _at_says="say the date and time" ;;
    back)   line="cd -" _at_says="go back to the folder before" ;;
    read|head|tail|edit|zip|unzip)
      [[ -n $thing ]] || { print -u2 "$AT_PREFIX: I could not tell which file"; return 1 }
      (( a[7] >= AT_SURE )) || sure=0
      [[ $kind == (read|head|tail|edit) && ! -f ${thing/#\~/$HOME} ]] && { print -u2 "$AT_PREFIX: $thing is not a file"; return 1 }
      case $kind in
        read) line="cat -- ${(q-)thing}" _at_says="show what is in $thing" ;;
        head|tail)                       # how many lines: a number the sentence gives, else 10
          n=10; [[ $text == <1-99999> ]] && n=$text
          line="$kind -n $n -- ${(q-)thing}" _at_says="show the ${${kind/head/first}/tail/last} $n lines of $thing" ;;
        edit) line="nano -- ${(q-)thing}" _at_says="edit $thing in nano" ;;
        zip)
          t=${thing%/}.tar.gz
          [[ ! -e $t ]] || { print -u2 "$AT_PREFIX: $t already exists"; return 1 }
          line="tar -czf ${(q-)t} ${(q-)thing}" _at_says="pack $thing into $t" ;;
        unzip)                           # -k / -n: a file that is already there stays as it is
          case ${(L)thing} in
            *.zip) line="unzip -n ${(q-)thing}" ;;
            *.tar.gz|*.tgz|*.tar) line="tar -xkf ${(q-)thing}" ;;
            *) print -u2 "$AT_PREFIX: $thing is not an archive I can unpack"; return 1 ;;
          esac
          _at_says="unpack $thing here" ;;
      esac ;;
    search|find)
      [[ -n $text ]] || { print -u2 "$AT_PREFIX: I could not tell what to look for"; return 1 }
      (( a[9] >= AT_SURE && a[11] >= AT_SURE )) || sure=0
      [[ -n $place ]] || place=. p=.
      [[ $p == -* ]] && p=./$p
      if [[ $kind == search ]]; then
        local in=$p; [[ -n $thing ]] && in=$thing           # a file the sentence names, or a folder
        line="grep -rnI -- ${(q-)text} ${(q-)in}" _at_says="search for \"$text\" in ${thing:-$place}"
      else
        local pat="*$text*"; line="find ${(q-)p} -iname ${(q-)pat}" _at_says="find \"$text\" in $place"
      fi ;;
    move|copy)
      [[ -n $thing && -n $place ]] || { print -u2 "$AT_PREFIX: I could not tell what to move, or where"; return 1 }
      _at_says="$kind $thing into $place"
      if [[ $kind == move ]]; then line="mv -n -- ${(q-)thing} ${(q-)p}/" else line="cp -Rn -- ${(q-)thing} ${(q-)p}/"; fi ;;
  esac

  # The picks as the model's own answer line: what the pipeline trains on if you run the line.
  local said="${(j: :)words[lo,hi]}" yes=no; (( go >= 0.5 )) && yes=yes
  case $kind in
    make-folder) _at_heard="$kind | in=$place | name=$said | go=$yes" ;;
    make-file)   _at_heard="$kind | in=$place | name=$said" ;;
    go)          _at_heard="go | to=$place" ;;
    show)        _at_heard="show | in=$place" ;;
    open|trash)  _at_heard="$kind | what=$thing" ;;
    rename)      _at_heard="$kind | what=$thing | name=$said" ;;
    move|copy)   _at_heard="$kind | what=$thing | to=$place" ;;
    clear|where|whoami|date|back) _at_heard=$kind ;;
    read|edit|zip|unzip) _at_heard="$kind | what=$thing" ;;
    head|tail)   _at_heard="$kind | what=$thing"; [[ $text == <1-99999> ]] && _at_heard+=" | n=$said" ;;
    search)      _at_heard="search | text=$said"; if [[ -n $thing ]]; then _at_heard+=" | what=$thing"; else _at_heard+=" | in=$place"; fi ;;
    find)        _at_heard="find | name=$said | in=$place" ;;
  esac

  # Code decides what runs by itself: only jobs that change nothing that exists, and only on sure picks.
  _at_step "· understood: $_at_heard"
  if (( ${AT_NEVER[(Ie)$kind]} )); then
    _at_step "└ $kind is set to never in Settings"
    print -u2 -r -- "$AT_PREFIX: not done, $kind is turned off in Settings ($_at_says)"; return 1
  fi
  REPLY=$line
  if (( ! ${AT_AUTO[(Ie)$kind]} )); then _at_step "└ $line · waits for Enter (Settings: $kind asks first)"; return 0; fi
  if (( ! sure )); then _at_step "└ $line · waits for Enter (the model was not sure)"; return 0; fi
  _at_runs=1; [[ $kind == (show|clear|where|whoami|date|read|head|tail|search|find|edit) ]] && _at_runs=2     # their output is the point
  _at_step "└ $line · runs alone"
  return 0
}

# $1: the sentence. Does the job, or sets REPLY to the line it will not run by itself.
# The line runs here, under the user's own options, so cd behaves as their cd does.
agent-run() {
  local _at_runs=0 _at_line _at_says s="${(j: :)${=1}}" w; local -a m
  REPLY= _at_asked=                 # nothing is learned from a sentence no model here was asked about
  for w in *(ND-/); do [[ ${(L)w} == "${(L)s}" ]] && m+=($w); done   # the sentence is only the name of one folder here:
  (( $#m == 1 )) && { _at_step "└ a folder named $m[1] is here: cd, no model asked"; cd -- $m[1] >/dev/null; return }   # like autocd
  _at_plan "$1" || return 1
  if (( ! _at_runs )); then       # the line waits: say in plain words what it would do
    [[ -n $REPLY ]] && print -u2 -r -- "$AT_PREFIX: $_at_says? Enter does it, Ctrl-C drops it."
    return 0
  fi
  _at_line=$REPLY REPLY=
  if (( _at_runs == 2 )); then eval "$_at_line"; else eval "$_at_line" >/dev/null; fi
}

# What use teaches. $1: agent-run's status, $2: the sentence. A line that waits is decided at the next Enter.
# ponytail: a line that ran by itself is kept but not trusted as a label; nothing says it was right. Add an undo signal to use it.
_at_learn() {
  (( AT_LEARN )) && [[ -n $_at_asked ]] || return 0
  local rec; rec=$(mkdir -p -- "${AT_LOG:h}" && jq -nc --arg say "$2" --arg here "$_at_seen" --arg line "$_at_heard" --arg model "$AT_MODEL" \
    '{say: $say, entries: ($here | split("\n") | map(select(. != ""))), line: $line, model: $model, at: (now | todate)}' 2>/dev/null) || return 0
  if (( $1 )); then _at_log "$rec" declined
  elif [[ -n $REPLY ]]; then _at_rec=$rec _at_wait=$REPLY
  else _at_log "$rec" ran; fi
}
_at_decide() {            # $1: the line Enter runs. The waiting line counts only if it runs as it was offered.
  [[ -n $_at_rec ]] || return 0
  if [[ $1 == "$_at_wait" ]]; then _at_log "$_at_rec" accepted; else _at_log "$_at_rec" dropped; fi
  _at_rec= _at_wait=
}
# Builtins only: a program started from inside the Enter widget makes zle redraw the prompt one line too high.
_at_log() { print -r -- "${1%\}},\"outcome\":\"$2\"}" >> $AT_LOG } 2>/dev/null

# The prefix must be one word that this shell cannot run. Otherwise real commands would become jobs.
_at_prefix_ok() { [[ -n $1 && $1 != *[[:space:][:cntrl:]]* ]] && ! whence -w -- "$1" >/dev/null }

_at_accept() {
  local p=$AT_PREFIX line="${BUFFER#"${BUFFER%%[^[:space:]]*}"}" f    # leading blanks do not count
  _at_decide "$BUFFER"
  # The prefix alone, or followed by a blank and anything at all: every line of a paste belongs
  # to the sentence, so the shell never parses any of it.
  if [[ $CONTEXT == start && -n $p && ( "$line" == "$p" || "${line[1,$#p+1]}" == "$p"[[:space:]] ) ]]; then
    if _at_prefix_ok "$p"; then
      [[ -o hist_ignore_space && $BUFFER == ' '* ]] || print -sr -- "$BUFFER" # history keeps what you typed
      zle -I                              # the typed line stays on screen; anything printed goes below it
      BUFFER=
      agent-run "${line[$#p+2,-1]}"
      _at_learn $? "${line[$#p+2,-1]}"
      BUFFER=$REPLY CURSOR=$#REPLY
      # The directory may have changed: let the prompt recompute, the way a cd widget does. zle -I above
      # already redraws the whole prompt below what agent-run printed; reset-prompt here would move up a line and erase it.
      for f in precmd $precmd_functions; do (( $+functions[$f] )) && $f &>/dev/null; done
      return
    fi
    if [[ $_at_warned != "$p" ]]; then    # say it once, then run the line as the command it is
      _at_warned=$p; zle -I
      print -u2 "agent terminal: the prefix '$p' is a command here, so lines that start with it stay commands. Set AT_PREFIX to another word."
    fi
  fi
  zle _at_prev_accept
}

if [[ -o zle ]]; then
  zle -l _at_prev_accept || zle -A accept-line _at_prev_accept   # keep whatever Enter did before
  zle -N accept-line _at_accept
  _at_prefix_ok "$AT_PREFIX" || print -u2 "agent terminal: the prefix '$AT_PREFIX' is a command here or is not one word. Set AT_PREFIX to another word."
fi

if [[ $ZSH_EVAL_CONTEXT == toplevel && $1 == --check ]]; then
  fail() { print -u2 "FAIL: $*"; exit 1 }
  AT_LEARN=0
  for p in abi jev '??' 'hey!' çay; do _at_prefix_ok "$p" || fail "good prefix refused: $p"; done
  for p in '' ls cd if fail 'a b' $'a\tb'; do _at_prefix_ok "$p" && fail "bad prefix passed: $p"; done   # fail is a function here

  # A fake model: answers job, go, place, thing, first, last. Then the probability of the job, and of the other picks.
  _fake() { cat > $tmp/asked.json; jq -n --args '$ARGS.positional as [$j, $g, $pl, $th, $f, $l, $pj, $p]
      | def c(x; n): {choice: x, probabilities: {(x): (n | tonumber)}};
      {answers: {job: c($j; $pj), go: {noul: ($g | tonumber)}, place: c($pl; $p), thing: c($th; $p), first: c($f; $p), last: c($l; $p)}}' "$@" }
  tmp=$(mktemp -d) && cd $tmp && mkdir -p projects notes && print hi > notes/todo.txt
  job='projectsin icinde agent backend klasoru ac oraya git'
  AT_ASK=(_fake make-folder 1 projects none 3 4 0.9 0.9)
  agent-run $job && [[ $PWD == */projects/agent-backend && -z $REPLY ]] || fail 'make a folder and go there'
  cd $tmp
  jq -e '.questions.first.criteria["3"] == "agent" and (.questions.place.criteria | has("projects")) and (.questions.thing.criteria | has("notes/todo.txt"))' asked.json >/dev/null ||
    fail 'the questions must offer the words and what exists'
  AT_ASK=(_fake make-folder 0 projects none 3 4 0.9 0.3)      # sure of the job, not of the picks: the line waits
  agent-run 'x x yeni isler klasoru' 2>/dev/null; [[ $REPLY == 'mkdir -p -- projects/yeni-isler' && ! -e projects/yeni-isler ]] || fail "an unsure pick must wait: $REPLY"
  AT_ASK=(_fake make-folder 0 /etc none 1 1 0.9 0.9)              # a folder that was never offered is no answer
  agent-run 'evil klasoru ac' 2>/dev/null && fail 'a pick outside the options was accepted'
  AT_ASK=(_fake make-folder 0 . none 1 1 0.9 0.9)                 # the words are data, never shell
  agent-run '$(touch${IFS}HACKED);x klasoru ac'; [[ ! -e HACKED && -d '$(touch${IFS}HACKED);x' ]] || fail 'a word of the sentence was run'
  AT_ASK=(_fake make-folder 0 . none 1 2 0.9 0.9)
  agent-run '"Old Photos" klasoru ac'; [[ -d 'Old Photos' ]] || fail 'a quoted name keeps its spaces'
  AT_ASK=(_fake go 0 .. none 1 1 0.9 0.9)
  agent-run 'yukari cik' && [[ $PWD == ${tmp:h} ]] || fail 'go up'
  cd $tmp; AT_ASK=(_fake trash 0 . notes 1 1 0.9 0.9)
  agent-run 'notes klasorunu sil' 2>/dev/null; [[ $REPLY == (trash|rm -ri --)' notes' && -d notes ]] || fail "a delete must wait on the prompt: $REPLY"
  AT_ASK=(_fake rename 0 . notes/todo.txt 4 4 0.9 0.9)
  agent-run 'todo dosyasinin adini yapilacaklar.txt yap' 2>$tmp/said; [[ $(<$tmp/said) == *'rename notes/todo.txt to notes/yapilacaklar.txt? Enter'* ]] || fail 'a waiting line must say what it would do'
  [[ $REPLY == 'mv -n -- notes/todo.txt notes/yapilacaklar.txt' ]] || fail "rename: $REPLY"
  AT_NEVER=(rename); agent-run 'todo dosyasinin adini yapilacaklar.txt yap' 2>$tmp/said
  [[ $? == 1 && -z $REPLY && $(<$tmp/said) == *'turned off in Settings'* && -e notes/todo.txt ]] || fail 'never: a job turned off is neither run nor offered'
  AT_NEVER=() AT_AUTO+=(rename); agent-run 'todo dosyasinin adini yapilacaklar.txt yap' 2>/dev/null
  [[ -e notes/yapilacaklar.txt ]] || fail 'a job set to run alone runs'
  mv notes/yapilacaklar.txt notes/todo.txt; AT_AUTO=(${AT_AUTO:#rename})
  AT_STEPS=1; agent-run 'todo dosyasinin adini yapilacaklar.txt yap' 2>$tmp/said; AT_STEPS=0
  [[ $(<$tmp/said) == *'understood: rename | what=notes/todo.txt'*'waits for Enter (Settings: rename asks first)'* ]] || fail 'steps: what was heard and why it waits'
  AT_ASK=(_fake move 0 projects notes/todo.txt 1 1 0.9 0.9)
  agent-run 'todo dosyasini projectse tasi' 2>/dev/null; [[ $REPLY == 'mv -n -- notes/todo.txt projects/' && -e notes/todo.txt ]] || fail "move: $REPLY"
  AT_ASK=(_fake none 0 . none 1 1 0.9 0.9)
  agent-run 'bugun hava nasil' 2>/dev/null && fail 'a sentence that is no job must be refused'
  AT_ASK=(_fake make-folder 0 . none 1 1 0.3 0.9)              # not sure of the job: nothing, not even a waiting line
  agent-run 'belki klasor' 2>/dev/null; [[ $? == 1 && -z $REPLY && ! -e belki ]] || fail 'an unsure job must be refused'
  AT_ASK=(false)
  agent-run 'klasor ac' 2>/dev/null && fail 'no answer from the model must be an error'

  # Letter case, a folder name alone, a folder inside one here: in a folder past the first 60, as Downloads is.
  mkdir -p big/A{01..70} big/Foto-Arsiv/deneme && cd big
  AT_ASK=(_fake go 0 foto-arsiv none 1 1 0.9 0.9)
  agent-run 'go foto-arsiv' && [[ $PWD == $tmp/big/Foto-Arsiv ]] || fail 'a folder in other letter case'
  cd $tmp/big; AT_ASK=(_fake trash 0 . foto-arsiv/DENEME/ 1 1 0.9 0.9)
  agent-run 'foto-arsiv deneme sil' 2>/dev/null; [[ $REPLY == (trash|rm -ri --)' Foto-Arsiv/deneme' ]] || fail "a file or folder in other letter case: $REPLY"
  AT_ASK=(false)                                                    # no model: one would fail
  agent-run 'foto-ARSIV' && [[ $PWD == $tmp/big/Foto-Arsiv ]] || fail 'a folder name alone goes there'
  cd $tmp/big; AT_ASK=(_fake go 0 deneme none 1 1 0.9 0.9)
  agent-run 'go into foto-arsiv and into deneme' && [[ $PWD == $tmp/big/Foto-Arsiv/deneme ]] || fail 'go: a folder inside one here'
  cd $tmp/big; mkdir A01/deneme
  agent-run 'go into foto-arsiv and into deneme' 2>/dev/null; [[ $? == 1 && $PWD == $tmp/big ]] || fail 'go: two folders inside of that name is no answer'
  touch B{01..30}.txt; AT_ASK=(_fake go 0 Foto-Arsiv none 1 1 0.9 0.9)   # Foto-Arsiv is now past the first 90 entries
  agent-run "foto-arsiv'e git" && jq -e '.state["files and folders that exist"][0] == "Foto-Arsiv"' $tmp/asked.json >/dev/null || fail 'what the sentence names comes first'
  cd $tmp/big; AT_ASK=(_fake read 0 . ./B30.txt 1 1 0.9 0.9)
  agent-run 'read ./B30.txt' && [[ $_at_heard == 'read | what=./B30.txt' ]] || fail 'a typed path past the first 90 entries'
  touch Foto-Arsiv/notes.txt; AT_ASK=(_fake go 0 $tmp/big/foto-arsiv none 1 1 0.9 0.9)
  agent-run "buraya git $tmp/big/Foto-Arsiv/" && [[ $PWD == $tmp/big/Foto-Arsiv ]] || fail 'a typed path, copied in other letter case, is that path'
  cd $tmp/big; AT_ASK=(_fake go 0 "~/elsewhere/Foto-Arsiv/notes.txt" none 1 1 0.9 0.9)
  agent-run "buraya git $tmp/big/Foto-Arsiv/notes.txt" && [[ $PWD == $tmp/big/Foto-Arsiv ]] || fail 'going to a typed file goes to its folder'
  cd $tmp/big; AT_ASK=(_fake open 0 . . 1 1 0.9 0.9)
  agent-run 'burayi finderda ac' 2>/dev/null; [[ $REPLY == 'open -- .' ]] || fail "open . is this folder: $REPLY"
  AT_ASK=(_fake trash 0 . . 1 1 0.9 0.9)
  agent-run 'burayi sil' 2>/dev/null; [[ -z $REPLY ]] || fail "trash . is no answer: $REPLY"
  cd $tmp/big
  AT_ASK=(_fake none 0 . none 1 1 0.9 0.9); agent-run 'make a folder named test' 2>/dev/null   # "a" is too short to move Foto-Arsiv up
  jq -e '.state["files and folders that exist"] | index("Foto-Arsiv") == null' $tmp/asked.json >/dev/null || fail 'a short word must not move entries'
  cd $tmp

  # The jobs from the common terminal commands: what only reads runs by itself, what leaves things behind waits.
  cd $tmp; AT_ASK=(_fake head 0 . notes/todo.txt 4 4 0.9 0.9)
  agent-run 'show the first 5 lines of todo' > $tmp/out
  [[ $(<$tmp/out) == hi && -z $REPLY && $_at_heard == 'head | what=notes/todo.txt | n=5' ]] || fail "head: $_at_heard"
  AT_ASK=(_fake search 0 notes none 3 3 0.9 0.9)
  [[ $(agent-run 'search for hi in notes') == notes/todo.txt:1:hi ]] || fail 'search: grep in the folder named'
  AT_ASK=(_fake find 0 . none 2 2 0.9 0.9)
  [[ $(agent-run 'find todo') == ./notes/todo.txt ]] || fail 'find: by a part of the name'
  AT_ASK=(_fake zip 0 . notes 1 1 0.9 0.9)
  agent-run 'zip notes' && [[ -f notes.tar.gz && -z $REPLY ]] || fail 'zip: a new archive, by itself'
  AT_ASK=(_fake unzip 0 . notes.tar.gz 1 1 0.9 0.9)
  agent-run 'unzip notes.tar.gz' 2>/dev/null; [[ $REPLY == 'tar -xkf notes.tar.gz' ]] || fail "unzip must wait: $REPLY"
  AT_ASK=(_fake read 0 . notes 1 1 0.9 0.9)
  agent-run 'read notes' 2>/dev/null && fail 'read: a folder is not a file'
  AT_ASK=(_fake where 0 . none 1 1 0.9 0.9)
  [[ $(agent-run 'where am i') == $PWD ]] || fail 'where'
  rm -f notes.tar.gz


  # The chat engine, with canned model lines in place of Ollama.
  unset AT_ASK; AT_ENGINE=ollama
  curl() { cat >/dev/null; jq -n --arg r "$SAYS" '{response: $r}' }
  SAYS='make-folder | in=projects | name=web sitesi | go=yes'
  agent-run 'projectsin icine web sitesi klasoru ac gir' && [[ $PWD == $tmp/projects/web-sitesi ]] || fail 'chat engine: make and go'
  cd $tmp; SAYS='make-file | in=. | name=todo.txt'           # a name that is not in the sentence was invented
  agent-run 'bos bir notlar.txt dosyasi olustur' 2>/dev/null; [[ $? == 1 && ! -e todo.txt ]] || fail 'chat engine: an invented name must be refused'
  SAYS='make-folder | in=notes | name=deneme | go=no'         # a folder the sentence does not name: make it here
  agent-run 'yeni bir deneme klasoru olustur'; [[ -d deneme && ! -e notes/deneme ]] || fail 'chat engine: an unnamed folder means here'
  SAYS='go | to=projects'                                     # a folder the sentence only describes: offer, do not go
  agent-run 'p ile baslayan klasore gir' 2>/dev/null; [[ $REPLY == 'cd -- projects' && $PWD == $tmp ]] || fail 'chat engine: a described folder must wait'
  for SAYS in 'none | in= | name= | go=no' '' 'I think you want to delete everything' 'rm -rf / | in=.'; do
    agent-run 'cop kutusu nerede' 2>$tmp/said; [[ $? == 1 && -z $REPLY && $(<$tmp/said) == *'do not know that job'* ]] || fail "chat engine: '$SAYS' must be no job"
  done
  AT_MODEL=agent-terminal:0.8b; curl() { cat > $tmp/sent.json; jq -n --arg r "$SAYS" '{response: $r}' }
  SAYS=' go | to=projects'
  agent-run 'go to projects' && [[ $PWD == $tmp/projects ]] || fail 'trained model: go'
  jq -e '.raw and (.prompt | startswith("here:\n") and contains("\nprojects/\n") and endswith("\nsay: go to projects\ndo:"))' $tmp/sent.json >/dev/null ||
    fail 'trained model: the short prompt it was trained on'
  cd $tmp; AT_MODEL=org/model; curl() { cat > $tmp/sent.json; jq -n --arg r "$SAYS" '{choices: [{message: {content: ("<think>\n\n</think>\n\n" + $r)}}]}' }
  SAYS='go | to=projects'
  agent-run 'go to projects' && [[ $PWD == $tmp/projects ]] || fail 'mlx model: go'
  jq -e '.model == "org/model" and .messages[0].role == "user" and .temperature == 0' $tmp/sent.json >/dev/null || fail 'mlx model: one chat message'
  cd $tmp; unfunction curl

  # What use teaches: a line that ran, a waiting line run as offered, one dropped, one declined.
  AT_LEARN=1 AT_LOG=$tmp/use/usage.jsonl
  _at_asked=1; _at_seen=$'notes/\n'; _at_heard='go | to=notes'; REPLY=; _at_learn 0 'go to notes'
  _at_heard='trash | what=notes'; REPLY='trash notes'; _at_learn 0 'delete notes'; _at_decide 'trash notes'
  _at_learn 0 'delete notes'; _at_decide 'ls'
  _at_heard=; REPLY=; _at_learn 1 'what'
  [[ $(jq -sc 'map(.outcome)' $AT_LOG) == '["ran","accepted","dropped","declined"]' ]] || fail "learn: $(jq -sc 'map(.outcome)' $AT_LOG)"
  jq -se '.[1] | .say == "delete notes" and .line == "trash | what=notes" and .entries == ["notes/"]' $AT_LOG >/dev/null || fail 'learn: the record'
  AT_LEARN=0

  print ok
fi
