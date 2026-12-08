# Prepares a Windows computer for "סוכני העל": the GitHub CLI and a GitHub login.
# Lives in the public setup repository; Claude runs it step by step, following README.md there.
# Installs nothing without -Step install-gh, needs no administrator rights, and never sees a password:
# the login happens in the participant's browser with a one-time code.
#
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Step <step> [<owner/repo>]
#   check        GH: <path>  |  GH: missing
#   install-gh   the portable GitHub CLI from the official cli/cli release, into ~\.tzevet-hasochnim\gh
#                GH: <path>  |  a line starting with ✗
#   status       LOGGED-IN: <user>  |  NOT-LOGGED-IN
#   login        starts "gh auth login --web" in the background and returns at once:
#                CODE: <code> and URL: https://github.com/login/device
#   access       ACCESS: ok  |  NO-ACCESS: <user>

param(
  [Parameter(Position = 0)][string]$Step = 'check',
  [Parameter(Position = 1)][string]$Repo = ''
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$KitHome = Join-Path $env:USERPROFILE '.tzevet-hasochnim'
$GhHome = Join-Path $KitHome 'gh'
$DeviceUrl = 'https://github.com/login/device'

function Fail($text) { Write-Output "✗ $text"; exit 1 }

function Find-Gh {
  $onPath = Get-Command gh -ErrorAction SilentlyContinue
  if ($onPath) { return $onPath.Source }
  $places = @(
    (Join-Path $GhHome 'bin\gh.exe'),
    (Join-Path $env:ProgramFiles 'GitHub CLI\gh.exe'),
    (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\gh.exe')
  )
  foreach ($p in $places) { if ($p -and (Test-Path $p)) { return $p } }
  $found = Get-ChildItem $GhHome -Recurse -Filter gh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { return $found.FullName }
  return $null
}

function Need-Gh {
  $gh = Find-Gh
  if (-not $gh) { Fail 'הכלי של GitHub לא מותקן עדיין. קודם מתקינים אותו (install-gh).' }
  return $gh
}

# Runs gh and returns its exit code, its output in $script:GhOut. In PowerShell 5.1 a native
# command that writes to stderr stops a script running with ErrorActionPreference Stop.
function Invoke-Gh($gh) {
  $old = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try { $script:GhOut = (& $gh @args 2>$null | Out-String).Trim(); $code = $LASTEXITCODE }
  finally { $ErrorActionPreference = $old }
  return $code
}

function Gh-User($gh) {
  if ((Invoke-Gh $gh api user --jq .login) -eq 0 -and $script:GhOut) { return $script:GhOut }
  return ''
}

switch ($Step) {
  'check' {
    $gh = Find-Gh
    if ($gh) { Write-Output "GH: $gh" } else { Write-Output 'GH: missing' }
  }

  'install-gh' {
    try {
      # The latest version from the redirect of the release page, not the API: the API allows
      # 60 requests an hour per network, and a whole workshop shares one network.
      $latest = Invoke-WebRequest -Uri 'https://github.com/cli/cli/releases/latest' -UseBasicParsing -MaximumRedirection 5
      $tag = ($latest.BaseResponse.ResponseUri.AbsoluteUri -split '/')[-1]
    } catch { Fail 'לא הצלחתי להגיע לאתר של GitHub. בודקים שיש אינטרנט, ומנסים שוב.' }
    if ($tag -notmatch '^v(\d+\.\d+\.\d+)$') { Fail "לא הצלחתי לזהות את הגרסה האחרונה של הכלי של GitHub ($tag)." }
    $version = $Matches[1]
    $arch = if ("$env:PROCESSOR_ARCHITEW6432$env:PROCESSOR_ARCHITECTURE" -match 'ARM64') { 'arm64' } else { 'amd64' }
    $name = "gh_${version}_windows_$arch.zip"
    $base = "https://github.com/cli/cli/releases/download/$tag"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "gh-setup-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
      $zip = Join-Path $tmp $name
      Invoke-WebRequest -Uri "$base/$name" -OutFile $zip -UseBasicParsing
      Invoke-WebRequest -Uri "$base/gh_${version}_checksums.txt" -OutFile (Join-Path $tmp 'checksums.txt') -UseBasicParsing
      $line = Get-Content (Join-Path $tmp 'checksums.txt') | Where-Object { $_ -match "\s$([regex]::Escape($name))$" } | Select-Object -First 1
      $expected = ("$line" -split '\s+')[0]
      $actual = (Get-FileHash $zip -Algorithm SHA256).Hash
      if (-not $expected -or $expected -ne $actual.ToLower()) { Fail 'הקובץ של הכלי של GitHub לא עבר את בדיקת התקינות, ולכן לא הותקן.' }
      if (Test-Path $GhHome) { Remove-Item $GhHome -Recurse -Force }
      New-Item -ItemType Directory -Force $GhHome | Out-Null
      Expand-Archive -Path $zip -DestinationPath $GhHome -Force
    } catch {
      Fail 'ההורדה של הכלי של GitHub לא הצליחה. בודקים שיש אינטרנט, ומנסים שוב.'
    } finally {
      Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    $gh = Get-ChildItem $GhHome -Recurse -Filter gh.exe -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $gh) { Fail 'הכלי של GitHub ירד, אבל הקובץ שלו לא נמצא.' }
    if ((Invoke-Gh $gh.FullName --version) -ne 0) { Fail 'הכלי של GitHub הותקן, אבל לא נפתח.' }
    Write-Output "GH: $($gh.FullName)"
  }

  'status' {
    $gh = Need-Gh
    if ((Invoke-Gh $gh auth status --hostname github.com) -eq 0) {
      $u = Gh-User $gh
      if ($u) { Write-Output "LOGGED-IN: $u" } else { Write-Output 'NOT-LOGGED-IN' }
    } else { Write-Output 'NOT-LOGGED-IN' }
  }

  'login' {
    $gh = Need-Gh
    New-Item -ItemType Directory -Force $KitHome | Out-Null
    # A login started earlier and never finished would wait forever: stop it.
    Get-Process gh -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $gh } | Stop-Process -Force -ErrorAction SilentlyContinue
    $log = Join-Path $KitHome 'gh-login.txt'
    $out = Join-Path $KitHome 'gh-login-out.txt'
    $in = Join-Path $KitHome 'gh-login-in.txt'
    foreach ($f in @($log, $out)) { Remove-Item $f -ErrorAction SilentlyContinue }
    Set-Content -Path $in -Value '' -Encoding ascii
    # stdin from a file, so gh runs without questions: it prints the code and waits for the browser.
    # Started through WMI, not Start-Process: a child of this script would inherit its output and
    # keep Claude's command waiting until the login ends (found 3.12).
    $envPrefix = if ($env:GH_CONFIG_DIR) { "set `"GH_CONFIG_DIR=$env:GH_CONFIG_DIR`"&& " } else { '' }
    $cmdLine = "cmd.exe /d /c `"$envPrefix`"$gh`" auth login --hostname github.com --git-protocol https --web --skip-ssh-key <`"$in`" 1>`"$out`" 2>`"$log`"`""
    $startup = New-CimInstance -ClassName Win32_ProcessStartup -ClientOnly -Property @{ ShowWindow = [uint16]0 }
    $started = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmdLine; CurrentDirectory = $KitHome; ProcessStartupInformation = $startup }
    if ($started.ReturnValue -ne 0) { Fail 'לא הצלחתי להתחיל את ההתחברות ל-GitHub.' }
    $code = $null
    for ($i = 0; $i -lt 60 -and -not $code; $i++) {
      Start-Sleep -Milliseconds 500
      $text = (Get-Content $log, $out -Raw -ErrorAction SilentlyContinue) -join "`n"
      # "First copy your one-time code: XXXX-XXXX", or "One-time code (XXXX-XXXX) copied to clipboard".
      if ($text -match '(?i)one-time code\D{0,4}([A-Z0-9]{4}-[A-Z0-9]{4})') { $code = $Matches[1] }
    }
    if (-not $code) { Fail 'לא הצלחתי להתחיל את ההתחברות ל-GitHub. בודקים שיש אינטרנט, ומנסים שוב.' }
    Write-Output "CODE: $code"
    Write-Output "URL: $DeviceUrl"
    if (-not $env:SETUP_NO_BROWSER) { try { Start-Process $DeviceUrl | Out-Null } catch {} }
  }

  'access' {
    if ($Repo -notmatch '^[\w.-]+/[\w.-]+$') { Fail 'חסר שם המאגר, בצורה ארגון/מאגר.' }
    $gh = Need-Gh
    if ((Invoke-Gh $gh repo view $Repo --json name) -eq 0) { Write-Output 'ACCESS: ok' }
    else {
      $u = Gh-User $gh
      if (-not $u) { $u = 'לא מחובר' }
      Write-Output "NO-ACCESS: $u"
    }
  }

  default { Fail "צעד לא מוכר: $Step. הצעדים: check, install-gh, status, login, access." }
}
exit 0
