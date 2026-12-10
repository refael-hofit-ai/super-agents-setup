# Removes from Windows only what the extras kit (prep.ps1) and the agents kit (install.ps1) added,
# by their shared record (~\.tzevet-hasochnim\install-record.txt). What the computer had before
# stays. The work folder holds the participant's own work, so it is removed only after an
# explicit "כן" (or -RemoveWorkFolder). One script for both repositories (SPEC 5.23, 4).
#
# Usage: powershell -ExecutionPolicy Bypass -File uninstall.ps1 [-List] [-Yes] [-RemoveWorkFolder]
#   -List             changes nothing: what goes and what stays, between fixed markers, and
#                     "WORKFOLDER: <path>" when there is a work folder to ask about
#   -Yes              the participant approved (when Claude runs it, nothing goes without it: exit 2)
#   -RemoveWorkFolder the work folder goes too; with no one to ask, it otherwise stays

param([switch]$RemoveWorkFolder, [switch]$List, [switch]$Yes)

$ErrorActionPreference = 'Continue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
# Same console font fix as install.ps1: Hebrew needs a TrueType font in an old console window.
try {
  Add-Type -Namespace Kit -Name ConsoleFont -MemberDefinition @'
[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
public struct Info { public uint Size; public uint Index; public short X; public short Y; public uint Family; public uint Weight;
  [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Face; }
[DllImport("kernel32.dll")] public static extern IntPtr GetStdHandle(int which);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool GetCurrentConsoleFontEx(IntPtr h, bool max, ref Info i);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool SetCurrentConsoleFontEx(IntPtr h, bool max, ref Info i);
'@
  $out = [Kit.ConsoleFont]::GetStdHandle(-11)
  $font = New-Object Kit.ConsoleFont+Info
  $font.Size = [Runtime.InteropServices.Marshal]::SizeOf($font)
  if ([Kit.ConsoleFont]::GetCurrentConsoleFontEx($out, $false, [ref]$font) -and -not ($font.Family -band 4)) {
    $font.Face = 'Courier New'; $font.Family = 54; $font.X = 0; $font.Y = 16; $font.Weight = 400
    [void][Kit.ConsoleFont]::SetCurrentConsoleFontEx($out, $false, [ref]$font)
  }
} catch {}

$KitHome = Join-Path $env:USERPROFILE '.tzevet-hasochnim'
$RecordFile = Join-Path $KitHome 'install-record.txt'

if (-not (Test-Path -LiteralPath $RecordFile)) {
  # Nothing of the kit left (a second removal, UN-02): not an error.
  if (-not (Test-Path -LiteralPath $KitHome)) {
    Write-Host 'לא מצאתי רישום התקנה, וגם לא את התיקייה של סוכני העל. במחשב הזה לא נשאר שום דבר שלהם, ואין מה להסיר.'
    exit 0
  }
  Write-Host "לא מצאתי רישום התקנה ב-$RecordFile, ולכן אין לי דרך לדעת מה הותקן. לא הסרתי כלום."
  exit 1
}

$installed = @(); $workFolder = $null
foreach ($line in Get-Content -LiteralPath $RecordFile -Encoding UTF8) {
  if ($line -match '^installed=(.+)$') { $installed += $Matches[1] }
  elseif ($line -match '^workfolder=(.+)$') { $workFolder = $Matches[1] }
}
function Has($what) { return $installed -contains $what }
function Done($text) { Write-Host "✓ $text" }
$askWork = (Has 'workfolder') -and $workFolder -and (Test-Path -LiteralPath $workFolder)

# What stays, always the same (the end of every removal, and -List).
function Write-Stays {
  Write-Host '---- נשאר ----'
  Write-Host '- האפליקציה של Claude, וההתחברות אליה'
  Write-Host '- ההתחברות ל-GitHub ול-Google בדפדפן'
  Write-Host '- כל מה שהיה במחשב לפני ההכנה'
  Write-Host '---- סוף ----'
}

if ($List) {
  Write-Host '---- יוסר ----'
  if ((Has 'plugin') -or (Has 'marketplace')) { Write-Host '- סוכני העל מ-Claude' }
  if (Has 'claude-cli') { Write-Host '- Claude Code לחלון הפקודות' }
  if ((Has 'git') -or (Has 'portable-git')) { Write-Host '- Git for Windows' }
  if (Has 'node') { Write-Host '- Node.js' }
  if (Has 'gh') { Write-Host '- הכלי של GitHub, וההתחברות שלו לחשבון' }
  if ((Has 'video-tools') -or (Test-Path -LiteralPath (Join-Path $KitHome 'video'))) { Write-Host '- כלי הווידאו' }
  if ((Has 'path:node') -or (Has 'env:CLAUDE_CODE_GIT_BASH_PATH')) { Write-Host '- ההגדרות שההכנה הוסיפה למחשב' }
  Write-Host '- התיקייה .tzevet-hasochnim'
  Write-Host '---- סוף ----'
  Write-Stays
  if ($askWork) { Write-Host "WORKFOLDER: $workFolder" }
  exit 0
}
# When Claude runs it, the participant approves in the chat first (README, part C).
if (-not $Yes -and [Console]::IsInputRedirected) {
  Write-Host 'ההסרה לא התחילה, כי המשתתף עוד לא אישר. מציגים לו את הרשימה של -List, ואם הוא כותב "כן", מריצים שוב עם -Yes.'
  exit 2
}

# Claude Code for the command window: on the PATH, or where its installer puts it, like Find-Claude
# in parts.ps1 (a window opened before the install has no PATH to it). "✓" only when it worked
# (Maya, UN-03): before, the kit stayed in Claude, with English errors and a "✓" all the same.
$claudeCmd = (Get-Command claude -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
if (-not $claudeCmd) {
  $own = Join-Path $env:USERPROFILE '.local\bin\claude.exe'
  if (Test-Path -LiteralPath $own) { $claudeCmd = $own }
}
$claudeFail = '! לא הצלחתי להסיר את סוכני העל מ-Claude. אם הם עדיין מופיעים ב-Claude, מצלמים את המסך ושולחים למנחים.'
function Invoke-Claude([string[]]$ClaudeArgs) {
  if (-not $claudeCmd) { return $false }
  & $claudeCmd @ClaudeArgs 2>&1 | Out-Null
  return ($LASTEXITCODE -eq 0)
}
if (Has 'plugin') {
  if (Invoke-Claude @('plugin', 'uninstall', 'super-agents@super-agents')) { Done 'הערכה הוסרה מ-Claude' } else { Write-Host $claudeFail }
}
if (Has 'marketplace') {
  if (Invoke-Claude @('plugin', 'marketplace', 'remove', 'super-agents')) { Done 'מקור הערכה הוסר' } elseif (-not (Has 'plugin')) { Write-Host $claudeFail }
}

if (Has 'path:node') {
  $nodeDir = Join-Path $KitHome 'node'
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  [Environment]::SetEnvironmentVariable('Path', (($userPath -split ';') | Where-Object { $_ -and $_ -ne $nodeDir }) -join ';', 'User')
  Done 'Node.js הוסר מה-PATH'
}
if (Has 'env:CLAUDE_CODE_GIT_BASH_PATH') {
  [Environment]::SetEnvironmentVariable('CLAUDE_CODE_GIT_BASH_PATH', $null, 'User')
  Done 'ההגדרה של Git for Windows הוסרה'
}
if (Has 'git') {
  & winget uninstall --id Git.Git -e --scope user --silent 2>&1 | Out-Host
  Done 'Git for Windows הוסר (הוא הותקן על ידי ההתקנה)'
}
if (Has 'portable-git') { Done 'Git הנייד יוסר יחד עם התיקייה של הערכה' }
# Last use of "claude" is above (the plugin); the command-window Claude Code goes only if the install added it.
if (Has 'claude-cli') {
  Remove-Item -Recurse -Force -ErrorAction SilentlyContinue -LiteralPath (Join-Path $env:USERPROFILE '.local\bin\claude.exe'), (Join-Path $env:USERPROFILE '.local\share\claude')
  Done 'Claude Code לחלון הפקודות הוסר (הוא הותקן על ידי ההתקנה). האפליקציה של Claude נשארת'
}

if ((Has 'workfolder') -and $workFolder -and (Test-Path -LiteralPath $workFolder)) {
  $remove = $RemoveWorkFolder
  # With no one at the keyboard (Claude runs it), no question: the folder stays unless -RemoveWorkFolder.
  if (-not $remove -and -not [Console]::IsInputRedirected) {
    Write-Host ''
    Write-Host "תיקיית העבודה $workFolder"
    Write-Host 'יש בה את בסיס הידע, הפרויקטים והגרסאות. אחרי מחיקה אין דרך להחזיר אותם.'
    $remove = (Read-Host 'למחוק אותה? כתבו כן כדי למחוק, וכל דבר אחר כדי להשאיר') -eq 'כן'
  }
  if ($remove) {
    # A file open in another program would leave part of it, with an English error: "✓" only when it is gone.
    Remove-Item -Recurse -Force -LiteralPath $workFolder -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $workFolder) { Write-Host "! חלק מתיקיית העבודה $workFolder לא נמחק, כי קובץ בה פתוח בתוכנה אחרת. סוגרים את התוכנה, ומוחקים את התיקייה ביד." }
    else { Done 'תיקיית העבודה נמחקה' }
  } else { Write-Host '· תיקיית העבודה נשארה' }
} elseif ($workFolder) {
  Write-Host '· תיקיית העבודה הייתה קיימת לפני ההתקנה, ולכן היא נשארה'
}

# The browser HyperFrames renders with lives in its own cache: removed only when the kit
# downloaded it (tools.json, "browserOwned"), never one that was there before.
# No video tools (a "no" to them, or a failed download) means no file: nothing to do, and no
# error on the screen (Maya, UN-04). -ErrorAction Stop sends any other failure to the catch.
$toolsFile = Join-Path $KitHome 'video\tools.json'
if (Test-Path -LiteralPath $toolsFile) {
  try {
    $tools = Get-Content -LiteralPath $toolsFile -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    $chromeCache = Join-Path $env:USERPROFILE '.cache\hyperframes\chrome'
    if ($tools.browserOwned -and $tools.browser -and $tools.browser.StartsWith($chromeCache) -and (Test-Path -LiteralPath $chromeCache)) {
      Remove-Item -Recurse -Force -LiteralPath $chromeCache -ErrorAction SilentlyContinue
      if (-not (Test-Path -LiteralPath $chromeCache)) { Done 'הדפדפן של עורך הווידאו נמחק' }
    }
  } catch { }
}

# The GitHub CLI that the prep installed (SPEC 5.23) keeps its login outside the kit folder:
# log out before the CLI goes. A GitHub CLI that was on the computer before stays logged in.
# Only when there is a login to remove (UN-01): "auth token" looks only at what is saved here, with
# no network, and its output (the token) goes nowhere.
if (Has 'gh') {
  $gh = Get-ChildItem -LiteralPath (Join-Path $KitHome 'gh') -Recurse -Filter gh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($gh) {
    & cmd.exe /d /c "`"$($gh.FullName)`" auth token --hostname github.com >NUL 2>&1 <NUL"
    if ($LASTEXITCODE -eq 0) {
      & cmd.exe /d /c "`"$($gh.FullName)`" auth logout --hostname github.com <NUL" 2>&1 | Out-Null
      if ($LASTEXITCODE -eq 0) { Done 'ההתחברות ל-GitHub נמחקה מהמחשב' }
      else { Write-Host '! לא הצלחתי למחוק את ההתחברות ל-GitHub. אם היא קיימת, מוחקים אותה באתר של GitHub: Settings, ואז Applications.' }
    }
  }
}

# A program that still runs from the kit folder (a GitHub login that waits, a video download)
# would keep its files open: it stops first.
Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($KitHome, [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -ErrorAction SilentlyContinue

# Node, Git, the GitHub CLI, the video tools, the copied marketplace, the state and the record.
Remove-Item -Recurse -Force -LiteralPath $KitHome -ErrorAction SilentlyContinue
if (Test-Path -LiteralPath $KitHome) { Write-Host "! חלק מהתיקייה $KitHome לא נמחק, כי תוכנה עדיין משתמשת בו. מפעילים מחדש את המחשב, וכותבים שוב ל-Claude `"תסיר את סוכני העל`"." }
else { Done "התיקייה $KitHome נמחקה" }
Write-Host ''
Write-Host 'ההסרה הסתיימה.'
Write-Stays
Write-Host 'סוגרים את Claude לגמרי ופותחים אותו מחדש.'
