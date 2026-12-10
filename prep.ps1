# Prepares a Windows computer for "סוכני העל" before the workshop (SPEC 5.23, decision 76):
# Claude Code for the command window, Git for Windows, Node.js, the GitHub CLI and the video
# editor's tools, each from its official source, into the user's own folders, without
# administrator rights. Lives in the public repository super-agents-setup and needs no access to
# the private one, and no GitHub account. Claude runs it step by step, following README.md there.
# At its end it writes ~\.tzevet-hasochnim\extras.json: the agents install runs only after it.
#
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File prep.ps1 <step> [-Yes] [-Repo <owner/repo>] [-VideoFrom <folder>] [-VideoDeclined]
#   plan     installs nothing. "MISSING: <parts>" or "MISSING: none", and when something is
#            missing, the question between "---- השאלה ----" and "---- סוף השאלה ----".
#   core     with -Yes: what is missing of Claude Code, Git, Node and the GitHub CLI. "CORE: ready"
#   video    with -Yes: the video tools, in this process (minutes). "VIDEO: ready" or "VIDEO: missing"
#            -VideoFrom <folder>: from the backup USB stick instead of the internet (5.23, 6)
#   finish   writes the state file and prints the summary line between "---- שורת הסיכום ----"
#            and "---- סוף שורת הסיכום ----". -Repo <owner>/super-agents adds the access check.
#            -VideoDeclined: the participant said no to the video tools alone, on the install or
#            update route (SPEC 5.25, PR31): the reason is "declined", and the agents go on
#   state    the check before the agents: "PREP: ready", "PREP: ready-without-video" or "PREP: missing (<why>)"
# Exit codes: 0 done, 1 failed (a line starting with ✗), 2 -Yes missing, 5 a prep runs in another window.

param(
  [Parameter(Position = 0)][string]$Step = 'plan',
  [string]$Repo = '',
  [string]$VideoFrom = '',
  [switch]$VideoDeclined,
  [switch]$Yes
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

# Claude Code, Git, Node and the install record: one source with install.ps1 (SPEC 5.23, 4).
. (Join-Path $PSScriptRoot 'parts.ps1')

$PrepVersion = '1.0.0'
$LockFile = Join-Path $KitHome 'prep.lock'
$VideoState = Join-Path $KitHome 'video-install.json'
$VideoTool = Join-Path $PSScriptRoot 'video-tools.mjs'
$SetupScript = Join-Path $PSScriptRoot 'setup.ps1'

# Functions are defined as the script runs: an error while parts.ps1 loads comes before Exit-Lock.
trap { if (Get-Command Exit-Lock -ErrorAction SilentlyContinue) { Exit-Lock }; Write-Host ''; Write-Host "✗ ההכנה נעצרה בגלל תקלה: $_"; Write-Host 'מה שכבר הותקן נרשם, והרצה חוזרת ממשיכה ממה שחסר.'; exit 1 }

# The parts, in the order they install, with the download size of each (the numbers of install.ps1).
$Parts = [ordered]@{
  claude = @{ Name = 'Claude Code לחלון הפקודות'; Short = 'Claude Code'; MB = 200 }
  git    = @{ Name = 'Git for Windows'; Short = 'Git'; MB = 60 }
  node   = @{ Name = 'Node.js'; Short = 'Node'; MB = 30 }
  gh     = @{ Name = 'הכלי של GitHub'; Short = 'הכלי של GitHub'; MB = 15 }
  video  = @{ Name = 'כלי הווידאו (yt-dlp, FFmpeg, HyperFrames ודפדפן לרינדור)'; Short = 'וידאו'; MB = 400 }
}
$Core = @('claude', 'git', 'node', 'gh')

function Check-Os {
  if ([Environment]::OSVersion.Version.Major -lt 10) {
    Stop-Install 'במחשב הזה מותקנת גרסה ישנה של Windows. Claude Code דורש Windows 10 או 11, ולכן סוכני העל לא יעבדו עליו.'
  }
}

function Os-Label {
  if ([Environment]::OSVersion.Version.Build -ge 22000) { return 'Windows 11' }
  return 'Windows 10'
}

# setup.ps1 (the GitHub CLI steps) in its own process: its output, trimmed.
function Invoke-Setup {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { return (& powershell -NoProfile -ExecutionPolicy Bypass -File $SetupScript @args 2>$null | Out-String).Trim() }
  finally { $ErrorActionPreference = $old }
}

function Find-GhTool {
  if ((Invoke-Setup check) -match 'GH: (.+)') { $p = $Matches[1].Trim(); if ($p -ne 'missing') { return $p } }
  return $null
}

function Test-Video($node) {
  if (-not $node -or -not (Test-Path $VideoTool)) { return $false }
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { return ((& $node $VideoTool --check 2>$null | Out-String) -match 'video: ready') }
  finally { $ErrorActionPreference = $old }
}

# What is there now, part by part: $true or $false.
function Get-Present {
  $node = Find-Node
  return [ordered]@{
    claude = [bool](Find-Claude)
    git    = [bool](Find-GitBash)
    node   = [bool]$node
    gh     = [bool](Find-GhTool)
    video  = (Test-Video $node)
  }
}

function Join-Hebrew([string[]]$items) {
  if ($items.Count -le 1) { return ($items -join '') }
  $last = $items[-1]
  $and = $(if ($last -match '^[֐-׿]') { "ו$last" } else { "ו-$last" })
  return (($items[0..($items.Count - 2)] -join ', ') + " $and")
}

# One prep at a time (PR10). The lock holds the process id and its start time: a lock whose
# process is gone, or whose id now belongs to another process, is stale.
function Get-StartStamp([int]$id) {
  try { return "$((Get-Process -Id $id -ErrorAction Stop).StartTime.ToUniversalTime().Ticks)" } catch { return '' }
}

function Test-OtherPrep {
  try { $l = Get-Content $LockFile -Raw -ErrorAction Stop } catch { return $false }
  if ($l -notmatch '^(\d+) (\d+)') { return $false }
  $other = [int]$Matches[1]; $stamp = $Matches[2]
  if ($other -eq $PID) { return $false }
  $p = Get-Process -Id $other -ErrorAction SilentlyContinue
  if (-not $p) { return $false }
  # A process of an administrator window does not show its start time to this one: alive.
  try { return ("$($p.StartTime.ToUniversalTime().Ticks)" -eq $stamp) } catch { return $true }
}

# An installer that a cut-off run started may still work after its window was ended (the tool's
# time ran out): the Claude Code installer, the Git extractor or winget.
function Test-OrphanInstaller {
  try {
    return [bool](Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
      $_.ProcessId -ne $PID -and "$($_.CommandLine)" -match 'claude\.ai/install\.ps1|PortableGit-[\d.]+-[\w-]+\.7z\.exe|winget(\.exe)?"? install --id Git\.Git'
    } | Select-Object -First 1)
  } catch { return $false }
}

