#!/usr/bin/env bash
# Removes from a Mac only what the extras kit (prep.sh) and the agents kit (install.sh) added, by
# their shared record (~/.tzevet-hasochnim/install-record.txt). What the Mac had before stays.
# The work folder holds the participant's own work, so it is removed only after an explicit
# "כן" (or --remove-work-folder). One script for both repositories (SPEC 5.23, 4).
#
# Usage: bash uninstall.sh [--list] [--yes] [--remove-work-folder]
#   --list                changes nothing: what goes and what stays, between fixed markers, and
#                         "WORKFOLDER: <path>" when there is a work folder to ask about
#   --yes                 the participant approved (when Claude runs it, nothing goes without it: exit 2)
#   --remove-work-folder  the work folder goes too; with no one to ask, it otherwise stays

kit_home="$HOME/.tzevet-hasochnim"
record="$kit_home/install-record.txt"
remove_work=no; list=no; yes=no
for a in "$@"; do
  case "$a" in
    --remove-work-folder) remove_work=yes ;;
    --list) list=yes ;;
    --yes) yes=yes ;;
  esac
done

if [ ! -f "$record" ]; then
  # Nothing of the kit left (a second removal, UN-02): not an error.
  if [ ! -e "$kit_home" ]; then
    echo "לא מצאתי רישום התקנה, וגם לא את התיקייה של סוכני העל. במחשב הזה לא נשאר שום דבר שלהם, ואין מה להסיר."
    exit 0
  fi
  echo "לא מצאתי רישום התקנה ב-$record, ולכן אין לי דרך לדעת מה הותקן. לא הסרתי כלום."
  exit 1
fi
has() { grep -qx "installed=$1" "$record"; }
work_folder="$(grep '^workfolder=' "$record" | head -1 | cut -d= -f2-)"
ask_work=no
has workfolder && [ -n "$work_folder" ] && [ -d "$work_folder" ] && ask_work=yes

# What stays, always the same (the end of every removal, and --list).
stays() {
  echo "---- נשאר ----"
  echo "- האפליקציה של Claude, וההתחברות אליה"
  echo "- ההתחברות ל-GitHub ול-Google בדפדפן"
  echo "- כל מה שהיה במחשב לפני ההכנה"
  echo "---- סוף ----"
}

if [ "$list" = yes ]; then
  echo "---- יוסר ----"
  if has plugin || has marketplace; then echo "- סוכני העל מ-Claude"; fi
  if has claude-cli; then echo "- Claude Code ל-Terminal"; fi
  if has node; then echo "- Node.js"; fi
  if has gh; then echo "- הכלי של GitHub, וההתחברות שלו לחשבון"; fi
  if has video-tools || [ -d "$kit_home/video" ]; then echo "- כלי הווידאו"; fi
  if has "path:node"; then echo "- ההגדרות שההכנה הוסיפה למחשב"; fi
  echo "- התיקייה .tzevet-hasochnim"
  echo "---- סוף ----"
  stays
  [ "$ask_work" = no ] || echo "WORKFOLDER: $work_folder"
  exit 0
fi
# When Claude runs it, the participant approves in the chat first (README, part C).
if [ "$yes" != yes ] && [ ! -t 0 ]; then
  echo 'ההסרה לא התחילה, כי המשתתף עוד לא אישר. מציגים לו את הרשימה של --list, ואם הוא כותב "כן", מריצים שוב עם --yes.'
  exit 2
fi

# Claude Code for the Terminal: on the PATH, or where its installer puts it, like find_claude in
# parts.sh (a Terminal opened before the install has no PATH to it). "✓" only when it worked
# (Maya, UN-03): before, the kit stayed in Claude and the line still said it was removed.
claude_bin="$(command -v claude 2>/dev/null || true)"
if [ -z "$claude_bin" ] && [ -x "$HOME/.local/bin/claude" ]; then claude_bin="$HOME/.local/bin/claude"; fi
claude_fail="! לא הצלחתי להסיר את סוכני העל מ-Claude. אם הם עדיין מופיעים ב-Claude, מצלמים את המסך ושולחים למנחים."
if has plugin; then
  if [ -n "$claude_bin" ] && "$claude_bin" plugin uninstall super-agents@super-agents </dev/null >/dev/null 2>&1; then echo "✓ הערכה הוסרה מ-Claude"; else echo "$claude_fail"; fi
