# Agent terminal for zsh:  eval "$(agent-terminal init zsh)"
# A line that starts with the prefix is a sentence for agent-terminal, never parsed by the shell. The line it
# builds runs here, under your own options, so cd behaves as your cd does; a line that waits is put on the prompt.
: ${AT_PREFIX:='@PREFIX@'}
typeset -g _at_bin='@BIN@' _at_log='@LOG@' _at_rec= _at_wait= _at_warned=

# $1: the sentence. Does the job, or sets REPLY to the line that waits for Enter.
agent-run() {
  local -a out; REPLY=
  out=("${(@f)$(AT_PREFIX=$AT_PREFIX $_at_bin plan --shell posix -- "$1")}") || return 1
  case $out[1] in
    2) eval "$out[2]" ;;
    1) eval "$out[2]" >/dev/null ;;
    *) REPLY=$out[2] _at_wait=$out[2] _at_rec=$out[3] ;;
  esac
}

# A waiting line counts only if it runs as it was offered.
# Builtins only: a program started here, before zle -I, makes zle redraw the prompt one line too high.
_at_decide() {
  [[ -n $_at_rec && -n $_at_log ]] || { _at_rec= _at_wait=; return 0 }
  local o=dropped; [[ $1 == "$_at_wait" ]] && o=accepted
  print -r -- "${_at_rec%\}},\"outcome\":\"$o\"}" >> $_at_log
  _at_rec= _at_wait=
} 2>/dev/null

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
      BUFFER=$REPLY CURSOR=$#REPLY
      # The directory may have changed: let the prompt recompute, the way a cd widget does. zle -I above
      # already redraws the whole prompt below what agent-run printed; reset-prompt here would move up a line and erase it.
      for f in precmd $precmd_functions; do (( $+functions[$f] )) && $f &>/dev/null; done
      return
    fi
    if [[ $_at_warned != "$p" ]]; then    # say it once, then run the line as the command it is
      _at_warned=$p; zle -I
      print -u2 "agent terminal: the prefix '$p' is a command here, so lines that start with it stay commands. Set the prefix to another word."
    fi
  fi
  zle _at_prev_accept
}

if [[ -o zle ]]; then
  zle -l _at_prev_accept || zle -A accept-line _at_prev_accept   # keep whatever Enter did before
  zle -N accept-line _at_accept
  _at_prefix_ok "$AT_PREFIX" || print -u2 "agent terminal: the prefix '$AT_PREFIX' is a command here or is not one word. Set the prefix to another word."
fi
