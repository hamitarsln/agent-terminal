# Agent terminal for PowerShell:  agent-terminal init powershell | Out-String | Invoke-Expression
# A line that starts with the prefix is a sentence for agent-terminal, never parsed by PowerShell. A line it builds
# that runs by itself is put on the prompt and entered, so it runs here as your own command would (Set-Location
# included); a line that waits is put on the prompt for you to Enter or drop.
if (-not $env:AT_PREFIX) { $env:AT_PREFIX = '@PREFIX@' }
$global:__at = @{ bin = '@BIN@'; log = '@LOG@'; rec = $null; wait = $null; ran = $null; warned = $null }

# Trash: the Recycle Bin on Windows, the system's trash elsewhere.
function global:Move-ToRecycleBin([Parameter(Mandatory)][string]$Path) {
  $p = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
  if ($IsWindows -or $PSVersionTable.PSVersion.Major -le 5) {
    Add-Type -AssemblyName Microsoft.VisualBasic
    $how = [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
    if (Test-Path -LiteralPath $p -PathType Container) { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', $how) }
    else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', $how) }
  } elseif (Get-Command trash -CommandType Application -ErrorAction Ignore) { & trash $p }
  elseif (Get-Command gio -CommandType Application -ErrorAction Ignore) { & gio trash -- $p }
  else { Remove-Item -LiteralPath $p -Recurse -Confirm }
}

# The prefix must be one word that PowerShell cannot run. Otherwise real commands would become jobs.
function global:__at_prefix_ok([string]$p) { $p -and $p -notmatch '[\s\p{Cc}]' -and -not (Get-Command -Name $p -ErrorAction Ignore) }

# A line that ran by itself is not kept twice: the sentence is in the history already.
$__at_prev = (Get-PSReadLineOption).AddToHistoryHandler
$global:__at.prevHistory = $__at_prev
Set-PSReadLineOption -AddToHistoryHandler {
  param([string]$line)
  if ($global:__at.ran -and $line -eq $global:__at.ran) { $global:__at.ran = $null; return $false }
  $prev = $global:__at.prevHistory
  if ($prev -is [scriptblock]) { return & $prev $line } elseif ($prev) { return $prev.Invoke($line) }
  $true
}

Set-PSReadLineKeyHandler -Chord Enter -BriefDescription AgentTerminal -Description 'A line that starts with the prefix is a sentence for agent-terminal' -ScriptBlock {
  param($key, $arg)
  $R = [Microsoft.PowerShell.PSConsoleReadLine]
  $line = $null; $cursor = $null
  $R::GetBufferState([ref]$line, [ref]$cursor)
  $a = $global:__at
  if ($a.rec -and $a.log) {                       # a waiting line counts only if it runs as it was offered
    $o = if ($line -eq $a.wait) { 'accepted' } else { 'dropped' }
    try { [IO.File]::AppendAllText($a.log, $a.rec.Substring(0, $a.rec.Length - 1) + ",`"outcome`":`"$o`"}`n") } catch {}
  }
  $a.rec = $null; $a.wait = $null
  $p = $env:AT_PREFIX; $t = $line.TrimStart()
  $mine = $p -and ($t -eq $p -or ($t.Length -gt $p.Length -and $t.StartsWith($p) -and [char]::IsWhiteSpace($t[$p.Length])))
  if ($mine -and -not (__at_prefix_ok $p)) {
    if ($a.warned -ne $p) { $a.warned = $p; [Console]::Error.WriteLine("`nagent terminal: the prefix '$p' is a command here, so lines that start with it stay commands. Set the prefix to another word.") }
    $mine = $false
  }
  if (-not $mine) { $R::AcceptLine($key, $arg); return }

  $R::AddToHistory($line)                          # history keeps what you typed
  $R::SetCursorPosition($line.Length)
  [Console]::WriteLine()                           # the typed line stays on screen; anything printed goes below it
  $env:AT_SAY = $t.Substring($p.Length).Trim()
  $enc = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  # Its messages are printed here, not by it: PowerShell must know where the cursor is to draw the next prompt.
  try { $all = @(& $a.bin plan --shell powershell 2>&1) } finally { [Console]::OutputEncoding = $enc; Remove-Item Env:AT_SAY }
  $ok = $LASTEXITCODE -eq 0
  $out = @($all | Where-Object { $_ -isnot [Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
  $all | Where-Object { $_ -is [Management.Automation.ErrorRecord] } | ForEach-Object { [Console]::WriteLine("$_") }
  $ok = $ok -and $out.Count -ge 2
  if ([Console]::CursorLeft -ne 0) { [Console]::WriteLine() }
  $R::InvokePrompt($null, [Console]::CursorTop)    # a new prompt below, for the line or for nothing
  $R::Replace(0, $line.Length, $(if ($ok) { $out[1] } else { '' }))
  if (-not $ok) { return }
  if ($out[0] -eq '0') { $a.wait = $out[1]; $a.rec = if ($out.Count -ge 3) { $out[2] } else { $null }; return }   # it waits on the prompt
  $a.ran = $out[1]
  $R::AcceptLine($key, $arg)
}

if (-not (__at_prefix_ok $env:AT_PREFIX)) { [Console]::Error.WriteLine("agent terminal: the prefix '$env:AT_PREFIX' is a command here or is not one word. Set the prefix to another word.") }
