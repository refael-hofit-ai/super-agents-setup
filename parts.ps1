# The parts every computer needs for "סוכני העל" on Windows: Claude Code for the command window,
# Git for Windows, Node.js, and the install record (SPEC 5.23, 4).
# One source, dot-sourced by two scripts: install.ps1 (the agents kit, private repository) and
# prep.ps1 (the computer prep, public repository super-agents-setup). Both builds copy this file
# as is, and tools/test-prep.mjs checks that the copies are identical.
# Everything goes into the user's own folders, without administrator rights.

$KitHome = Join-Path $env:USERPROFILE '.tzevet-hasochnim'
$RecordFile = Join-Path $KitHome 'install-record.txt'
# The state of the extras kit (SPEC 5.23, 3.1).
$ExtrasFile = Join-Path $KitHome 'extras.json'
$NodeLine = 'latest-v22.x'
# HyperFrames, of the video editor, needs Node 22.19 or later (3.12); an older Node on the
# computer stays as it is, and the kit brings its own next to it.
$MinNode = [version]'22.19.0'

function Step($text) { Write-Host ''; Write-Host "== $text" }
function Done($text) { Write-Host "   ✓ $text" }
function Stop-Install($text) { Write-Host ''; Write-Host "✗ $text"; exit 1 }

# ---------- the record ----------
# ~\.tzevet-hasochnim\install-record.txt, shared by the prep and the install: "before" is what the
# computer had before the FIRST of them ran, and "installed" only grows, so uninstall can undo
# everything. Every known line is read back, so a save by one never drops a line of the other.

$before = [ordered]@{}
$installed = New-Object System.Collections.Generic.List[string]
$workFolder = $null
$license = $null
$kitVersion = $null
$kitRepo = $null
$kitSetup = $null
if (Test-Path $RecordFile) {
  foreach ($line in Get-Content $RecordFile -Encoding UTF8) {
    if ($line -match '^before\.([^=]+)=(.*)$') { $before[$Matches[1]] = $Matches[2] }
    elseif ($line -match '^installed=(.+)$') { if (-not $installed.Contains($Matches[1])) { $installed.Add($Matches[1]) } }
    elseif ($line -match '^workfolder=(.+)$') { $workFolder = $Matches[1] }
    elseif ($line -match '^license=(.+)$') { $license = $Matches[1] }
    elseif ($line -match '^version=(.+)$') { $kitVersion = $Matches[1] }
    elseif ($line -match '^source=(.+)$') { $kitRepo = $Matches[1] }
    elseif ($line -match '^setup=(.+)$') { $kitSetup = $Matches[1] }
  }
}

function Add-Installed($what) { if (-not $installed.Contains($what)) { $installed.Add($what) } }

function Save-Record {
  New-Item -ItemType Directory -Force -Path $KitHome | Out-Null
  $lines = @("# רישום התקנה של סוכני העל. לא למחוק: לפיו ההסרה יודעת מה להסיר.", "updated=$(Get-Date -Format 'yyyy-MM-dd HH:mm')")
  foreach ($k in $before.Keys) { $lines += "before.$k=$($before[$k])" }
  foreach ($i in $installed) { $lines += "installed=$i" }
  if ($workFolder) { $lines += "workfolder=$workFolder" }
  if ($license) { $lines += "license=$license" }
  if ($kitVersion) { $lines += "version=$kitVersion" }
  if ($kitRepo) { $lines += "source=$kitRepo" }
  if ($kitSetup) { $lines += "setup=$kitSetup" }
  [IO.File]::WriteAllLines($RecordFile, $lines, (New-Object Text.UTF8Encoding($false)))
}

# What the computer had before the first run, once. $claudeBefore: 'yes' or 'none', taken before
# Claude Code was installed. The work folder is the install's own line.
function Save-Before($claudeBefore) {
  if ($before.Contains('claude')) { return }
  $before['claude'] = $(if ($claudeBefore -eq 'yes') { (& claude --version 2>$null | Out-String).Trim() } else { 'none' })
  $n = Find-Node; $before['node'] = $(if ($n) { $n } else { 'none' })
  $g = Find-GitBash; $before['gitbash'] = $(if ($g) { $g } else { 'none' })
  $before['windows'] = [Environment]::OSVersion.Version.ToString()
}