# core and video wait for a run that is still going (a re-run after the tool's time ran out,
# README "צעדים ארוכים"), up to 10 minutes, and then go on from what it left. The lock is
# created only if it is not there (CreateNew), so two windows cannot both take it.
function Enter-Lock {
  New-Item -ItemType Directory -Force -Path $KitHome | Out-Null
  $wait = [int]$(if ($env:SUPER_AGENTS_PREP_WAIT_SECONDS) { $env:SUPER_AGENTS_PREP_WAIT_SECONDS } else { 600 })
  for ($i = 0; $i -le $wait; $i += 5) {
    if (-not (Test-OtherPrep) -and -not (Test-OrphanInstaller)) {
      if (Test-Path $LockFile) { Remove-Item $LockFile -Force -ErrorAction SilentlyContinue }
      try {
        $f = [IO.File]::Open($LockFile, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write)
        $bytes = [Text.Encoding]::ASCII.GetBytes("$PID $(Get-StartStamp $PID)")
        $f.Write($bytes, 0, $bytes.Length); $f.Close()
        return
      } catch [IO.IOException] { }
    }
    if ($i -lt $wait) { Start-Sleep -Seconds 5 }
  }
  Write-Output 'PREP: running'
  exit 5
}

function Exit-Lock {
  try { if ((Get-Content $LockFile -Raw -ErrorAction Stop) -match "^$PID ") { Remove-Item $LockFile -Force } } catch {}
}

function Need-Yes {
  if (-not $Yes) {
    Write-Output 'ההכנה לא התחילה, כי המשתתף עוד לא אישר. מציגים לו את השאלה של plan, ואם הוא כותב "כן", מריצים שוב עם -Yes.'
    exit 2
  }
}

