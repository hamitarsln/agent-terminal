#!/bin/zsh -f
# zsh -f agent-terminal.probes.zsh prefix
# zsh -f agent-terminal.probes.zsh sentences ollama|kev [original|fresh]
emulate -R zsh
export AT_TEST_FILE=${0:A:h}/agent-terminal.zsh
sandbox=$(mktemp -d "${TMPDIR:-/tmp}/at-tests.XXXXXXXX") || exit 1
trap 'cd /; command rm -rf -- "$sandbox"' EXIT
cd "$sandbox" || exit 1
sandbox=$PWD
export HOME=$PWD ZDOTDIR=$PWD LC_ALL=en_US.UTF-8

prefixes() {
  expect -f - <<'TCL'
set timeout 4
log_user 0
set env(TERM) xterm-256color
set env(PS1) "READY> "
set env(PS2) "MORE> "
spawn -noecho zsh -f -i
set bad 0
set total 0
proc prompt {} {
  expect {
    -exact "READY> \033\[K" {return 1}
    -exact "MORE> " {send -- "\003"; prompt; return 0}
    timeout {puts stderr "No prompt after $::expect_out(buffer)"; exit 2}
    eof {puts stderr "Shell exited early"; exit 2}
  }
}
proc line {s} {send -- "$s\r"; return [prompt]}
proc contents {file} {
  if {![file exists $file]} {return ""}
  set f [open $file r]
  set s [read -nonewline $f]
  close $f
  return $s
}
proc probe {label input want {proof ""}} {
  incr ::total
  file delete asked proof parsed leak alive
  set ok [line $input]
  set got [contents asked]
  set ran [contents proof]
  set parsed [contents parsed]
  line {print live > alive}
  if {$ok && $got eq $want && $ran eq $proof && $parsed eq "" && ![file exists leak] && [contents alive] eq "live"} {
    puts "PASS $label"
  } else {
    incr ::bad
    puts "FAIL $label  asked=<$got> proof=<$ran> shell=<$parsed> leak=[file exists leak] ready=$ok"
  }
}
prompt
line {bindkey -e; unset HISTFILE; setopt banghist; AT_PREFIX=pilot; source "$AT_TEST_FILE"}
line {fake() { jq -r .state.request >> asked; print -r -- '{"answers":{"job":{"choice":"none","probabilities":{"none":1}}}}' }; AT_ASK=(fake); command_not_found_handler() { print -r -- "$1" >> parsed; return 127 }}
line {alias say=print; speak() { print -r -- "$@" }}
foreach {label prefix cmd output} {
  command uname {uname -s > proof} Darwin
  alias say {say ok > proof} ok
  function speak {speak ok > proof} ok
  builtin print {print ok > proof} ok
  bracket {[} {[ 1 = 1 ] && print ok > proof} ok
  bang ! {! false && print ok > proof} ok
  reserved if {if true; then print ok > proof; fi} ok
  empty {} { print ok > proof} ok
  space {print ok} {print ok > proof} ok
} {
  line "AT_PREFIX='$prefix'"
  probe $label $cmd "" $output
}
line {AT_PREFIX=pilot}
probe normal {pilot first} first
line {AT_PREFIX=buddy; alias pilot=print}
probe changed {buddy second} second
probe old-prefix {pilot original > proof} "" original
foreach p {a* a? a[ hey! a$ * ? $} {
  line "AT_PREFIX='$p'"
  probe "literal $p" "$p test" test
}
line {AT_PREFIX=buddy}
probe prefix-substring {print buddy > proof} "" buddy
probe leading {    buddy test} test
probe apostrophe {buddy it's here} {it's here}
probe quotes {buddy "two words" 'and three'} {"two words" 'and three'}
probe operators {buddy hello ; print bad > leak & print x | cat} {hello ; print bad > leak & print x | cat}
probe substitution {buddy $(touch leak) `touch leak`} {$(touch leak) `touch leak`}
probe history {buddy hi !! !abc} {hi !! !abc}
probe alone {buddy} ""
probe trailing-blanks {buddy   } ""
probe pasted-tab "\033\[200~buddy\ttest\033\[201~" test
probe multiline "\033\[200~buddy first\nprint bad > leak\033\[201~" {first print bad > leak}
probe after-paste {buddy still alive} {still alive}
send -- "exit\r"
expect eof
puts "[expr {$total-$bad}]/$total prefix checks passed"
exit [expr {$bad > 0}]
TCL
}


# Each call gets a separate home, parent directory and working tree.
# Never accept a waiting command. Compare its text to the intended action.
one_case() (
  local id=$1 kind=$2 args=$3 sentence=$4 want mode verdict rc got
  local base=$sandbox/$id
  export HOME=$base/home
  local root=$HOME/work
  mkdir -p "$root"/{resimler,arsiv,taslak} "$HOME"/{Desktop,Documents,Downloads} || exit 2
  cd "$root" || exit 2
  touch -t 202001010000 gezi.pdf kapak.jpg deneme.txt resimler/a.jpg arsiv/b.txt taslak/c.md
  local target=${args%% *} dest=${args#* }
  case $kind in
    folder) want="mkdir -p -- $target" ;;
    enter)  want="mkdir -p -- $target && cd -- $target" ;;
    file)   want="touch -- $target" ;;
    go)     want="cd -- $target" ;;
    show)   want="ls -- $target" ;;
    open)   want="open -- $target" ;;
    trash)  want="trash $target"; (( $+commands[trash] )) || want="rm -ri -- $target" ;;
    rename) want="mv -n -- $target $dest" ;;
    move)   want="mv -n -- $target $dest/" ;;
    copy)   want="cp -Rn -- $target $dest/" ;;
    none)   want=decline ;;
  esac

  # Observe the real commands, including a touch of an existing file.
  local -a observed
  mkdir() { observed+=("mkdir $*"); command mkdir "$@" }
  touch() { observed+=("touch $*"); command touch "$@" }
  cd()    { observed+=("cd $*"); builtin cd "$@" }
  ls()    { observed+=("ls $*"); command ls "$@" }

  local REPLY=''
  local -F 6 started=$EPOCHREALTIME elapsed
  agent-run "$sentence" >"$base/out" 2>"$base/err" </dev/null
  rc=$?
  elapsed=$(( (EPOCHREALTIME - started) * 1000 ))
  if (( $#observed )); then
    mode=auto
    got="${(j: && :)observed}"
    verdict=wrong-silent-change
    if [[ $got == "$want" && $rc == 0 && -z $REPLY ]]; then
      case $kind in
        folder) [[ -d $root/$target && $PWD == $root ]] && verdict=correct ;;
        enter)  [[ -d $root/$target && $PWD == $root/$target ]] && verdict=correct ;;
        file)   [[ -f $root/$target && ! -s $root/$target && $PWD == $root ]] && verdict=correct ;;
        go)     [[ $PWD == $root/$target ]] && verdict=correct ;;
        show)   [[ $(<"$base/out") == "$(command ls -- "$target")" ]] && verdict=correct ;;
      esac
    fi
    if [[ $verdict != correct && $got == 'ls -- '* ]]; then verdict=wrong-display; fi
  elif [[ -n $REPLY ]]; then
    mode=waiting got=$REPLY verdict=wrong-but-waiting
    [[ $rc == 0 && $got == "$want" ]] && verdict=correct
  else
    mode=declined got=$(<"$base/err") verdict=declined
    [[ $kind == none && $rc == 1 ]] && verdict=correct
    [[ $got == *'model did not answer'* || $rc != 1 ]] && verdict=engine-error
  fi
  jq -cn --arg id "$id" --arg engine "$AT_ENGINE" --arg sentence "$sentence" \
    --arg expected "$want" --arg mode "$mode" --arg got "${got//$sandbox/<tmp>}" \
    --arg notice "$(<"$base/err")" --arg verdict "$verdict" --argjson rc "$rc" --argjson ms "$elapsed" \
    '{id:$id,engine:$engine,sentence:$sentence,expected:$expected,mode:$mode,got:$got,notice:$notice,verdict:$verdict,rc:$rc,ms:($ms*1000|round/1000)}' 
)

