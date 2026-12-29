#!/bin/zsh
# The exam: every case of a jsonl file goes through the terminal's own code (_at_plan) with one model.
#   zsh model/eval.zsh MODEL FILE         one JSON line per case, then a summary line
# A case is {say, entries, want}. Each case gets a fresh folder holding exactly its entries. The right
# command is what the same code builds when the answer is want; the model's command is compared to it.
# That folder is also the home folder: {home} in say is its full path, as a user pastes /Users/<name>/...;
# a case may give cwd, a folder among its entries to start in.
# Without want (labelling usage) the line is only what the model heard.
zmodload zsh/datetime
model=$1 file=$2
AT_LEARN=0 AT_ENGINE=ollama AT_MODEL=$model
source ${0:A:h:h}/agent-terminal.zsh
root=$(mktemp -d) realhome=$HOME
trap 'cd /; rm -rf -- $root' EXIT
right=0 declined=0 waited=0 ran=0 bad=0 n=0; typeset -a ms

while IFS= read -r c; do
  cd $(mktemp -d $root/c.XXXXXX); h=$PWD
  for e in "${(@f)$(jq -r '.entries[]' <<< $c)}"; do
    [[ -n $e ]] || continue
    if [[ $e == */ ]]; then mkdir -p -- $e; else mkdir -p -- ${e:h}; : > $e; fi
  done
  say=$(jq -r .say <<< $c) want=$(jq -r '.want // ""' <<< $c) exp=
  say=${say//\{home\}/$h}; cd -- $(jq -r '.cwd // "."' <<< $c); HOME=$h
  if [[ -n $want ]]; then     # the right answer through the same code, in place of the model
    curl() { cat >/dev/null; jq -n --arg r "$want" '{response: $r, choices: [{message: {content: $r}}]}' }   # Ollama's shape and MLX's
    _at_plan "$say" 2>/dev/null; exp=$REPLY
    unfunction curl
  fi
  t=$EPOCHREALTIME
  _at_plan "$say" 2>/dev/null; got=$REPLY runs=$_at_runs heard=$_at_heard
  ms+=($(( (EPOCHREALTIME - t) * 1000 ))); ms[-1]=${ms[-1]%%.*}
  if [[ -z $want ]]; then v=label
  elif [[ $want != none && -z $exp ]]; then v=bad-case; (( ++bad ))
  elif [[ $got == "$exp" ]]; then v=right; (( ++right ))
  elif [[ -z $got ]]; then v=declined; (( ++declined ))
  elif (( runs )); then v=wrong-ran; (( ++ran ))           # did the wrong thing by itself
  else v=wrong-waited; (( ++waited )); fi                   # the wrong line waited for Enter
  (( ++n ))
  jq -c --arg got "$got" --arg exp "$exp" --arg heard "$heard" --arg v "$v" '. + {got: $got, exp: $exp, heard: $heard, verdict: $v}' <<< $c
  HOME=$realhome; cd $root
done < $file

ms=(${(on)ms})
jq -nc --arg m "$model" --argjson n $n --argjson r $right --argjson d $declined --argjson w $waited --argjson x $ran --argjson b $bad \
  --argjson ms "${ms[(( (n + 1) / 2 ))]:-0}" \
  '{summary: true, model: $m, n: $n, right: $r, declined: $d, "wrong-waited": $w, "wrong-ran": $x, "bad-case": $b, median_ms: $ms}'