# ---------- Claude Code for the command window ----------

function Find-Claude {
  $cmd = Get-Command claude -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  # Installed a moment ago: a window opened before that does not have it on its PATH yet.
  $own = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
  if (Test-Path $own) { $env:Path = "$env:Path;$(Split-Path $own)"; return $own }
  return $null
}

# Someone who installed only the desktop app has no "claude" for the command window; the plugin
# is installed through it. The official installer: into the user's own folders, no administrator rights.
function Install-ClaudeCli {
  & powershell -NoProfile -ExecutionPolicy Bypass -Command 'irm https://claude.ai/install.ps1 | iex' | Out-Host
  $c = Find-Claude
  if (-not $c) { Stop-Install 'ההתקנה של Claude Code לחלון הפקודות לא הצליחה. בודקים שיש אינטרנט, ומריצים את ההתקנה שוב.' }
  Add-Installed 'claude-cli'
  return $c
}

# ---------- Git for Windows ----------

function Find-GitBash {
  $candidates = @(
    $env:CLAUDE_CODE_GIT_BASH_PATH,
    'C:\Program Files\Git\bin\bash.exe',
    (Join-Path $env:LOCALAPPDATA 'Programs\Git\bin\bash.exe'),
    (Join-Path $KitHome 'git\bin\bash.exe')
  )
  foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
  return $null
}

# Portable Git for Windows from the official release, into the user's own folder: no
# administrator rights and no winget (Windows Sandbox has none, 3.12). The download is
# accepted only with a valid signature of the Git for Windows maintainer.
function Install-PortableGit {
  $latest = Invoke-WebRequest -Uri 'https://github.com/git-for-windows/git/releases/latest' -UseBasicParsing -MaximumRedirection 5
  $tag = ($latest.BaseResponse.ResponseUri.AbsoluteUri -split '/')[-1]
  if ($tag -notmatch '^v(\d+\.\d+\.\d+)\.windows\.(\d+)$') { return $null }
  $version = if ($Matches[2] -eq '1') { $Matches[1] } else { "$($Matches[1]).$($Matches[2])" }
  $arch = if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'arm64' } else { '64-bit' }
  $name = "PortableGit-$version-$arch.7z.exe"
  $tmp = Join-Path ([IO.Path]::GetTempPath()) "kit-git-$([guid]::NewGuid().ToString('N'))"
  New-Item -ItemType Directory -Force $tmp | Out-Null
  try {
    $exe = Join-Path $tmp $name
    Invoke-WebRequest -Uri "https://github.com/git-for-windows/git/releases/download/$tag/$name" -OutFile $exe -UseBasicParsing
    $sig = Get-AuthenticodeSignature $exe
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Johannes Schindelin') { return $null }
    $dest = Join-Path $KitHome 'git'
    if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
    # A 7-Zip self-extracting archive: -o is the folder, -y answers every question.
    Start-Process -FilePath $exe -ArgumentList @("-o`"$dest`"", '-y') -Wait -WindowStyle Hidden
  } finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
  $bash = Join-Path $KitHome 'git\bin\bash.exe'
  if (Test-Path $bash) { return $bash }
  return $null
}

# winget first, then the portable Git from the same official source. Returns bash.exe.
function Install-Git {
  $bash = $null
  $winget = Get-Command winget -ErrorAction SilentlyContinue
  if ($winget) {
    & winget install --id Git.Git -e --scope user --silent --accept-package-agreements --accept-source-agreements | Out-Host
    $bash = Find-GitBash
    if ($bash) { Add-Installed 'git' }
  }
  if (-not $bash) {
    # No winget, or it failed.
    try { $bash = Install-PortableGit } catch { $bash = $null }
    if ($bash) { Add-Installed 'portable-git' }
  }
  if (-not $bash) { Stop-Install 'ההתקנה של Git for Windows לא הצליחה. בודקים שיש אינטרנט, ומריצים את ההתקנה שוב. אם זה חוזר, מתקינים אותו מתיקיית הגיבוי.' }
  return $bash
}

# Claude Code looks in Program Files by default; tell it where a per-user copy is.
function Set-GitBashPath($bash) {
  if ($bash -ne 'C:\Program Files\Git\bin\bash.exe' -and -not $env:CLAUDE_CODE_GIT_BASH_PATH) {
    [Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $bash, 'User')
    $env:CLAUDE_CODE_GIT_BASH_PATH = $bash
    Add-Installed 'env:CLAUDE_CODE_GIT_BASH_PATH'
  }
}

# ---------- Node.js ----------

function Find-Node {
  $cmd = Get-Command node -ErrorAction SilentlyContinue
  if ($cmd) {
    $v = "$(& $cmd.Source --version 2>$null)".Trim().TrimStart('v')
    try { if ([version]$v -ge $MinNode) { return $cmd.Source } } catch {}
  }
  $own = Join-Path $KitHome 'node\node.exe'
  if (Test-Path $own) { return $own }
  return $null
}

# The official zip of the tested line, checked against the release's SHASUMS256. Returns node.exe.
function Install-Node {
  $arch = $(if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' })
  $base = "https://nodejs.org/dist/$NodeLine"
  $sums = (Invoke-WebRequest -UseBasicParsing "$base/SHASUMS256.txt").Content -split "`n"
  $entry = $sums | Where-Object { $_ -match "\s(node-v[\d.]+-win-$arch\.zip)$" } | Select-Object -First 1
  if (-not $entry) { Stop-Install 'לא מצאתי את Node.js להורדה. בודקים את החיבור לאינטרנט ומריצים שוב.' }
  $hash, $file = ($entry.Trim() -split '\s+')
  $tmp = Join-Path $KitHome 'download'
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $zip = Join-Path $tmp $file
  Write-Host "   מוריד $file ..."
  Invoke-WebRequest -UseBasicParsing "$base/$file" -OutFile $zip
  if ((Get-FileHash $zip -Algorithm SHA256).Hash.ToLower() -ne $hash.ToLower()) { Stop-Install 'הקובץ של Node.js שהורד פגום. מריצים את ההתקנה שוב.' }
  Expand-Archive -Path $zip -DestinationPath $tmp -Force
  $unpacked = Join-Path $tmp ($file -replace '\.zip$', '')
  $nodeHome = Join-Path $KitHome 'node'
  if (Test-Path $nodeHome) { Remove-Item -Recurse -Force $nodeHome }
  Move-Item $unpacked $nodeHome
  Remove-Item -Recurse -Force $tmp
  Add-Installed 'node'
  return (Join-Path $nodeHome 'node.exe')
}

# /בדיקה runs "node ..." in Claude's shell, so Node must be on the PATH.
function Add-NodeToPath($node) {
  if (Get-Command node -ErrorAction SilentlyContinue) { return }
  $nodeDir = Split-Path $node
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not (($userPath -split ';') -contains $nodeDir)) {
    [Environment]::SetEnvironmentVariable('Path', (($userPath, $nodeDir) | Where-Object { $_ }) -join ';', 'User')
    Add-Installed 'path:node'
  }
  $env:Path = "$env:Path;$nodeDir"
}

