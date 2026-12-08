# The parts every Mac needs for "סוכני העל": Claude Code for the Terminal, Node.js, and the
# install record (SPEC 5.23, 4). No git and no Apple developer tools.
# One source, sourced by two scripts: install.sh (the agents kit, private repository) and
# prep.sh (the computer prep, public repository super-agents-setup). Both builds copy this file
# as is, and tools/test-prep.mjs checks that the copies are identical.
# Everything goes into the user's own folders, with no password. bash 3.2, as on every Mac.

kit_home="$HOME/.tzevet-hasochnim"
record="$kit_home/install-record.txt"
# The state of the extras kit (SPEC 5.23, 3.1).
extras_file="$kit_home/extras.json"
node_line="latest-v22.x"

step() { echo; echo "== $1"; }
done_() { echo "   ✓ $1"; }
stop_install() { echo; echo "✗ $1"; exit 1; }

# ---------- the record ----------
# ~/.tzevet-hasochnim/install-record.txt, shared by the prep and the install: "before" is what
# the Mac had before the FIRST of them ran, and "installed" only grows, so uninstall can undo
# everything. Every known line is read back, so a save by one never drops a line of the other.
before_lines=""; installed_lines=""; work_folder=""; license=""; version=""; kit_repo=""; kit_setup=""
if [ -f "$record" ]; then
  before_lines="$(grep '^before\.' "$record" || true)"
  installed_lines="$(grep '^installed=' "$record" || true)"
  work_folder="$(grep '^workfolder=' "$record" | head -1 | cut -d= -f2- || true)"
  license="$(grep '^license=' "$record" | head -1 | cut -d= -f2- || true)"
  version="$(grep '^version=' "$record" | head -1 | cut -d= -f2- || true)"
  kit_repo="$(grep '^source=' "$record" | head -1 | cut -d= -f2- || true)"
  kit_setup="$(grep '^setup=' "$record" | head -1 | cut -d= -f2- || true)"
fi
add_installed() { printf '%s\n' "$installed_lines" | grep -qx "installed=$1" || installed_lines="$(printf '%s\ninstalled=%s' "$installed_lines" "$1" | sed '/^$/d')"; }
save_record() {
  mkdir -p "$kit_home"
  {
    echo "# רישום התקנה של סוכני העל. לא למחוק: לפיו ההסרה יודעת מה להסיר."
    echo "updated=$(date '+%Y-%m-%d %H:%M')"
    [ -n "$before_lines" ] && printf '%s\n' "$before_lines"
    [ -n "$installed_lines" ] && printf '%s\n' "$installed_lines"
    [ -n "$work_folder" ] && echo "workfolder=$work_folder"
    [ -n "$license" ] && echo "license=$license"
    [ -n "${version:-}" ] && echo "version=$version"
    [ -n "${kit_repo:-}" ] && echo "source=$kit_repo"
    [ -n "${kit_setup:-}" ] && echo "setup=$kit_setup"
    true
  } > "$record"
}

# What the Mac had before the first run, once. $1: "yes" or "none", taken before Claude Code was
# installed. The work folder is the install's own line.
save_before() {
  printf '%s\n' "$before_lines" | grep -q '^before\.claude=' && return 0
  local c
  c="$([ "$1" = yes ] && claude --version 2>/dev/null | head -1 || echo none)"
  before_lines="$(printf '%s\nbefore.claude=%s\nbefore.node=%s\nbefore.macos=%s' "$before_lines" "$c" "$(command -v node || echo none)" "$macos" | sed '/^$/d')"
}

# ---------- macOS 13 or later (H6) ----------
check_macos() {
  macos="$(sw_vers -productVersion 2>/dev/null || echo 0)"
  if [ "${macos%%.*}" -lt 13 ] 2>/dev/null; then
    # What to do instead, word for word as the participants' guide (Noa, 8.12), with "למנחים"
    # for the name the scan keeps out of public files.
    stop_install "ה-Mac הזה עם macOS $macos, וסוכני העל צריכים macOS 13 ומעלה. אפשר לבדוק אם יש עדכון: בתפריט התפוח ← System Preferences ← Software Update. אם אין גרסה חדשה יותר, מביאים לסדנה מחשב אחר או עובדים בזוג עם משתתף אחר, וכותבים למנחים מראש."
  fi
}

# ---------- Claude Code for the Terminal ----------

# Someone who installed only the desktop app has no "claude" for the Terminal; the plugin is
# installed through it.
find_claude() {
  command -v claude >/dev/null 2>&1 && return 0
  [ -x "$HOME/.local/bin/claude" ] && { export PATH="$PATH:$HOME/.local/bin"; return 0; }
  return 1
}

# The official installer: into the user's own folders, no administrator password.
install_claude_cli() {
  curl -fsSL https://claude.ai/install.sh | bash
  find_claude || stop_install "ההתקנה של Claude Code ל-Terminal לא הצליחה. בודקים שיש אינטרנט, ומריצים את ההתקנה שוב."
  add_installed claude-cli
}

