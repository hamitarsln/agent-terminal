# Agent terminal for zsh, for an old `source /path/to/agent-terminal/agent-terminal.zsh` line.
# The terminal is the agent-terminal program now; this loads its zsh glue, the same as
#   eval "$(agent-terminal init zsh)"
# Build the program once from this folder: cargo build --release
() {
  local here=${${(%):-%x}:A:h} bin
  for bin in $here/target/release/agent-terminal $commands[agent-terminal]; do
    [[ -x $bin ]] && { eval "$($bin init zsh)"; return }
  done
  print -u2 "agent terminal: the agent-terminal program is missing. Build it: cd ${(q-)here} && cargo build --release"
}
