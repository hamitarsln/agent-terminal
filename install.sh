#!/bin/sh
# Installs agent-terminal from the latest release:
#   curl -fsSL https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.sh | sh
# Puts the program in ~/.local/bin (or $AT_INSTALL), loads it from your shell's startup file (not with AT_NO_RC=1)
# and fetches the model (541 MB) for the engine inside the program; a build without it uses Ollama.
set -eu
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) t=aarch64-apple-darwin ;;
  Darwin-x86_64) t=x86_64-apple-darwin ;;
  Linux-x86_64) t=x86_64-unknown-linux-musl ;;
  Linux-aarch64|Linux-arm64) t=aarch64-unknown-linux-musl ;;
  *) echo "agent-terminal: no build for $(uname -s) $(uname -m); build it with cargo: cargo install --git https://github.com/hamitarsln/agent-terminal agent-terminal" >&2; exit 1 ;;
esac
dir=${AT_INSTALL:-$HOME/.local/bin}
mkdir -p "$dir"
curl -fsSL "https://github.com/hamitarsln/agent-terminal/releases/latest/download/agent-terminal-$t.tar.gz" | tar -xzf - -C "$dir" agent-terminal
echo "agent-terminal is in $dir"
# One line in the shell's startup file, added once
add() {
  if [ -n "${AT_NO_RC:-}" ]; then echo "Add this line to $1: $2"; return; fi
  if [ -f "$1" ] && grep -q "agent-terminal init" "$1"; then echo "$1 already loads it"; return; fi
  printf '\n# Agent Terminal\n%s\n' "$2" >> "$1" && echo "Added to $1: $2"
}
case "${SHELL##*/}" in
  zsh) add "$HOME/.zshrc" "eval \"\$($dir/agent-terminal init zsh)\"" ;;
  bash) if [ "$(bash -c 'echo ${BASH_VERSINFO[0]}')" -ge 4 ]; then add "$HOME/.bashrc" "eval \"\$($dir/agent-terminal init bash)\""
        else echo "Your bash is older than 4 (macOS ships 3.2): use zsh, or a newer bash from Homebrew"; fi ;;
  *) echo "Add to your shell's startup file one of:"; echo "  eval \"\$($dir/agent-terminal init zsh)\"     (zsh)"; echo "  eval \"\$($dir/agent-terminal init bash)\"    (bash 4 or later)" ;;
esac
if "$dir/agent-terminal" fetch >/dev/null; then
  echo "Done. Open a new terminal and try: abi what's on my desktop"
elif command -v ollama >/dev/null; then
  ollama pull hamitarsln/agent-terminal:0.8b
  echo "Done. Open a new terminal and try: abi what's on my desktop"
else
  echo "It needs Ollama (https://ollama.com/download), then its model, 444 MB: ollama pull hamitarsln/agent-terminal:0.8b"
  echo "Then open a new terminal and try: abi what's on my desktop"
fi
