# ============================================================
# companion_term theme: minimal
# Dry, terse, mostly silent. Deliberately unlike glados: it uses the
# *dispatch* style (_companion_theme_phrase prints one line), has no
# arrays, and says nothing before commands except for risky ones.
# ============================================================

COMPANION_THEME_NAME="minimal"
COMPANION_PREFIX="sh"
COMPANION_COLOR_PRE="2"
COMPANION_COLOR_OK="2"
COMPANION_COLOR_ERR="31"
COMPANION_COLOR_QUOTE="2"
COMPANION_COLOR_VERBOSE="2"

# _companion_theme_phrase <kind> <name>
# Print one line, or print nothing and return 1 to pass.
_companion_theme_phrase() {
    local kind="$1" name="$2"
    local -a lines
    case "$kind" in
        pre)
            case "$name" in
                sudo) lines=("elevated.") ;;
                rm)   lines=("deleting.") ;;
                *)    return 1 ;;          # silent before everything else
            esac ;;
        post)
            case "$name" in
                rm) lines=("gone.") ;;
                *)  lines=("ok." "done." "fine.") ;;
            esac ;;
        fail)
            case "$name" in
                notfound)  lines=("not found.") ;;
                interrupt) lines=("interrupted.") ;;
                perm)      lines=("permission denied.") ;;
                kill)      lines=("killed.") ;;
                segfault)  lines=("segfault.") ;;
                *)         lines=("failed." "no.") ;;
            esac ;;
        streak)
            case "$name" in
                ok)   lines=("streak.") ;;
                fail) lines=("streak. read the error.") ;;
            esac ;;
        rare)
            lines=("still here." "uptime is a number." "nothing to report.") ;;
        danger)
            lines=("destructive command.") ;;
        msg)
            case "$name" in
                confirm_fail) lines=("blocked.") ;;
                confirm_ok)   lines=("confirmed.") ;;
                mode_set)     lines=("mode: {mode}.") ;;
                reload)       lines=("reloaded ({mode}).") ;;
                log_on)       lines=("journal on.") ;;
                log_off)      lines=("journal off.") ;;
                last_none)    lines=("nothing yet.") ;;
                help_title)   lines=("companion_term (minimal)") ;;
                # confirm_prompt: not defined -> the core's neutral default
            esac ;;
    esac
    (( ${#lines} )) || return 1
    print -r -- "${lines[$(( RANDOM % ${#lines} + 1 ))]}"
}
