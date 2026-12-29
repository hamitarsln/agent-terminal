# The zsh glue with a fake model:  zsh -f cli/tests/glue.zsh target/release/agent-terminal
# Runs in a new empty folder that is also the home folder, so no settings of this machine count.
bin=${1:A}; [[ -x $bin ]] || { print -u2 "usage: zsh -f glue.zsh PROGRAM"; exit 2 }
fail() { print -u2 "FAIL: $*"; exit 1 }
# Two exports: in one, $HOME in AT_LOG would still be the real home.
export HOME=$(mktemp -d); export AT_PREFIX=abi AT_LOG=$HOME/use.jsonl; cd $HOME && mkdir projects notes && print hi > notes/todo.txt
eval "$($bin init zsh)"
for p in abi jev "??" "hey!" çay; do _at_prefix_ok "$p" || fail "good prefix refused: $p"; done
for p in "" ls cd if fail "a b" $'a\tb'; do _at_prefix_ok "$p" && fail "bad prefix passed: $p"; done
export AT_ANSWER="make-folder | in=projects | name=web sitesi | go=yes"
agent-run "projectsin icine web sitesi klasoru ac gir" && [[ $PWD == $HOME/projects/web-sitesi && -z $REPLY ]] || fail "make and go: $PWD"
cd $HOME; AT_ANSWER="rename | what=notes | name=belgeler"
agent-run "notes adini belgeler yap" 2>said; [[ $REPLY == "mv -n -- notes belgeler" && -d notes ]] || fail "rename waits: $REPLY"
[[ $(<said) == *"rename notes to belgeler? Enter does it"* ]] || fail "says: $(<said)"
_at_decide "mv -n -- notes belgeler"
AT_ANSWER="where"; [[ $(agent-run "where am i") == $PWD ]] || fail where
AT_ANSWER="none"; agent-run "hava nasil" 2>/dev/null && fail "none must be refused"
AT_ANSWER='make-folder | in=. | name=$(touch${IFS}HACKED);x | go=no'
agent-run '$(touch${IFS}HACKED);x klasoru ac'; [[ ! -e HACKED && -d '$(touch${IFS}HACKED);x' ]] || fail "a word of the sentence ran"
AT_ANSWER='make-folder | in=. | name="Fotoğraf Arşivi" | go=yes'
agent-run '"Fotoğraf Arşivi" klasörü aç'; [[ $PWD == "$HOME/Fotoğraf Arşivi" ]] || fail "a quoted name keeps its spaces: $PWD"
AT_ANSWER="back"; agent-run "geri don"; [[ $PWD == $HOME ]] || fail "back: $PWD"
AT_ANSWER="head | what=notes/todo.txt | n=5"; [[ $(agent-run "todo ilk 5 satir") == hi ]] || fail head
outcomes=(${(f)"$(grep -o '"outcome":"[a-z]*"' $AT_LOG)"})
[[ $outcomes == '"outcome":"ran" "outcome":"accepted" "outcome":"ran" "outcome":"declined" "outcome":"ran" "outcome":"ran" "outcome":"ran" "outcome":"ran"' ]] || fail "log: $outcomes"
print ok
