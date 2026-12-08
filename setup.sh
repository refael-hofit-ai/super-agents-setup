#!/usr/bin/env bash
# Prepares a Mac for "סוכני העל": the GitHub CLI and a GitHub login.
# Lives in the public setup repository; Claude runs it step by step, following README.md there.
# Installs nothing without --step install-gh, needs no administrator password, and never sees a
# password: the login happens in the participant's browser with a one-time code.
#
# Usage: bash setup.sh --step <step> [<owner/repo>]     (bash 3.2, as on every Mac)
#   check        GH: <path>  |  GH: missing
#   install-gh   the portable GitHub CLI from the official cli/cli release, into ~/.tzevet-hasochnim/gh
#                GH: <path>  |  a line starting with ✗
#   status       LOGGED-IN: <user>  |  NOT-LOGGED-IN
#   login        starts "gh auth login --web" in the background and returns at once:
#                CODE: <code> and URL: https://github.com/login/device
#   access       ACCESS: ok  |  NO-ACCESS: <user>
set -u

step=""
repo=""
while [ $# -gt 0 ]; do
  case "$1" in
    --step) step="${2:-}"; shift; [ $# -gt 0 ] && shift ;;
    --step=*) step="${1#--step=}"; shift ;;
    *) if [ -z "$step" ]; then step="$1"; else repo="$1"; fi; shift ;;
  esac
done
[ -n "$step" ] || step="check"

kit_home="$HOME/.tzevet-hasochnim"
gh_home="$kit_home/gh"
device_url="https://github.com/login/device"

fail() { echo "✗ $1"; exit 1; }

find_gh() {
  if command -v gh >/dev/null 2>&1; then command -v gh; return; fi
  for p in "$gh_home/bin/gh" /opt/homebrew/bin/gh /usr/local/bin/gh; do
    if [ -x "$p" ]; then echo "$p"; return; fi
  done
  if [ -d "$gh_home" ]; then find "$gh_home" -type f -path '*/bin/gh' -perm -u+x 2>/dev/null | head -n 1; fi
}

need_gh() {
  gh="$(find_gh)"
  [ -n "$gh" ] || fail "הכלי של GitHub לא מותקן עדיין. קודם מתקינים אותו (install-gh)."
}

gh_user() { "$gh" api user --jq .login 2>/dev/null | tr -d '[:space:]'; }

case "$step" in
  check)
    gh="$(find_gh)"
    if [ -n "$gh" ]; then echo "GH: $gh"; else echo "GH: missing"; fi
    ;;

  install-gh)
    # The latest version from the redirect of the release page, not the API: the API allows
    # 60 requests an hour per network, and a whole workshop shares one network.
    final="$(curl -fsSL -o /dev/null -w '%{url_effective}' https://github.com/cli/cli/releases/latest)" \
      || fail "לא הצלחתי להגיע לאתר של GitHub. בודקים שיש אינטרנט, ומנסים שוב."
    tag="${final##*/}"
    printf '%s' "$tag" | grep -Eq '^v[0-9]+\.[0-9]+\.[0-9]+$' || fail "לא הצלחתי לזהות את הגרסה האחרונה של הכלי של GitHub ($tag)."
    version="${tag#v}"
    if [ "$(uname -m)" = "arm64" ]; then arch=arm64; else arch=amd64; fi
    name="gh_${version}_macOS_${arch}.zip"
    base="https://github.com/cli/cli/releases/download/$tag"
    tmp="$(mktemp -d)"
    trap 'rm -rf "$tmp"' EXIT
    curl -fsSL -o "$tmp/$name" "$base/$name" && curl -fsSL -o "$tmp/checksums.txt" "$base/gh_${version}_checksums.txt" \
      || fail "ההורדה של הכלי של GitHub לא הצליחה. בודקים שיש אינטרנט, ומנסים שוב."
    expected="$(awk -v n="$name" '$2 == n { print $1 }' "$tmp/checksums.txt")"
    actual="$(shasum -a 256 "$tmp/$name" | awk '{ print $1 }')"
    [ -n "$expected" ] && [ "$expected" = "$actual" ] || fail "הקובץ של הכלי של GitHub לא עבר את בדיקת התקינות, ולכן לא הותקן."
    rm -rf "$gh_home"
    mkdir -p "$gh_home"
    unzip -q "$tmp/$name" -d "$gh_home" || fail "לא הצלחתי לפתוח את הקובץ של הכלי של GitHub."
    gh="$(find "$gh_home" -type f -path '*/bin/gh' | head -n 1)"
    [ -n "$gh" ] || fail "הכלי של GitHub ירד, אבל הקובץ שלו לא נמצא."
    chmod +x "$gh"
    "$gh" --version >/dev/null 2>&1 || fail "הכלי של GitHub הותקן, אבל לא נפתח."
    echo "GH: $gh"
    ;;

  status)
    need_gh
    if "$gh" auth status --hostname github.com >/dev/null 2>&1; then
      u="$(gh_user)"
      if [ -n "$u" ]; then echo "LOGGED-IN: $u"; else echo "NOT-LOGGED-IN"; fi
    else
      echo "NOT-LOGGED-IN"
    fi
    ;;

  login)
    need_gh
    mkdir -p "$kit_home"
    # A login started earlier and never finished would wait forever: stop it.
    pkill -f "$gh auth login" >/dev/null 2>&1 || true
    log="$kit_home/gh-login.txt"
    rm -f "$log"
    # stdin from /dev/null, so gh runs without questions: it prints the code and waits for the browser.
    nohup "$gh" auth login --hostname github.com --git-protocol https --web --skip-ssh-key </dev/null >"$log" 2>&1 &
    code=""
    i=0
    while [ $i -lt 60 ] && [ -z "$code" ]; do
      sleep 0.5
      # "First copy your one-time code: XXXX-XXXX", or "One-time code (XXXX-XXXX) copied to clipboard".
      code="$(grep -Ei 'one-time code' "$log" 2>/dev/null | grep -Eo '[A-Z0-9]{4}-[A-Z0-9]{4}' | head -n 1)"
      i=$((i + 1))
    done
    [ -n "$code" ] || fail "לא הצלחתי להתחיל את ההתחברות ל-GitHub. בודקים שיש אינטרנט, ומנסים שוב."
    echo "CODE: $code"
    echo "URL: $device_url"
    [ -n "${SETUP_NO_BROWSER:-}" ] || open "$device_url" >/dev/null 2>&1 || true
    ;;

  access)
    printf '%s' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || fail "חסר שם המאגר, בצורה ארגון/מאגר."
    need_gh
    if "$gh" repo view "$repo" --json name >/dev/null 2>&1; then
      echo "ACCESS: ok"
    else
      u="$(gh_user)"
      echo "NO-ACCESS: ${u:-לא מחובר}"
    fi
    ;;

  *) fail "צעד לא מוכר: $step. הצעדים: check, install-gh, status, login, access." ;;
esac
exit 0
