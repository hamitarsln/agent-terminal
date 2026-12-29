#!/usr/bin/env bash
# The bash glue in a real terminal (tmux), with a fake model:  bash cli/tests/glue-bash.sh PROGRAM [BASH]
# Runs in a new empty folder that is also the home folder, so no settings of this machine count.
bin=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); sh=${2:-bash}
h=$(cd "$(mktemp -d)" && pwd -P); mkdir "$h/projects" "$h/notes"
printf '%s\n' "PS1='[\\W]\\$ '; HISTFILE=" "eval \"\$('$bin' init bash)\"" > "$h/.rc"
T=(tmux -L "at-glue-$$")
fail() { echo "FAIL: $*" >&2; "${T[@]}" capture-pane -p -t 0 >&2; "${T[@]}" kill-server; exit 1; }
keys() { "${T[@]}" send-keys -t 0 "$@"; sleep 1; }
"${T[@]}" new-session -d -x 120 -y 40 -c "$h" -e HOME="$h" -e AT_PREFIX=abi -e AT_LEARN=0 -e AT_STEPS=0 "$sh --rcfile '$h/.rc' -i"
sleep 2
keys "export AT_ANSWER='go | to=projects'" Enter
keys "abi go to projects" Enter
keys 'pwd > ../where; history > ../hist' Enter
[[ $(<"$h/where") == "$h/projects" ]] || fail "a line that runs by itself runs here: $(<"$h/where")"
grep -q 'abi go to projects' "$h/hist" && ! grep -q 'cd -- projects' "$h/hist" || fail "history keeps the sentence only: $(<"$h/hist")"
keys "cd ..; export AT_ANSWER='rename | what=notes | name=belgeler' AT_AUTO=go" Enter
keys "abi notes adini belgeler yap" Enter
[[ $("${T[@]}" capture-pane -p -t 0 | grep -v '^$' | tail -1) == *'$ mv -n -- notes belgeler' && -d $h/notes ]] || fail "a line that waits is on the prompt"
keys Enter
[[ -d $h/belgeler && ! -e $h/notes ]] || fail "Enter runs the waiting line"
keys "export AT_ANSWER=none" Enter
keys 'abi $(touch HACKED) "x; ls' Enter
[[ ! -e $h/HACKED ]] || fail "the shell parsed the sentence"
"${T[@]}" capture-pane -p -t 0 | grep -q 'abi: I do not know that job' || fail "a sentence that is no job says so"
"${T[@]}" kill-server
echo ok
