# The PowerShell glue and the commands it runs, with a fake model:  pwsh -NoProfile -File cli/tests/glue.ps1 PROGRAM
# Runs in a new empty folder that is also the home folder, so no settings of this machine count.
param([Parameter(Mandatory)][string]$Bin)
$ErrorActionPreference = 'Stop'
$Bin = (Resolve-Path $Bin).ProviderPath
function fail($m) { [Console]::Error.WriteLine("FAIL: $m"); exit 1 }
$h = Join-Path ([IO.Path]::GetTempPath()) ("at-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path "$h/projects", "$h/notes" | Out-Null
Set-Content -Path "$h/notes/todo.txt" -Value 'hi'
$env:HOME = $h; $env:USERPROFILE = $h; $env:AT_PREFIX = 'abi'; $env:AT_LEARN = '0'
Set-Location $h
& $Bin init powershell | Out-String | Invoke-Expression    # loads without an error, outside a console too
if (-not (__at_prefix_ok 'abi')) { fail 'good prefix refused' }
if (__at_prefix_ok 'ls') { fail 'a command passed as a prefix' }
if (__at_prefix_ok 'a b') { fail 'two words passed as a prefix' }

# One sentence: the line the program builds for PowerShell, run as the Enter key would run it.
function job([string]$say, [string]$answer) {
  $ErrorActionPreference = 'Continue'   # Windows PowerShell 5.1 turns a program's stderr into errors
  $env:AT_ANSWER = $answer; $env:AT_SAY = $say
  $enc = [Console]::OutputEncoding; [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
  try { $o = @(& $Bin plan --shell powershell 2>$null) } finally { [Console]::OutputEncoding = $enc }
  if ($LASTEXITCODE -ne 0) { return $null }
  Invoke-Expression $o[1]
}
job 'projectsin icine web sitesi klasoru ac gir' 'make-folder | in=projects | name=web sitesi | go=yes'
if ((Get-Location).ProviderPath -ne (Join-Path $h 'projects/web-sitesi' | Resolve-Path).ProviderPath) { fail "make and go: $(Get-Location)" }
Set-Location $h
job '"Fotoğraf Arşivi" klasörü aç' 'make-folder | in=. | name="Fotoğraf Arşivi" | go=yes'
if ((Split-Path -Leaf (Get-Location)) -ne 'Fotoğraf Arşivi') { fail "Turkish letters and spaces: $(Get-Location)" }
Set-Location $h
job "it's klasoru ac" "make-folder | in=. | name=it's | go=no"
if (-not (Test-Path -LiteralPath "$h/it's")) { fail 'an apostrophe in a name' }
job "`"x'; New-Item HACKED; '`" klasoru ac" "make-folder | in=. | name=`"x'; New-Item HACKED; '`" | go=no"
job '"$(New-Item HACKED)" klasoru ac' 'make-folder | in=. | name="$(New-Item HACKED)" | go=no'
if (Test-Path "$h/HACKED") { fail 'a word of the sentence ran' }
if (-not (Test-Path -LiteralPath "$h/x'; New-Item HACKED; '") -or -not (Test-Path -LiteralPath "$h/`$(New-Item HACKED)")) { fail 'the odd names were not made' }
$r = job 'show the first 5 lines of todo' 'head | what=notes/todo.txt | n=5'
if ("$r" -ne 'hi') { fail "head: $r" }
job 'todo dosyasini projectse tasi' 'move | what=notes/todo.txt | to=projects'
if (-not (Test-Path "$h/projects/todo.txt")) { fail 'move' }
if ($IsWindows -or $PSVersionTable.PSVersion.Major -le 5) {   # elsewhere it would fill this machine's trash
  job 'notes klasorunu sil' 'trash | what=notes'
  if (Test-Path "$h/notes") { fail 'trash' }
}
job 'projects klasorune gir' 'go | to=projects'; job 'geri don' 'back'
if ((Get-Location).ProviderPath -ne (Resolve-Path $h).ProviderPath) { fail "back: $(Get-Location)" }
if ($null -ne (job 'hava nasil' 'none')) { fail 'none must be refused' }
'ok'
