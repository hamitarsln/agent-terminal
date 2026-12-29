# Installs agent-terminal on Windows from the latest release:
#   irm https://raw.githubusercontent.com/hamitarsln/agent-terminal/main/install.ps1 | iex
# Puts the program in %LOCALAPPDATA%\agent-terminal, adds that folder to your PATH and says the line for your profile.
$ErrorActionPreference = 'Stop'
$dir = Join-Path $env:LOCALAPPDATA 'agent-terminal'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$zip = Join-Path $env:TEMP 'agent-terminal.zip'
Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/hamitarsln/agent-terminal/releases/latest/download/agent-terminal-x86_64-pc-windows-msvc.zip' -OutFile $zip
Expand-Archive -LiteralPath $zip -DestinationPath $dir -Force
Remove-Item $zip
$path = [Environment]::GetEnvironmentVariable('Path', 'User')
if (($path -split ';') -notcontains $dir) { [Environment]::SetEnvironmentVariable('Path', "$path;$dir", 'User'); $env:Path += ";$dir" }
"agent-terminal is in $dir"
"Add this line to your PowerShell profile (notepad `$PROFILE), then open a new terminal:"
"  agent-terminal init powershell | Out-String | Invoke-Expression"
if (-not (Get-Command ollama -ErrorAction Ignore)) { "It needs Ollama: https://ollama.com/download" }
"Then its model, 444 MB: ollama pull hamitarsln/agent-terminal:0.8b"