# ---------- Node.js ----------

# HyperFrames, of the video editor, needs Node 22.19 or later (3.12); an older Node on the
# computer stays as it is, and the kit brings its own next to it.
node_ok() { "$1" -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>22||(a===22&&b>=19)?0:1)' 2>/dev/null; }

# Prints the Node to use, or nothing.
find_node() {
  local nb
  nb="$(command -v node || true)"
  if [ -n "$nb" ] && ! node_ok "$nb"; then nb=""; fi
  if [ -z "$nb" ] && [ -x "$kit_home/node/bin/node" ] && node_ok "$kit_home/node/bin/node"; then nb="$kit_home/node/bin/node"; fi
  printf '%s' "$nb"
}

# The official tarball of the tested line, checked against the release's SHASUMS256. Sets node_bin.
install_node() {
  local arch base entry hash file tmp
  arch="$( [ "$(uname -m)" = "arm64" ] && echo arm64 || echo x64 )"
  base="https://nodejs.org/dist/$node_line"
  entry="$(curl -fsSL "$base/SHASUMS256.txt" | grep -E " node-v[0-9.]+-darwin-$arch\.tar\.gz$" | head -1)"
  [ -n "$entry" ] || stop_install "לא מצאתי את Node.js להורדה. בודקים את החיבור לאינטרנט ומריצים שוב."
  hash="${entry%% *}"; file="${entry##* }"
  tmp="$kit_home/download"; mkdir -p "$tmp"
  echo "   מוריד $file ..."
  curl -fsSL "$base/$file" -o "$tmp/$file"
  [ "$(shasum -a 256 "$tmp/$file" | cut -d' ' -f1)" = "$hash" ] || stop_install "הקובץ של Node.js שהורד פגום. מריצים את ההתקנה שוב."
  tar -xzf "$tmp/$file" -C "$tmp"
  rm -rf "$kit_home/node"
  mv "$tmp/${file%.tar.gz}" "$kit_home/node"
  rm -rf "$tmp"
  add_installed node
  node_bin="$kit_home/node/bin/node"
}

# /בדיקה runs "node ..." in Claude's shell, so Node must be on the PATH.
node_on_path() {
  command -v node >/dev/null 2>&1 && return 0
  local profile="$HOME/.zprofile" marker="# tzevet-hasochnim: Node.js"
  if ! grep -qF "$marker" "$profile" 2>/dev/null; then
    printf '\n%s\nexport PATH="$HOME/.tzevet-hasochnim/node/bin:$PATH"\n' "$marker" >> "$profile"
    add_installed "path:node"
  fi
  export PATH="$kit_home/node/bin:$PATH"
}

# ---------- the extras kit's state (SPEC 5.23, decision 76) ----------

# The first value of a top-level string field of extras.json ("status", "version").
extras_field() {
  [ -f "$extras_file" ] || return 0
  sed -n "s/^  \"$1\"[[:space:]]*:[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$extras_file" 2>/dev/null | head -1 || true
}

# 0 when version $1 is older than $2 (dotted numbers).
version_lt() {
  awk -v a="$1" -v b="$2" 'BEGIN { na = split(a, x, "."); nb = split(b, y, "."); n = na > nb ? na : nb
    for (i = 1; i <= n; i++) { p = x[i] + 0; q = y[i] + 0; if (p < q) exit 0; if (p > q) exit 1 } exit 1 }'
}

find_gh_bin() {
  if command -v gh >/dev/null 2>&1; then command -v gh; return 0; fi
  for p in "$kit_home/gh/bin/gh" /opt/homebrew/bin/gh /usr/local/bin/gh; do [ -x "$p" ] && { printf '%s' "$p"; return 0; }; done
  [ -d "$kit_home/gh" ] && find "$kit_home/gh" -type f -path '*/bin/gh' 2>/dev/null | head -n 1
  return 0
}

# The check before the agents (5.23, 3): extras.json says ready (video may be missing, 12.56),
# its version is not older than $1, and the required parts really are on the Mac now.
# Prints: ready | ready-without-video | missing | old | gone:<parts>
extras_check() {
  local s v gone=""
  # No file yet is the usual first answer, not an error (an ERR trap would print into the answer).
  [ -f "$extras_file" ] || { printf 'missing'; return 0; }
  s="$(extras_field status)"; v="$(extras_field version)"
  case "$s" in ready|ready-without-video) ;; *) printf 'missing'; return 0 ;; esac
  if [ -z "$v" ] || version_lt "$v" "$1"; then printf 'old'; return 0; fi
  find_claude || gone="claude"
  [ -n "$(find_node)" ] || gone="${gone:+$gone,}node"
  [ -n "$(find_gh_bin)" ] || gone="${gone:+$gone,}gh"
  if [ -n "$gone" ]; then printf 'gone:%s' "$gone"; else printf '%s' "$s"; fi
}