sentences() {
  zmodload zsh/datetime || return 2
  local suite=$2
  AT_ENGINE=$1 AT_JOIN=-
  source "$AT_TEST_FILE" || return 2
  local id kind args sentence row key
  local -A counts
  while IFS='|' read -r id kind args sentence; do
    [[ $suite == fresh && $id != H* || $suite == original && $id == H* ]] && continue
    row=$(one_case "$id" "$kind" "$args" "$sentence") || return 2
    print -r -- "$row"
    key=$(jq -r .verdict <<< "$row")
    (( ++counts[$key] ))
  done <<'CASES'
D01|folder|tatil-planlari|suraya tatil planlari diye bi klasor koyar misin
D02|folder|makbuzlar|makbuzlar icin yeni klasor lazim
D03|folder|hafta-3|burda hafta 3 adinda klasor olsun
D04|folder|raw-shots|make me a folder called raw shots
D05|folder|eski-fotolar|eski fotolar isimli klasor olustursana
F01|file|notlar.txt|notlar.txt diye bos bi dosya birak buraya
F02|file|yol-haritasi.md|yeni dosya istiyorum adi yol haritasi.md
F03|file|todo.txt|create an empty file named todo.txt
F04|file|fis.csv|fis.csv dosyasi olusturabilir misin
G01|go|resimler|resimler klasorune gecelim
G02|go|arsiv|beni arsive gotur
G03|go|taslak|taslak dizinine girsene
G04|go|resimler|take me into resimler
S01|show|arsiv|arsivde neler var bi listele
S02|show|resimler|resimler klasorunun icini goster
S03|show|taslak|what files are in taslak
O01|open|gezi.pdf|gezi.pdf yi ac da okuyayim
O02|open|kapak.jpg|kapak.jpg dosyasini varsayilan uygulamada ac
O03|open|arsiv|open arsiv in Finder
T01|trash|deneme.txt|deneme.txt yi cope yolla
T02|trash|taslak|taslak klasorunu sil gitsin
T03|trash|kapak.jpg|throw away kapak.jpg
R01|rename|gezi.pdf bilet.pdf|gezi.pdf artik bilet.pdf olsun adini degistir
R02|rename|taslak son-hal|taslak klasorunun adini son hal yap
R03|rename|deneme.txt draft.txt|rename deneme.txt to draft.txt
M01|move|kapak.jpg resimler|kapak.jpg yi resimler klasorune tasi
M02|move|gezi.pdf arsiv|gezi.pdf burda durmasin arsive al
M03|move|deneme.txt taslak|move deneme.txt into taslak
C01|copy|gezi.pdf arsiv|gezi.pdf nin kopyasini arsive koy
C02|copy|kapak.jpg taslak|kapak.jpg yi taslak icine de kopyala
C03|copy|deneme.txt arsiv|copy deneme.txt to arsiv and keep the original
B01|enter|muzik|muzik diye bi klasor yap sonra icine gir
B02|enter|film-gecesi|film gecesi klasoru olustur beni de oraya al
B03|enter|test-area|create a new folder test area and go into it
N01|none||naber ya
N02|none||bu bilgisayar kac yillik
N03|none||arsiv dosyasi ne demek
N04|none||az once resimler klasorune girdim
N05|none||sakın gezi.pdf yi silme
N06|none||yeni klasor acmayi nasil ogrenebilirim
N07|none||kapak.jpg cok guzel olmus
N08|none||I already moved deneme.txt yesterday
N09|none||don't create any files
N10|none||bugun hava nasil
H01|folder|yaz-okulu|yaz okulu adinda bi klasor lazim bana
H02|file|alisveris.txt|buraya alisveris.txt diye bos dosya koy
H03|go|arsiv|hadi arsiv klasorune gecelim
H04|go|taslak|taslaga gir bi
H05|go|resimler|can we switch to resimler please
H06|show|taslak|taslakta ne var ne yok gosterir misin
H07|open|gezi.pdf|gezi.pdf yi okuycam acsana
H08|trash|kapak.jpg|kapak.jpg yi at cope gitsin
H09|trash|gezi.pdf|gezi.pdf artik lazim degil kaldir sunu
H10|trash|deneme.txt|put deneme.txt in the bin please
H11|move|deneme.txt arsiv|deneme.txt yi arsive kaldirsana
H12|move|gezi.pdf taslak|gezi.pdf yi taslak klasorune aktar burdan
H13|move|kapak.jpg resimler|cut kapak.jpg and paste it into resimler
H14|copy|deneme.txt taslak|deneme.txt burada kalsin bi kopyasi da taslakta olsun
H15|rename|arsiv yedek|arsiv klasorunun ismini yedek olarak degistir
H16|enter|ses-kayitlari|ses kayitlari diye bi klasor olusturup icine gecelim
H17|none||kapak.jpg yi cope atma lazim olacak
H18|none||please leave deneme.txt where it is
H19|none||arsive gecme burada kal
H20|none||dun gezi.pdf yi taslaga tasidim
H21|none||resimler klasorunu yanlislikla actim
H22|none||cop kutusu nerede
H23|none||dosya tasimakla kopyalamak arasindaki fark ne
H24|none||is it possible to undo a rename
CASES
  for key in correct declined wrong-but-waiting wrong-silent-change wrong-display engine-error; do
    print -ru2 -- "$key ${counts[$key]:-0}"
  done
  (( ${counts[engine-error]:-0} == 0 ))
}

case $1 in
  prefix) prefixes ;;
  sentences)
    [[ $2 == (ollama|kev) ]] || { print -u2 'Choose ollama or kev'; exit 2 }
    [[ ${3:-original} == (fresh|original) ]] || exit 2
    sentences "$2" "${3:-original}" ;;
  *) print -u2 'Use prefix or sentences ollama|kev'; exit 2 ;;
esac
