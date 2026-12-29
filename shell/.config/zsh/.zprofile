# QT Theme
export QT_QPA_PLATFORMTHEME="qt6ct"

# Homelabbing/Script Tokens
[[ -f "$HOME/Documents/pass/twitch_stream" ]] && export TWITCH_TOKEN="$(cat "$HOME/Documents/pass/twitch_stream")"
[[ -f "$HOME/Documents/pass/twitch_tui" ]] && export TWT_TOKEN="$(cat "$HOME/Documents/pass/twitch_tui")"
[[ -f "$HOME/Documents/pass/ntfy_scripts" ]] && export NTFY_TOKEN="$(cat "$HOME/Documents/pass/ntfy_scripts")"

# Start Hyprland
if [[ "$(tty)" = /dev/tty1 ]];then
    pgrep hyprland || start-hyprland
fi
