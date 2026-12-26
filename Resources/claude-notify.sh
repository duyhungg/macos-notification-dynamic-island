#!/bin/sh
# Claude Code hook: shows on the notch when Claude finishes or needs an answer.
# Reads the hook's JSON from stdin. Never blocks or changes what Claude does.
app=$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd) || exit 0
pgrep -xq DynamicNotiApp || exit 0

input=$(cat)
field() { printf '%s' "$input" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
encode() { printf '%s' "$1" | /usr/bin/perl -pe 's/([^A-Za-z0-9._~-])/sprintf("%%%02X", ord($1))/ge'; }

case "$(field hook_event_name)" in
Stop)
    # Background work will wake Claude up again, so it is not finished yet
    tasks=$(field background_tasks)
    [ "${tasks:-0}" = 0 ] || exit 0
    title="Claude đã xong"; icon=checkmark.circle.fill; color=30D158; seconds=5 ;;
StopFailure)
    title="Claude dừng vì lỗi"; icon=exclamationmark.triangle.fill; color=FF453A; seconds=8 ;;
Notification)
    title="Claude cần bạn trả lời"; icon=questionmark.bubble.fill; color=FF9F0A; seconds=10 ;;
*) exit 0 ;;
esac

project=$(basename "${CLAUDE_PROJECT_DIR:-$(field cwd)}")
url="notchspace://notify?title=$(encode "$title")&subtitle=$(encode "$project")&icon=$icon&color=$color&duration=$seconds"
[ -n "$__CFBundleIdentifier" ] && url="$url&app=$(encode "$__CFBundleIdentifier")"
/usr/bin/open -g -a "$app" "$url" >/dev/null 2>&1
exit 0
