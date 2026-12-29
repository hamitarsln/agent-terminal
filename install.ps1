# Installs agent-terminal on Windows from the latest release:
#   irm https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.ps1 | iex
# Puts the program in %LOCALAPPDATA%\agent-terminal, adds that folder to your PATH and says the line for your profile.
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
"Add this line to your PowerShell profile (notepad `$PROFILE), then open a new terminal:"
"(Windows PowerShell 5.1 runs a profile only after: Set-ExecutionPolicy -Scope CurrentUser RemoteSigned)"
"  agent-terminal init powershell | Out-String | Invoke-Expression"
if (-not (Get-Command ollama -ErrorAction Ignore)) { "It needs Ollama: https://ollama.com/download" }
"Then its model, 444 MB: ollama pull hamitarsln/agent-terminal:0.8b"
