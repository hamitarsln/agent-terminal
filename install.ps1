# Installs agent-terminal on Windows from the latest release:
#   irm https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.ps1 | iex
# Puts the program in %LOCALAPPDATA%\agent-terminal, adds that folder to your PATH, loads it from your PowerShell profile
# (not with $env:AT_NO_RC) and, when Ollama is there, pulls the model.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'agent-terminal'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$zip = Join-Path $env:TEMP 'agent-terminal.zip'
$base = 'https://github.com/hamitarsln/agent-terminal/releases/latest/download'
try { Invoke-WebRequest -UseBasicParsing -Uri "$base/agent-terminal-x86_64-pc-windows-msvc.zip" -OutFile $zip }
catch { Invoke-WebRequest -UseBasicParsing -Uri "$base/agent-terminal-x86_64-pc-windows-gnu.zip" -OutFile $zip }   # v0.2.0 was built with MinGW, without CI
Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
Remove-Item $zip
$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($path -split ';') -notcontains $dir) { [Environment]::SetEnvironmentVariable('Path', "$path;$dir", 'User'); $env:Path += ";$dir" }
"agent-terminal is in $dir"
$line = 'agent-terminal init powershell | Out-String | Invoke-Expression'
if ($env:AT_NO_RC) { "Add this line to your PowerShell profile (notepad `$PROFILE): $line" }
elseif ((Test-Path $PROFILE) -and (Select-String -Quiet -SimpleMatch 'agent-terminal init' -Path $PROFILE)) { "$PROFILE already loads it" }
else {
  New-Item -ItemType Directory -Force -Path (Split-Path $PROFILE) | Out-Null
  Add-Content -Path $PROFILE -Value "`n# Agent Terminal`n$line"
  "Added to ${PROFILE}: $line"
  # Windows PowerShell 5.1 runs no profile by default
  if ((Get-ExecutionPolicy) -in 'Undefined', 'Restricted') {
    try { Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force; "Profiles may now run for your user (RemoteSigned)" }
    catch { "Profiles cannot run here; ask your admin, or run: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned" }
  }
}
if (Get-Command ollama -ErrorAction Ignore) { ollama pull hamitarsln/agent-terminal:0.8b; "Done. Open a new terminal and try: abi masaustune git" }
else { "It needs Ollama (https://ollama.com/download), then its model, 444 MB: ollama pull hamitarsln/agent-terminal:0.8b"; "Then open a new terminal and try: abi masaustune git" }