# ---------- the extras kit's state (SPEC 5.23, decision 76) ----------

function Find-GhBin {
  $cmd = Get-Command gh -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  # The same places as setup.ps1 looks in.
  foreach ($p in @((Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'), (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\gh.exe'))) { if ($p -and (Test-Path $p)) { return $p } }
  $found = Get-ChildItem (Join-Path $KitHome 'gh') -Recurse -Filter gh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { return $found.FullName }
  return $null
}

# The check before the agents (5.23, 3): extras.json says ready (video may be missing, 12.56),
# its version is not older than $min, and the required parts really are on the computer now.
# Returns: ready | ready-without-video | missing | old | gone:<parts>
function Get-ExtrasCheck([string]$min) {
  try { $s = Get-Content $ExtrasFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return 'missing' }
  if ("$($s.status)" -notmatch '^(ready|ready-without-video)$') { return 'missing' }
  try { if ([version]"$($s.version)" -lt [version]$min) { return 'old' } } catch { return 'old' }
  $gone = @()
  if (-not (Find-Claude)) { $gone += 'claude' }
  if (-not (Find-GitBash)) { $gone += 'git' }
  if (-not (Find-Node)) { $gone += 'node' }
  if (-not (Find-GhBin)) { $gone += 'gh' }
  if ($gone.Count) { return "gone:$($gone -join ',')" }
  return "$($s.status)"
}
