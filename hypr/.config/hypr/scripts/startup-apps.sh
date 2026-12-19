#!/usr/bin/env bash
# ~/.config/hypr/scripts/startup-apps.sh

set -uo pipefail

# ========================= HELPERS =================================== #

# Wait for the compositor to be ready.
for _ in $(seq 1 20); do
    hyprctl monitors >/dev/null 2>&1 && break
    sleep 0.5
done

# is_running CLASS [TITLE]
is_running() {
    local class="$1" title="${2:-}"
    hyprctl clients -j | jq -e --arg c "$class" --arg t "$title" \
        'any(.[]; .class == $c and ($t == "" or .title == $t))' >/dev/null
}

# launch CLASS TITLE COMMAND...
# TITLE may be "" to ignore the title when checking if already running.
launch() {
    local class="$1" title="$2"
    shift 2
    if is_running "$class" "$title"; then
        return
    fi
    setsid -f "$@" >/dev/null 2>&1
    sleep 1
}

# ========================= LAUNCH ==================================== #

launch librewolf ""         librewolf
launch feishin   ""         feishin
launch Kitty     "Terminal" kitty --class Kitty     --instance Kitty     --title Terminal
launch btop      ""         kitty --class btop      --instance btop      --title btop -e btop
launch vesktop   ""         vesktop
launch steam     ""         steam
