#!/usr/bin/env bash
# Prepares a Mac for "סוכני העל" before the workshop (SPEC 5.23, decision 76): Claude Code for
# the Terminal, Node.js, the GitHub CLI and the video editor's tools, each from its official
# source, into the user's own folders, with no password. No git on a Mac (it opens a 1GB download
# from Apple). Lives in the public repository super-agents-setup and needs no access to the
# private one, and no GitHub account. Claude runs it step by step, following README.md there.
# At its end it writes ~/.tzevet-hasochnim/extras.json: the agents install runs only after it.
#
# Usage: bash prep.sh --step <step> [--yes] [--repo <owner/repo>] [--video-from <folder>] [--video-declined]   (bash 3.2)
#   plan     installs nothing. "MISSING: <parts>" or "MISSING: none", and when something is
#            missing, the question between "---- השאלה ----" and "---- סוף השאלה ----".
#   core     with --yes: what is missing of Claude Code, Node and the GitHub CLI. "CORE: ready"
#   video    with --yes: the video tools, in this process (minutes). "VIDEO: ready" or "VIDEO: missing"
#            --video-from <folder>: from the backup USB stick instead of the internet (5.23, 6)
#   finish   writes the state file and prints the summary line between "---- שורת הסיכום ----"
#            and "---- סוף שורת הסיכום ----". --repo <owner>/super-agents adds the access check.
#            --video-declined: the participant said no to the video tools alone, on the install
#            or update route (SPEC 5.25, PR31): the reason is "declined", and the agents go on
#   state   the check before the agents: "PREP: ready", "PREP: ready-without-video" or "PREP: missing (<why>)"
# Exit codes: 0 done, 1 failed (a line starting with ✗), 2 --yes missing, 5 a prep runs in another window.

# -E: the ERR trap also runs for a command that fails inside a function of parts.sh.
set -Eeuo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
step_name="plan"; repo=""; video_from=""; yes=no; video_declined=no
while [ $# -gt 0 ]; do
  case "$1" in
    --step) step_name="${2:-}"; shift 2 ;;
    --repo) repo="${2:-}"; shift 2 ;;
    --video-from) video_from="${2:-}"; shift 2 ;;
    --video-declined) video_declined=yes; shift ;;
    --yes) yes=yes; shift ;;
    *) echo "✗ לא מכיר את האפשרות $1"; exit 1 ;;
  esac
done

# Claude Code, Node and the install record: one source with install.sh (SPEC 5.23, 4).
. "$here/parts.sh"

prep_version="1.0.0"
lock_file="$kit_home/prep.lock"
video_state="$kit_home/video-install.json"
video_tool="$here/video-tools.mjs"
setup_script="$here/setup.sh"
trap 'exit_lock; echo; echo "✗ ההכנה נעצרה בגלל תקלה (שורה $LINENO). מה שכבר הותקן נרשם, והרצה חוזרת ממשיכה ממה שחסר."' ERR

# The parts, in the order they install, with the download size of each (the numbers of install.sh).
parts="claude node gh video"
core="claude node gh"
part_name() {
  case "$1" in
    claude) echo "Claude Code ל-Terminal" ;;
    node) echo "Node.js" ;;
    gh) echo "הכלי של GitHub" ;;
    video) echo "כלי הווידאו (yt-dlp, FFmpeg, HyperFrames ודפדפן לרינדור)" ;;
  esac
}
part_short() {
  case "$1" in claude) echo "Claude Code" ;; node) echo "Node" ;; gh) echo "הכלי של GitHub" ;; video) echo "וידאו" ;; esac
}
part_mb() {
  case "$1" in claude) echo 200 ;; node) echo 50 ;; gh) echo 15 ;; video) echo 400 ;; esac
}

run_setup() { bash "$setup_script" --step "$@" 2>/dev/null || true; }

find_gh_tool() {
  local r
  r="$(run_setup check)"
  case "$r" in "GH: missing"*|"") return 1 ;; "GH: "*) printf '%s' "${r#GH: }"; return 0 ;; esac
  return 1
}