fi
if has marketplace; then
  if [ -n "$claude_bin" ] && "$claude_bin" plugin marketplace remove super-agents </dev/null >/dev/null 2>&1; then echo "✓ מקור הערכה הוסר"; elif ! has plugin; then echo "$claude_fail"; fi
fi
# Last use of "claude" is above; the Terminal Claude Code goes only if the install added it.
if has claude-cli; then rm -rf "$HOME/.local/bin/claude" "$HOME/.local/share/claude"; echo "✓ Claude Code ל-Terminal הוסר (הוא הותקן על ידי ההתקנה). האפליקציה של Claude נשארת"; fi
if has "path:node"; then
  profile="$HOME/.zprofile"
  tmp="$(mktemp)"
  grep -v -e '# tzevet-hasochnim: Node.js' -e '.tzevet-hasochnim/node/bin' "$profile" > "$tmp" && cat "$tmp" > "$profile"
  rm -f "$tmp"
  echo "✓ Node.js הוסר מה-PATH"
fi

if [ "$ask_work" = yes ]; then
  # With no one at the keyboard (Claude runs it), no question: the folder stays unless --remove-work-folder.
  if [ "$remove_work" != yes ] && [ -t 0 ]; then
    echo
    echo "תיקיית העבודה $work_folder"
    echo "יש בה את בסיס הידע, הפרויקטים והגרסאות. אחרי מחיקה אין דרך להחזיר אותם."
    printf 'למחוק אותה? כתבו כן כדי למחוק, וכל דבר אחר כדי להשאיר: '
    read -r answer
    [ "$answer" = "כן" ] && remove_work=yes
  fi
  # "✓" only when it is gone; an error of rm (in English) stays off the screen (Maya, UN-04).
  if [ "$remove_work" = yes ]; then
    rm -rf "$work_folder" 2>/dev/null || true
    if [ -e "$work_folder" ]; then echo "! חלק מתיקיית העבודה $work_folder לא נמחק, כי קובץ בה פתוח בתוכנה אחרת. סוגרים את התוכנה, ומוחקים את התיקייה ביד."
    else echo "✓ תיקיית העבודה נמחקה"; fi
  else echo "· תיקיית העבודה נשארה"; fi
elif [ -n "$work_folder" ]; then
  echo "· תיקיית העבודה הייתה קיימת לפני ההתקנה, ולכן היא נשארה"
fi

# The browser HyperFrames renders with lives in its own cache: removed only when the kit
# downloaded it (tools.json, "browserOwned"), never one that was there before.
tools_json="$kit_home/video/tools.json"
chrome_cache="$HOME/.cache/hyperframes/chrome"
if [ -f "$tools_json" ] && grep -q '"browserOwned": true' "$tools_json" \
  && grep -q "\"browser\": \"$chrome_cache" "$tools_json" && [ -d "$chrome_cache" ]; then
  rm -rf "$chrome_cache"
  echo "✓ הדפדפן של עורך הווידאו נמחק"
fi

# The GitHub CLI that the prep installed (SPEC 5.23) keeps its login outside the kit folder:
# log out before the CLI goes. A GitHub CLI that was on the Mac before stays logged in.
if has gh; then
  gh_bin="$(find "$kit_home/gh" -type f -path '*/bin/gh' 2>/dev/null | head -n 1)"
  # Only when there is a login to remove (UN-01): "auth token" looks only at what is saved here,
  # with no network, and its output (the token) goes nowhere.
  if [ -n "$gh_bin" ] && "$gh_bin" auth token --hostname github.com </dev/null >/dev/null 2>&1; then
    if "$gh_bin" auth logout --hostname github.com </dev/null >/dev/null 2>&1; then
      echo "✓ ההתחברות ל-GitHub נמחקה מהמחשב"
    else
      echo "! לא הצלחתי למחוק את ההתחברות ל-GitHub. אם היא קיימת, מוחקים אותה באתר של GitHub: Settings, ואז Applications."
    fi
  fi
fi

# A program that still runs from the kit folder (a GitHub login that waits, a video download)
# would go on writing there: it stops first.
pkill -f "$kit_home/" >/dev/null 2>&1 || true

rm -rf "$kit_home"
if [ -e "$kit_home" ]; then
  echo "! חלק מהתיקייה $kit_home לא נמחק. מפעילים מחדש את המחשב, וכותבים שוב ל-Claude \"תסיר את סוכני העל\"."
else
  echo "✓ התיקייה $kit_home נמחקה"
fi
echo
echo "ההסרה הסתיימה."
stays
echo "סוגרים את Claude לגמרי ופותחים אותו מחדש."