switch ($Step) {
  'plan' {
    Check-Os
    if (Test-OtherPrep) { Write-Output 'PREP: running'; exit 5 }
    $present = Get-Present
    $missing = @($Parts.Keys | Where-Object { -not $present[$_] })
    if (-not $missing.Count) { Write-Output 'MISSING: none'; break }
    Write-Output "MISSING: $($missing -join ',')"
    $mb = 0; foreach ($k in $missing) { $mb += $Parts[$k].MB }
    # The big case (with the video tools) is the usual one: a few minutes on fast internet (8.12).
    $time = $(if ($mb -le 100) { 'בערך 2–5 דקות' } elseif ($mb -le 350) { 'בערך 5–10 דקות' } else { 'בדרך כלל כמה דקות, ועד 20 באינטרנט איטי' })
    $names = Join-Hebrew @($missing | ForEach-Object { $Parts[$_].Name })
    Write-Output '---- השאלה ----'
    Write-Output "כדי להכין את המחשב לסדנה אני מתקין: $names, בערך $($mb)MB, הכול מהאתרים הרשמיים, אצלך במשתמש ובלי הרשאות מנהל. זה לוקח $time. להתחיל? כתוב כן."
    Write-Output '---- סוף השאלה ----'
  }

  'core' {
    Need-Yes
    Check-Os
    Enter-Lock
    $claude = Find-Claude
    $claudeBefore = $(if ($claude) { 'yes' } else { 'none' })
    Step 'Claude Code לחלון הפקודות'
    if ($claude) { Done 'קיים' } else { $claude = Install-ClaudeCli; Done 'הותקן' }
    Save-Before $claudeBefore
    Save-Record

    Step 'Git for Windows'
    $bash = Find-GitBash
    if ($bash) { Done "קיים: $bash" } else { $bash = Install-Git; Done "הותקן: $bash" }
    Set-GitBashPath $bash
    Save-Record

    Step 'Node.js'
    $node = Find-Node
    if ($node) { Done "קיים: $node" } else { $node = Install-Node; Done "הותקן: $node" }
    Add-NodeToPath $node
    Save-Record

    Step 'הכלי של GitHub'
    $gh = Find-GhTool
    if ($gh) { Done "קיים: $gh" } else {
      $r = Invoke-Setup install-gh
      if ($r -notmatch 'GH: (.+)') { Write-Output $r; exit 1 }
      Add-Installed 'gh'
      Done "הותקן: $($Matches[1].Trim())"
    }
    Save-Record
    Exit-Lock
    Write-Output ''
    Write-Output 'CORE: ready'
  }

  'video' {
    Need-Yes
    Check-Os
    Enter-Lock
    $node = Find-Node
    if (-not $node) { Stop-Install 'כלי הווידאו צריכים את Node.js, והוא עוד לא מותקן. מריצים קודם את core.' }
    Step 'כלי הווידאו (החלק הגדול: כמה דקות, ולא צריך לעשות כלום)'
    $toolArgs = @($VideoTool, '--state', $VideoState, '--from-prep')
    if ($VideoFrom) { $toolArgs += @('--from', $VideoFrom) }
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = (& $node @toolArgs 2>&1 | Out-String).Trim()
    $ErrorActionPreference = $old
    Exit-Lock
    if ($out -match 'video: (kept|installed)') {
      if ($Matches[1] -eq 'installed') { Add-Installed 'video-tools'; Save-Record }
      Done 'מוכנים'
      Write-Output ''
      Write-Output 'VIDEO: ready'
    } elseif ($out -match 'video: running') {
      # A download of the video tools still runs: an earlier prep, or stage 2 of install.ps1
      # (video-tools.mjs keeps one download at a time with a lock in the tools' own folder).
      Write-Output 'VIDEO: running'
    } else {
      Add-Installed 'video-tools'; Save-Record
      Write-Output $out
      Write-Output 'VIDEO: missing'
      exit 1
    }
  }

  'finish' {
    Check-Os
    # A core or video run still going in another window would leave a half-done picture.
    if (Test-OtherPrep) { Write-Output 'PREP: running'; exit 5 }
    if ($Repo -and $Repo -notmatch '^[\w.-]+/[\w.-]+$') { Stop-Install 'שם המאגר צריך להיות בצורה ארגון/מאגר.' }
    $present = Get-Present
    $missingCore = @($Core | Where-Object { -not $present[$_] })
    $status = $(if ($missingCore.Count) { 'incomplete' } elseif (-not $present.video) { 'ready-without-video' } else { 'ready' })

    # Why each part is missing (5.23, 3.1): disk, network, failed, or declined (5.25). For the
    # video tools, from their own state file; "blocked" (antivirus) cannot be told apart from
    # "failed" yet. A "no" is kept in that file too, so a later finish still knows it.
    $videoWhy = ''
    if (-not $present.video) {
      $videoWhy = 'failed'
      if ($VideoDeclined) {
        $node = Find-Node
        if ($node -and (Test-Path $VideoTool)) {
          $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
          & $node $VideoTool --declined --state $VideoState 2>&1 | Out-Null
          $ErrorActionPreference = $old
        }
      }
      try { $vs = Get-Content $VideoState -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $vs = $null }
      if ($VideoDeclined) { $videoWhy = 'declined' }
      elseif ($vs -and "$($vs.reason)" -match '^(disk|network|failed|declined)$') { $videoWhy = "$($vs.reason)" }
      elseif ($vs -and "$($vs.message)" -match 'מקום בדיסק') { $videoWhy = 'disk' }
      elseif ($vs -and "$($vs.message)" -match 'לא התקדמה') { $videoWhy = 'network' }
    }
    $whyWords = @{ disk = 'מקום בדיסק'; network = 'האינטרנט נתקע'; failed = 'נכשל'; declined = 'בחרת לא להתקין' }

    $ghUser = ''; $access = ''
    if ($present.gh -and (Invoke-Setup status) -match 'LOGGED-IN: (.+)') {
      $ghUser = $Matches[1].Trim()
      if ($Repo) { $access = $(if ((Invoke-Setup access $Repo) -match 'ACCESS: ok') { 'yes' } else { 'no' }) }
    }

    $partsState = [ordered]@{}
    $missingWords = @()
    foreach ($k in $Parts.Keys) {
      if ($present[$k]) { $partsState[$k] = [ordered]@{ status = 'installed' }; continue }
      $why = $(if ($k -eq 'video') { $videoWhy } else { 'failed' })
      $partsState[$k] = [ordered]@{ status = 'missing'; reason = $why }
      $w = $Parts[$k].Short
      if ($k -eq 'video') { $w = "$w ($($whyWords[$why]))" }
      $missingWords += $w
    }

    New-Item -ItemType Directory -Force -Path $KitHome | Out-Null
    $now = Get-Date
    $state = [ordered]@{
      status = $status
      version = $PrepVersion
      finishedAt = $now.ToString('yyyy-MM-dd HH:mm')
      os = "$(Os-Label) $([Environment]::OSVersion.Version)"
      parts = $partsState
      github = [ordered]@{ user = $ghUser; repo = $Repo; access = $access }
      localTranscription = 'not-asked'
    }
    [IO.File]::WriteAllText($ExtrasFile, ($state | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))

    $readyText = $(if ($missingWords.Count) { "חסר: $($missingWords -join ', ')" } else { 'מוכן ✓' })
    $ghText = $(if (-not $ghUser) { 'GitHub: לא מחובר' } elseif ($access -eq 'yes') { "GitHub: $ghUser (יש גישה)" } elseif ($access -eq 'no') { "GitHub: $ghUser (עוד אין גישה)" } else { "GitHub: $ghUser" })
    $videoText = $(if ($present.video) { 'וידאו: מוכן' } else { 'וידאו: חסר' })
    Write-Output '---- שורת הסיכום ----'
    Write-Output "סוכני העל · תוספות $PrepVersion · $readyText · $(Os-Label) · $ghText · $videoText · $($now.ToString('dd.MM.yyyy HH:mm'))"
    Write-Output '---- סוף שורת הסיכום ----'
  }

  'state' {
    if (Test-OtherPrep) { Write-Output 'PREP: running'; break }
    # Against this kit's own version: an extras.json of an older version runs the kit again, and
    # it adds only what is new (PR29).
    $st = Get-ExtrasCheck $PrepVersion
    if ($st -match '^gone:(.+)$') { Write-Output "PREP: missing ($($Matches[1]))" }
    elseif ($st -match '^ready') { Write-Output "PREP: $st" }
    else { Write-Output "PREP: missing ($st)" }
  }

  default { Stop-Install "צעד לא מוכר: $Step. הצעדים: plan, core, video, finish, state." }
}
exit 0
