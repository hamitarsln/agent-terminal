#!/bin/sh
# Installs agent-terminal from the latest release:
#   curl -fsSL https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.sh | sh
# Puts the program in ~/.local/bin (or $AT_INSTALL) and says the one line to add to your shell.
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
case ":$PATH:" in *":$dir:"*) ;; *) echo "  $dir is not on your PATH: add it, or use the full path below" ;; esac
case "${SHELL##*/}" in
  zsh) echo "Add this line to ~/.zshrc, then open a new terminal:"; echo "  eval \"\$($dir/agent-terminal init zsh)\"" ;;
  bash) echo "Add this line to ~/.bashrc, then open a new terminal:"; echo "  eval \"\$($dir/agent-terminal init bash)\"" ;;
  *) echo "Add to your shell's startup file one of:"; echo "  eval \"\$($dir/agent-terminal init zsh)\"     (zsh)"; echo "  eval \"\$($dir/agent-terminal init bash)\"    (bash 4 or later)" ;;
esac
command -v ollama >/dev/null || echo "It needs Ollama: https://ollama.com/download"
echo "Then its model, 444 MB: ollama pull hamitarsln/agent-terminal:0.8b"
