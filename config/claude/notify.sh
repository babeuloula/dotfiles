#!/usr/bin/env bash
# Claude Code desktop notifications, called by the Stop and Notification hooks.
#   notify.sh done     Claude has finished (skipped while background tasks still run)
#   notify.sh waiting  Claude is waiting for you (permission, question...)
#   notify.sh focus <iTerm session id>  (macOS) brings that iTerm2 session to the front
# The hook JSON is read on stdin.

kind=${1:-done}

# Sent by "Claude Code.app" (see setup_claude_code), it shows the Claude icon
readonly MAC_NOTIFIER="$HOME/Library/Application Support/claude-notifier/Claude Code.app/Contents/MacOS/terminal-notifier"

# iterm_window_of <session id>: id of the iTerm2 window holding that session
# iterm_focus <session id>: selects its window, tab and pane, then activates iTerm2
iterm_script() {
    osascript - "$@" << 'EOF' 2> /dev/null
on run {action, sessionId}
    tell application "iTerm2"
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    if unique ID of s is sessionId then
                        if action is "window" then return id of w
                        select w
                        tell t to select
                        tell s to select
                        activate
                        return
                    end if
                end repeat
            end repeat
        end repeat
    end tell
end run
EOF
}

if [[ "${kind}" == "focus" ]]; then
    [[ -n "$2" ]] && iterm_script focus "$2"
    exit 0
fi

input=$(cat)

field() { jq -r "$1" <<< "${input}" 2> /dev/null; }

session=$(field '.session_id // "default"')
project=$(basename "$(field '.cwd // empty')")
title="Claude Code${project:+ · ${project}}"

case "${kind}" in
    done)
        # A background agent or command is still running: Claude will stop
        # again once it completes, notify only then.
        [[ "$(field '(.background_tasks // []) | length')" == "0" ]] || exit 0
        body="Terminé"
        sound="complete"
        ;;
    waiting)
        body=$(field '.message // empty')
        body=${body:-"Claude attend une réponse"}
        sound="window-question"
        ;;
    *) exit 0 ;;
esac

if [[ "$(uname -s)" == "Darwin" ]]; then
    if [[ ! -x "${MAC_NOTIFIER}" ]]; then
        osascript -e "display notification \"${body//\"/\\\"}\" with title \"${title//\"/\\\"}\"" 2> /dev/null
        exit 0
    fi

    # One notification per iTerm2 window, replaced instead of stacked per task;
    # clicking it brings back the window, tab and pane where Claude runs
    group="claude-${session}"
    click=()
    iterm_session=${ITERM_SESSION_ID#*:}
    if [[ -n "${ITERM_SESSION_ID}" && -n "${iterm_session}" ]]; then
        window=$(iterm_script window "${iterm_session}")
        group="claude-iterm-${window:-${ITERM_SESSION_ID%%t*}}"
        click=(-execute "bash ~/.claude/notify.sh focus ${iterm_session}")
    fi

    "${MAC_NOTIFIER}" -title "${title}" -message "${body}" -group "${group}" "${click[@]}" > /dev/null 2>&1
    exit 0
fi

# One notification per session, replaced instead of stacked, and grouped
# under the "Claude Code" application in GNOME (desktop-entry hint).
state_dir="${XDG_RUNTIME_DIR:-/tmp}/claude-notify"
mkdir -p "${state_dir}"
id_file="${state_dir}/${session}"
replace=()
[[ -s "${id_file}" ]] && replace=(--replace-id="$(cat "${id_file}")")

notify-send --print-id "${replace[@]}" \
    --app-name="Claude Code" \
    --icon="$HOME/.claude/icon.png" \
    --hint=string:desktop-entry:claude-code \
    --hint=string:sound-name:"${sound}" \
    "${title}" "${body}" > "${id_file}" 2> /dev/null