video_ready() {
  local nb
  nb="$(find_node)"
  [ -n "$nb" ] && [ -f "$video_tool" ] || return 1
  "$nb" "$video_tool" --check 2>/dev/null | grep -q 'video: ready'
}

# 1 when the part is on this Mac now, 0 when not.
present() {
  case "$1" in
    claude) find_claude && echo 1 || echo 0 ;;
    node) [ -n "$(find_node)" ] && echo 1 || echo 0 ;;
    gh) find_gh_tool >/dev/null && echo 1 || echo 0 ;;
    video) video_ready && echo 1 || echo 0 ;;
  esac
}

# One prep at a time (PR10). The lock holds the process id and its start time: a lock whose
# process is gone, or whose id now belongs to another process, is stale. Where ps cannot tell
# the start time (Git Bash, in the tests), "-" and the process id alone.
start_stamp() {
  local s
  s="$(ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' | sed 's/^ //; s/ $//' || true)"
  printf '%s' "${s:--}"
}
other_prep() {
  local other stamp
  [ -f "$lock_file" ] || return 1
  other="$(cut -d' ' -f1 "$lock_file" 2>/dev/null || true)"
  stamp="$(cut -d' ' -f2- "$lock_file" 2>/dev/null || true)"
  case "$other" in ''|*[!0-9]*) return 1 ;; esac
  [ "$other" != "$$" ] || return 1
  kill -0 "$other" 2>/dev/null || return 1
  [ "$stamp" = "-" ] || [ "$(start_stamp "$other")" = "$stamp" ]
}
# An installer that a cut-off run started may still work after its shell was ended (the tool's
# time ran out): the Claude Code installer.
orphan_installer() {
  command -v pgrep >/dev/null 2>&1 || return 1
  pgrep -f 'claude\.ai/install\.sh' >/dev/null 2>&1
}
# core and video wait for a run that is still going (a re-run after the tool's time ran out,
# README "צעדים ארוכים"), up to 10 minutes, and then go on from what it left. The lock is
# created only if it is not there (noclobber), so two windows cannot both take it.
enter_lock() {
  local waited=0 wait="${SUPER_AGENTS_PREP_WAIT_SECONDS:-600}"
  mkdir -p "$kit_home"
  while :; do
    if ! other_prep && ! orphan_installer; then
      rm -f "$lock_file"
      if (set -C; echo "$$ $(start_stamp $$)" > "$lock_file") 2>/dev/null; then return 0; fi
    fi
    [ "$waited" -lt "$wait" ] || break
    sleep 5; waited=$((waited + 5))
  done
  echo "PREP: running"
  exit 5
}
exit_lock() {
  # Only the script itself: an ERR trap in a $(...) of it has the same $$.
  [ "${BASH_SUBSHELL:-0}" = 0 ] || return 0
  if [ "$(cut -d' ' -f1 "$lock_file" 2>/dev/null || true)" = "$$" ]; then rm -f "$lock_file"; fi
  return 0
}

need_yes() {
  if [ "$yes" != yes ]; then
    echo 'ההכנה לא התחילה, כי המשתתף עוד לא אישר. מציגים לו את השאלה של plan, ואם הוא כותב "כן", מריצים שוב עם --yes.'
    exit 2
  fi
}

json_str() { printf '"%s"' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }

