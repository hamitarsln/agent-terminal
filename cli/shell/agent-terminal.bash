# Agent terminal for bash 4 or later:  eval "$(agent-terminal init bash)"
# A line that starts with the prefix is a sentence for agent-terminal, never parsed by the shell. A line it builds
# that runs by itself is put on the prompt and entered, so it runs here as your own command would (cd included);
# a line that waits is put on the prompt for you to Enter or drop.
if (( BASH_VERSINFO[0] < 4 )); then
  echo "agent terminal: bash $BASH_VERSION is too old, it needs bash 4 or later" >&2
  return 0 2>/dev/null
fi
: "${AT_PREFIX:='@PREFIX@'}"
_at_bin='@BIN@' _at_log='@LOG@' _at_rec= _at_wait= _at_ran= _at_warned=

# The prefix must be one word that this shell cannot run. Otherwise real commands would become jobs.
_at_prefix_ok() { [[ -n $1 && $1 != *[[:space:][:cntrl:]]* ]] && ! type -t -- "$1" >/dev/null 2>&1; }

# A waiting line counts only if it runs as it was offered.
_at_decide() {
  [[ -n $_at_rec && -n $_at_log ]] || { _at_rec= _at_wait=; return 0; }
  local o=dropped; [[ $1 == "$_at_wait" ]] && o=accepted
  printf '%s\n' "${_at_rec%\}},\"outcome\":\"$o\"}" >> "$_at_log" 2>/dev/null
  _at_rec= _at_wait=
}

# Enter: this, then \C-x\C-b, which is accept-line unless the line is to stay on the prompt.
_at_enter() {
  bind '"\C-x\C-b": accept-line'
  _at_decide "$READLINE_LINE"
  local p=$AT_PREFIX line="${READLINE_LINE#"${READLINE_LINE%%[![:space:]]*}"}" s
  [[ -n $p && ( $line == "$p" || ${line:0:${#p}+1} == "$p"[[:space:]] ) ]] || return 0
  if ! _at_prefix_ok "$p"; then
    [[ $_at_warned == "$p" ]] || echo "agent terminal: the prefix '$p' is a command here, so lines that start with it stay commands. Set the prefix to another word." >&2
    _at_warned=$p; return 0
  fi
  history -s -- "$READLINE_LINE"                       # history keeps what you typed
  if (( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 501 )); then
    s=${PS1@P}; printf '%s%s\n' "${s##*$'\n'}" "$READLINE_LINE"   # bash 5.1 cleared the typed line: it stays on screen
  else echo; fi
  local o; local -a out
  o=$(AT_PREFIX=$p "$_at_bin" plan --shell posix -- "${line:${#p}+1}") || { READLINE_LINE= READLINE_POINT=0; bind '"\C-x\C-b": redraw-current-line'; return 0; }
  mapfile -t out <<< "$o"                              # how it runs, the line, what use teaches if it waits
  READLINE_LINE=${out[1]} READLINE_POINT=${#out[1]}
  if [[ ${out[0]} == 0 ]]; then                        # it waits: stay on the prompt
    _at_wait=${out[1]} _at_rec=${out[2]}
    bind '"\C-x\C-b": redraw-current-line'
  else
    _at_ran=${out[1]}
  fi
}

# A line that ran by itself leaves no history entry: the sentence is there already.
_at_after() {
  [[ -n $_at_ran ]] || return 0
  [[ $(history 1) == *" $_at_ran" ]] && history -d -1 2>/dev/null
  _at_ran=
}

if [[ $- == *i* ]]; then
  for _at_m in emacs vi-insert vi-command; do
    bind -m $_at_m -x '"\C-x\C-a": _at_enter'
    bind -m $_at_m '"\C-x\C-b": accept-line'
    bind -m $_at_m '"\C-m": "\C-x\C-a\C-x\C-b"'
    bind -m $_at_m '"\C-j": "\C-x\C-a\C-x\C-b"'
  done
  unset _at_m
  PROMPT_COMMAND="_at_after${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
  _at_prefix_ok "$AT_PREFIX" || echo "agent terminal: the prefix '$AT_PREFIX' is a command here or is not one word. Set the prefix to another word." >&2
fi