case "$step_name" in
  plan)
    check_macos
    if other_prep; then echo "PREP: running"; exit 5; fi
    missing=""; mb=0; names=""; count=0
    for k in $parts; do
      if [ "$(present "$k")" = 0 ]; then
        missing="${missing:+$missing,}$k"
        mb=$((mb + $(part_mb "$k")))
        count=$((count + 1))
      fi
    done
    if [ -z "$missing" ]; then echo "MISSING: none"; exit 0; fi
    echo "MISSING: $missing"
    i=0
    for k in $(echo "$missing" | tr ',' ' '); do
      i=$((i + 1))
      n="$(part_name "$k")"
      if [ "$i" -eq 1 ]; then names="$n"
      elif [ "$i" -lt "$count" ]; then names="$names, $n"
      else case "$n" in [A-Za-z]*) names="$names ו-$n" ;; *) names="$names ו$n" ;; esac
      fi
    done
    # The big case (with the video tools) is the usual one: a few minutes on fast internet (8.12).
    if [ "$mb" -le 100 ]; then time_text="בערך 2–5 דקות"; elif [ "$mb" -le 350 ]; then time_text="בערך 5–10 דקות"; else time_text="בדרך כלל כמה דקות, ועד 20 באינטרנט איטי"; fi
    echo "---- השאלה ----"
    echo "כדי להכין את המחשב לסדנה אני מתקין: $names, בערך ${mb}MB, הכול מהאתרים הרשמיים, אצלך במשתמש ובלי הרשאות מנהל. זה לוקח $time_text. להתחיל? כתוב כן."
    echo "---- סוף השאלה ----"
    ;;

  core)
    need_yes
    check_macos
    enter_lock
    claude_before=yes
    find_claude || claude_before=none
    step "Claude Code ל-Terminal"
    if [ "$claude_before" = yes ]; then done_ "קיים"; else install_claude_cli; done_ "הותקן"; fi
    save_before "$claude_before"
    save_record

    step "Node.js"
    node_bin="$(find_node)"
    if [ -n "$node_bin" ]; then done_ "קיים: $node_bin"; else install_node; done_ "הותקן: $node_bin"; fi
    node_on_path
    save_record

    step "הכלי של GitHub"
    if gh_path="$(find_gh_tool)"; then
      done_ "קיים: $gh_path"
    else
      r="$(run_setup install-gh)"
      case "$r" in
        "GH: "*) add_installed gh; done_ "הותקן: ${r#GH: }" ;;
        *) echo "$r"; exit 1 ;;
      esac
    fi
    save_record
    exit_lock
    echo
    echo "CORE: ready"
    ;;

  video)
    need_yes
    check_macos
    enter_lock
    node_bin="$(find_node)"
    [ -n "$node_bin" ] || stop_install "כלי הווידאו צריכים את Node.js, והוא עוד לא מותקן. מריצים קודם את core."
    step "כלי הווידאו (החלק הגדול: כמה דקות, ולא צריך לעשות כלום)"
    set -- "$video_tool" --state "$video_state" --from-prep
    [ -n "$video_from" ] && set -- "$@" --from "$video_from"
    out="$("$node_bin" "$@" 2>&1 || true)"
    exit_lock
    case "$out" in
      *"video: installed"*|*"video: kept"*)
        case "$out" in *"video: installed"*) add_installed video-tools; save_record ;; esac
        done_ "מוכנים"; echo; echo "VIDEO: ready" ;;
      *"video: running"*) echo "VIDEO: running" ;;
      *) add_installed video-tools; save_record; echo "$out"; echo "VIDEO: missing"; exit 1 ;;
    esac
    ;;

  finish)
    check_macos
    # A core or video run still going in another window would leave a half-done picture.
    if other_prep; then echo "PREP: running"; exit 5; fi
    if [ -n "$repo" ] && ! printf '%s' "$repo" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then stop_install "שם המאגר צריך להיות בצורה ארגון/מאגר."; fi
    p_claude="$(present claude)"; p_node="$(present node)"; p_gh="$(present gh)"; p_video="$(present video)"
    if [ "$p_claude$p_node$p_gh" != 111 ]; then status=incomplete
    elif [ "$p_video" = 0 ]; then status=ready-without-video
    else status=ready; fi

    # Why each part is missing (5.23, 3.1): disk, network, failed, or declined (5.25). For the
    # video tools, from their own state file; "blocked" (antivirus) cannot be told apart from
    # "failed" yet. A "no" (--video-declined, PR31) is kept in that file too, for a later finish.
    video_why=failed
    if [ "$p_video" = 0 ] && [ "$video_declined" = yes ]; then
      video_why=declined
      node_bin="$(find_node)"
      if [ -n "$node_bin" ] && [ -f "$video_tool" ]; then "$node_bin" "$video_tool" --declined --state "$video_state" >/dev/null 2>&1 || true; fi
    elif [ "$p_video" = 0 ] && [ -f "$video_state" ]; then
      if grep -q '"reason": "declined"' "$video_state"; then video_why=declined
      elif grep -q '"reason": "network"' "$video_state"; then video_why=network
      elif grep -q 'מקום בדיסק' "$video_state"; then video_why=disk
      elif grep -q 'לא התקדמה' "$video_state"; then video_why=network; fi
    fi
    why_word() { case "$1" in disk) echo "מקום בדיסק" ;; network) echo "האינטרנט נתקע" ;; declined) echo "בחרת לא להתקין" ;; *) echo "נכשל" ;; esac; }

    gh_user=""; access=""
    if [ "$p_gh" = 1 ]; then
      s="$(run_setup status)"
      case "$s" in
        "LOGGED-IN: "*)
          gh_user="${s#LOGGED-IN: }"
          if [ -n "$repo" ]; then
            case "$(run_setup access "$repo")" in "ACCESS: ok"*) access=yes ;; *) access=no ;; esac
          fi ;;
      esac
    fi

    missing_words=""; parts_json=""
    for k in $parts; do
      eval "p=\$p_$k"
      if [ "$p" = 1 ]; then
        part="{ \"status\": \"installed\" }"
      else
        why=failed; [ "$k" = video ] && why="$video_why"
        part="{ \"status\": \"missing\", \"reason\": \"$why\" }"
        w="$(part_short "$k")"
        [ "$k" = video ] && w="$w ($(why_word "$why"))"
        missing_words="${missing_words:+$missing_words, }$w"
      fi
      parts_json="${parts_json:+$parts_json, }\"$k\": $part"
    done

    mkdir -p "$kit_home"
    {
      echo "{"
      echo "  \"status\": \"$status\","
      echo "  \"version\": \"$prep_version\","
      echo "  \"finishedAt\": \"$(date '+%Y-%m-%d %H:%M')\","
      echo "  \"os\": $(json_str "macOS $macos $(uname -m)"),"
      echo "  \"parts\": { $parts_json },"
      echo "  \"github\": { \"user\": $(json_str "$gh_user"), \"repo\": $(json_str "$repo"), \"access\": $(json_str "$access") },"
      echo "  \"localTranscription\": \"not-asked\""
      echo "}"
    } > "$extras_file"

    if [ -n "$missing_words" ]; then ready_text="חסר: $missing_words"; else ready_text="מוכן ✓"; fi
    if [ -z "$gh_user" ]; then gh_text="GitHub: לא מחובר"
    elif [ "$access" = yes ]; then gh_text="GitHub: $gh_user (יש גישה)"
    elif [ "$access" = no ]; then gh_text="GitHub: $gh_user (עוד אין גישה)"
    else gh_text="GitHub: $gh_user"; fi
    if [ "$p_video" = 1 ]; then video_text="וידאו: מוכן"; else video_text="וידאו: חסר"; fi
    echo "---- שורת הסיכום ----"
    echo "סוכני העל · תוספות $prep_version · $ready_text · macOS $macos · $gh_text · $video_text · $(date '+%d.%m.%Y %H:%M')"
    echo "---- סוף שורת הסיכום ----"
    ;;

  state)
    if other_prep; then echo "PREP: running"; exit 0; fi
    # Against this kit's own version: an extras.json of an older version runs the kit again, and
    # it adds only what is new (PR29).
    st="$(extras_check "$prep_version")"
    case "$st" in
      ready|ready-without-video) echo "PREP: $st" ;;
      gone:*) echo "PREP: missing (${st#gone:})" ;;
      *) echo "PREP: missing ($st)" ;;
    esac
    ;;

  *) stop_install "צעד לא מוכר: $step_name. הצעדים: plan, core, video, finish, state." ;;
esac
exit 0
