
# ============================================================
# companion_term
# A pluggable commentary "personality" for the zsh prompt.
#
# This file is the framework core: hooks, categorization, modes,
# stats, danger check, logging, notifications, the `companion`
# command and the theme loader. It contains no dialogue and no
# theme-specific identifiers. See THEMES.md for the theme contract.
# ============================================================

zmodload zsh/datetime
autoload -Uz add-zsh-hook

# Directory this file lives in (resolved through symlinks); bundled
# themes live in $_companion_root/themes.
_companion_root="${${(%):-%x}:A:h}"

# ------------------------------------------------------------
# Session state
# ------------------------------------------------------------

_companion_command_ran=0
_companion_started_at=0
_companion_last_command=""
_companion_last_category=""
_companion_last_duration=0
_companion_last_status=0
_companion_total_commands=0
_companion_total_failures=0
_companion_total_duration=0
_companion_longest_duration=0
_companion_longest_command=""
_companion_streak_ok=0
_companion_streak_fail=0
_companion_best_streak=0
_companion_session_start=$EPOCHREALTIME
typeset -gF _companion_total_duration _companion_longest_duration
typeset -gA _companion_cat_counts

# Scratch result of _companion_lookup / _companion_line / _companion_msg
# (a global, so the hot path avoids command-substitution subshells).
_companion_out=""

# ------------------------------------------------------------
# Modes and configuration
# ------------------------------------------------------------
#
#   quiet    errors only, plus an occasional remark
#   normal   original behaviour (comments before and after every command)
#   chatty   normal, with rare quotes much more often
#   verbose  chatty, plus a dim timing/exit line after every command
#
# Switch with `companion mode <name>` (remembered across sessions).
# Fine-tune in ~/.config/companion_term/config.zsh (see config.example.zsh):
#   COMPANION_MODE, COMPANION_PRE_PROB, COMPANION_POST_PROB, COMPANION_RARE_ODDS,
#   COMPANION_NOTIFY_AFTER (seconds, 0 = off), COMPANION_LOG (1 = journal commands)
#
# Failures are always commented on, whatever the mode.

_companion_modefile="${XDG_CACHE_HOME:-$HOME/.cache}/companion_term/mode"
_companion_themefile="${XDG_CACHE_HOME:-$HOME/.cache}/companion_term/theme"
_companion_conffile="${XDG_CONFIG_HOME:-$HOME/.config}/companion_term/config.zsh"
_companion_statedir="${XDG_STATE_HOME:-$HOME/.local/state}/companion_term"

_companion_pre_prob=100
_companion_post_prob=100
_companion_rare_odds=20
_companion_streaks=1
_companion_verbose=0
_companion_notify_after=0
_companion_log_enabled=0

_companion_apply_mode() {
    case "$1" in
        quiet)   _companion_pre_prob=0   _companion_post_prob=15  _companion_rare_odds=40 _companion_streaks=0 _companion_verbose=0 ;;
        normal)  _companion_pre_prob=100 _companion_post_prob=100 _companion_rare_odds=20 _companion_streaks=1 _companion_verbose=0 ;;
        chatty)  _companion_pre_prob=100 _companion_post_prob=100 _companion_rare_odds=6  _companion_streaks=1 _companion_verbose=0 ;;
        verbose) _companion_pre_prob=100 _companion_post_prob=100 _companion_rare_odds=6  _companion_streaks=1 _companion_verbose=1 ;;
        *) return 1 ;;
    esac
    COMPANION_MODE="$1"
}

# Sourced AFTER the theme, so anything set there (COMPANION_PREFIX,
# COMPANION_COLOR_*, companion_pool_* overrides) wins over the theme.
_companion_load_config() {
    local mode
    [[ -f "$_companion_conffile" ]] && source "$_companion_conffile"
    mode="${COMPANION_MODE:-normal}"
    # A mode chosen with `companion mode` wins over the config file.
    [[ -r "$_companion_modefile" ]] && mode="$(<"$_companion_modefile")"
    _companion_apply_mode "$mode" || _companion_apply_mode normal

    [[ -n "$COMPANION_PRE_PROB"  ]] && _companion_pre_prob=$COMPANION_PRE_PROB
    [[ -n "$COMPANION_POST_PROB" ]] && _companion_post_prob=$COMPANION_POST_PROB
    [[ -n "$COMPANION_RARE_ODDS" ]] && _companion_rare_odds=$COMPANION_RARE_ODDS
    _companion_notify_after="${COMPANION_NOTIFY_AFTER:-0}"
    _companion_log_enabled="${COMPANION_LOG:-0}"
    return 0
}

# ------------------------------------------------------------
# Theme loader
# ------------------------------------------------------------
#
# Resolution order (first one that exists wins; a missing or broken
# choice prints a warning and falls through to the next):
#
#   0. session choice   (set by `companion theme <x>`, this shell only)
#   1. COMPANION_THEME_FILE=/path/to/theme.zsh
#   2. COMPANION_THEME=name   (user theme dir, then bundled themes)
#   3. persisted choice from `companion theme <x>` (a name or a path)
#   4. COMPANION_DEFAULT_THEME (default: minimal)
#   5. built-in neutral fallback (no theme file at all)
#
# Search path for names: ~/.config/companion_term/themes, then
# <install dir>/themes. A user theme shadows a bundled one of the same name.

_companion_themes_user="${XDG_CONFIG_HOME:-$HOME/.config}/companion_term/themes"
_companion_themes_bundled="$_companion_root/themes"
_companion_default_theme="${COMPANION_DEFAULT_THEME:-minimal}"

_companion_theme_session=""   # set by `companion theme <x>`
_companion_theme_path=""      # file currently loaded ("" = built-in fallback)
_companion_theme_source=""    # which resolution step picked it
_companion_sel_file=""        # COMPANION_THEME_FILE as seen in config/env
_companion_sel_name=""        # COMPANION_THEME as seen in config/env

# Everything a theme may define; unset before every (re)load so nothing
# leaks from a previous theme.
_companion_theme_hooks=(
    _companion_theme_phrase
    _companion_theme_pool
    _companion_theme_confirm_token
    _companion_theme_on_load
    _companion_theme_subcommand
    _companion_theme_help
)

_companion_reset_theme() {
    local f
    for f in "${_companion_theme_hooks[@]}"; do
        (( $+functions[$f] )) && unfunction "$f"
    done
    COMPANION_THEME_NAME=""
    COMPANION_PREFIX="companion"
    COMPANION_COLOR_PRE="1;33"
    COMPANION_COLOR_OK="1;32"
    COMPANION_COLOR_ERR="1;31"
    COMPANION_COLOR_QUOTE="1;35"
    COMPANION_COLOR_VERBOSE="2"
}

# <name-or-path> -> prints the theme file path; status 1 if not found.
# Anything containing a / or ending in .zsh is treated as a path.
_companion_find_theme() {
    local t="$1" d
    if [[ "$t" == */* || "$t" == *.zsh ]]; then
        [[ -f "$t" ]] || return 1
        print -r -- "${t:A}"
        return 0
    fi
    for d in "$_companion_themes_user" "$_companion_themes_bundled"; do
        if [[ -f "$d/$t.zsh" ]]; then
            print -r -- "$d/$t.zsh"
            return 0
        fi
    done
    return 1
}

# The config file may itself set COMPANION_THEME / COMPANION_THEME_FILE, but
# it has to be sourced after the theme so its overrides win. Peek at the
# selection in a subshell first.
_companion_peek_selection() {
    {
        [[ -f "$_companion_conffile" ]] && source "$_companion_conffile"
    } >/dev/null 2>&1
    print -r -- "F:${COMPANION_THEME_FILE-}"
    print -r -- "N:${COMPANION_THEME-}"
}

_companion_load_theme() {
    local line cand how value found
    local -a cands

    _companion_sel_file="" _companion_sel_name=""
    while IFS= read -r line; do
        case "$line" in
            F:*) _companion_sel_file="${line#F:}" ;;
            N:*) _companion_sel_name="${line#N:}" ;;
        esac
    done < <(_companion_peek_selection)

    [[ -n "$_companion_theme_session" ]] && cands+=("session|$_companion_theme_session")
    [[ -n "$_companion_sel_file" ]] && cands+=("COMPANION_THEME_FILE|$_companion_sel_file")
    [[ -n "$_companion_sel_name" ]] && cands+=("COMPANION_THEME|$_companion_sel_name")
    [[ -r "$_companion_themefile" ]] && cands+=("persisted|$(<"$_companion_themefile")")
    cands+=("default|$_companion_default_theme")

    _companion_reset_theme
    _companion_theme_path=""
    _companion_theme_source="built-in"

    for cand in "${cands[@]}"; do
        how="${cand%%|*}"
        value="${cand#*|}"
        [[ -n "$value" ]] || continue
        if found="$(_companion_find_theme "$value")"; then
            source "$found"
            _companion_theme_path="$found"
            _companion_theme_source="$how"
            [[ -n "$COMPANION_THEME_NAME" ]] || COMPANION_THEME_NAME="${found:t:r}"
            break
        fi
        print -u2 "companion_term: theme '$value' ($how) not found; trying the next choice"
    done

    [[ -n "$_companion_theme_path" ]] || COMPANION_THEME_NAME="built-in"

    (( $+functions[_companion_theme_on_load] )) && _companion_theme_on_load
    return 0
}

# ------------------------------------------------------------
# Dialogue lookup
# ------------------------------------------------------------
#
# Every line the core prints comes from _companion_lookup <kind> <name>:
#
#   kind    names
#   pre     <category> | other                (before a command)
#   post    <category> | other                (after a successful command)
#   fail    generic notfound interrupt perm kill segfault
#   streak  ok fail
#   rare    any
#   danger  any
#   msg     confirm_prompt confirm_fail confirm_ok mode_set reload
#           log_on log_off last_none help_title
#
# Resolution for one (kind, name), first non-empty wins:
#   1. user override array  companion_pool_<kind>_<name>
#                           (companion_pool_<kind> when name is "any")
#   2. theme dispatch       _companion_theme_phrase <kind> <name>   (prints a line)
#   3. theme pool           _companion_theme_pool <kind> <name>     (sets reply=(...))
# Result goes to $_companion_out; status 1 if nobody had anything.

_companion_lookup() {
    local kind="$1" name="$2" line oname
    local -a pool reply

    oname="companion_pool_${kind}"
    [[ "$name" == any ]] || oname+="_${name}"
    pool=("${(@P)oname}")
    if [[ -n "${pool[1]}" ]]; then
        _companion_out="${pool[$(( RANDOM % ${#pool} + 1 ))]}"
        return 0
    fi

    if (( $+functions[_companion_theme_phrase] )); then
        line="$(_companion_theme_phrase "$kind" "$name" 2>/dev/null)"
        if [[ -n "$line" ]]; then
            _companion_out="$line"
            return 0
        fi
    fi

    if (( $+functions[_companion_theme_pool] )); then
        reply=()
        _companion_theme_pool "$kind" "$name" 2>/dev/null
        if [[ -n "${reply[1]}" ]]; then
            _companion_out="${reply[$(( RANDOM % ${#reply} + 1 ))]}"
            return 0
        fi
    fi
    return 1
}

# _companion_line <kind> <name> [fallback-name] [neutral-text]
# Lookup with a fallback name (e.g. "other" for categories, "generic" for
# failures), then a neutral core text. Neutral text may be empty, in which
# case nothing is printed. Sets $_companion_out; status 1 if it ended up empty.
_companion_line() {
    _companion_lookup "$1" "$2" && return 0
    if [[ -n "$3" ]]; then
        _companion_lookup "$1" "$3" && return 0
    fi
    _companion_out="$4"
    [[ -n "$_companion_out" ]]
}

# _companion_msg <name> <neutral-default> [token]
# Themeable one-liners. {mode} and {token} are substituted.
_companion_msg() {
    _companion_lookup msg "$1" || _companion_out="$2"
    _companion_out="${_companion_out//\{mode\}/$COMPANION_MODE}"
    _companion_out="${_companion_out//\{token\}/$3}"
}

# ------------------------------------------------------------
# Stats, journal and notification helpers
# ------------------------------------------------------------

_companion_roll() {
    (( RANDOM % 100 < ${1:-0} ))
}

_companion_fmt_secs() {
    local -F f=${1:-0}
    local -i t=$(( f ))
    if (( t < 60 )); then
        printf '%.1fs' "$f"
    elif (( t < 3600 )); then
        printf '%dm %ds' $(( t / 60 )) $(( t % 60 ))
    else
        printf '%dh %dm' $(( t / 3600 )) $(( t % 3600 / 60 ))
    fi
}

_companion_log_entry() {
    (( _companion_log_enabled )) || return
    local ts cmd="${_companion_last_command//[$'\t\n']/ }"
    strftime -s ts '%Y-%m-%dT%H:%M:%S' "$EPOCHSECONDS"
    mkdir -p -m 700 "$_companion_statedir" 2>/dev/null
    ( umask 077
      printf '%s\t%d\t%.2f\t%s\t%s\n' "$ts" "$_companion_last_status" \
          "$_companion_last_duration" "$_companion_last_category" "$cmd" \
          >> "$_companion_statedir/session.log" )
}

_companion_maybe_notify() {
    (( _companion_notify_after > 0 )) || return
    (( _companion_last_duration >= _companion_notify_after )) || return
    command -v notify-send >/dev/null 2>&1 || return
    notify-send -a "$COMPANION_PREFIX" "Command finished (exit $_companion_last_status)" \
        "${_companion_last_command[1,80]}" &>/dev/null &!
}

_companion_stats() {
    local full="$1"
    local -i total=$_companion_total_commands fails=$_companion_total_failures
    local -i ok=$(( total - fails ))
    local -F rate=0 avg=0
    if (( total > 0 )); then
        (( rate = 100.0 * ok / total ))
        (( avg = _companion_total_duration / total ))
    fi

    printf '\033[%sm%s: Session report\033[0m\n' "$COMPANION_COLOR_QUOTE" "$COMPANION_PREFIX"
    printf 'Mode:              %s\n' "$COMPANION_MODE"
    printf 'Commands executed: %d\n' "$total"
    printf 'Successful:        %d (%.0f%%)\n' "$ok" "$rate"
    printf 'Failed commands:   %d\n' "$fails"
    printf 'Average duration:  %s\n' "$(_companion_fmt_secs $avg)"
    if (( total > 0 )); then
        printf 'Longest command:   %s (%s)\n' \
            "$(_companion_fmt_secs $_companion_longest_duration)" "${_companion_longest_command[1,60]}"
    fi
    printf 'Current streak:    %d ok / %d failed\n' "$_companion_streak_ok" "$_companion_streak_fail"
    printf 'Best success run:  %d\n' "$_companion_best_streak"

    if [[ "$full" == full ]]; then
        printf 'Session length:    %s\n' "$(_companion_fmt_secs $(( EPOCHREALTIME - _companion_session_start )))"
        if (( ${#_companion_cat_counts} )); then
            printf '\nBy category:\n'
            local k
            for k in ${(k)_companion_cat_counts}; do
                printf '%5d  %s\n' "${_companion_cat_counts[$k]}" "$k"
            done | sort -rn | head -8
        fi
    fi
}

# ------------------------------------------------------------
# Danger check
# ------------------------------------------------------------
#
# Intercepts commands with irreversible consequences. Requires the user
# to retype a random string so muscle-memory misfires are impossible.
# Patterns are glob-ish substring matches; add or remove to taste.

_companion_danger_patterns=(
    'rm -rf /'          # root deletion
    'rm -rf /*'         # wildcard root deletion
    'rm -fr /'
    'rm -fr /*'
    'rm -rf ~'          # home directory deletion
    'rm -rf ~/*'
    'rm -rf $HOME'
    'dd if='            # raw disk write
    'dd of=/dev/'
    'mkfs'              # filesystem format
    'wipefs'
    'fdisk /dev/'
    'shred '
    '> /dev/sd'         # clobbering a block device
    ':(){ :|:& };:'     # fork bomb
    'chmod -R 000 /'    # bricking root perms
    'chown -R'          # recursive ownership (context-dependent, keep if paranoid)
)

# Generate a short lowercase confirmation token. A theme may take over by
# defining _companion_theme_confirm_token (print one token, no spaces).
# Falls back to $RANDOM if neither the theme nor openssl yields a token,
# so the confirmation can never degenerate into "just press Enter".
_companion_gen_confirm() {
    local tok
    if (( $+functions[_companion_theme_confirm_token] )); then
        tok="$(_companion_theme_confirm_token 2>/dev/null)"
    fi
    if [[ -z "$tok" ]]; then
        tok="${(L)${(j::)$(openssl rand -base64 6 2>/dev/null | tr -d '/+=')}}"
    fi
    [[ -n "$tok" ]] || tok="$(printf '%x%x' $RANDOM $RANDOM)"
    printf '%s' "$tok"
}

_companion_danger_check() {
    local cmd="$1" pattern

    for pattern in "${_companion_danger_patterns[@]}"; do
        if [[ "$cmd" == *"$pattern"* ]]; then
            local confirm_str input
            confirm_str="$(_companion_gen_confirm)"

            _companion_line danger any "" "Potentially destructive command."
            _companion_say "$COMPANION_COLOR_ERR" "$_companion_out"
            _companion_msg confirm_prompt 'Type "{token}" to confirm, or Ctrl-C to abort:' "$confirm_str"
            _companion_say "$COMPANION_COLOR_PRE" "$_companion_out"

            read -r input
            if [[ "$input" != "$confirm_str" ]]; then
                _companion_msg confirm_fail "Confirmation failed. Command blocked."
                _companion_say "$COMPANION_COLOR_ERR" "$_companion_out"
                return 1
            fi
            _companion_msg confirm_ok "Confirmed. Executing."
            _companion_say "$COMPANION_COLOR_OK" "$_companion_out"
            return 0
        fi
    done
    return 0
}

# ------------------------------------------------------------
# Helpers (also safe for themes to call from their own functions)
# ------------------------------------------------------------

_companion_random_line() {
    (( $# > 0 )) || return 1

    local index=$(( RANDOM % $# + 1 ))
    printf '%s' "${argv[$index]}"
}

# _companion_say <ansi-color-code> <text>   (prints nothing for empty text)
# Explicit Badeline dialogue owns its speaker label; do not prepend the
# default Madeline prefix to it. Unlabelled dialogue keeps the normal prefix.
_companion_say() {
    [[ -n "$2" ]] || return 0
    local text="$2" suffix="${3:-}"
    [[ -n "$suffix" ]] && text+=" $suffix"
    if [[ "$text" == Badeline:* ]]; then
        printf '\033[%sm%s\033[0m\n' "$1" "$text"
    else
        printf '\033[%sm%s: %s\033[0m\n' "$1" "$COMPANION_PREFIX" "$text"
    fi
}

_companion_rare_chance() {
    (( _companion_rare_odds > 0 && RANDOM % _companion_rare_odds == 0 ))
}

# Suppress automatic commentary for every companion command.
_companion_is_quote_command() {
    [[ "$1" == companion || "$1" == companion\ * ]]
}

# Work out which category a command line belongs to.
#
# The emitted category names are part of the theme contract (THEMES.md):
#   sudo git rm cd aur web package build cargo python c zig lua go shell
#   quickshell make just arduino other
# (plus the internal "clear", which never gets dialogue).
#
# Rules are "category:pattern|pattern|..." and are checked top to bottom;
# the first rule with a matching pattern wins, so order sets priority
# (e.g. 'pacman -R*' under rm beats 'pacman -S*' under package, and
# 'npm run*' under web beats bare 'npm' under package).
#
# Patterns are zsh globs. A pattern matches when it equals the start of a
# command segment, either exactly or followed by a space. Segments are
# split on ; & | so "cd foo && git pull" still counts as git.
_companion_categorize() {
    setopt localoptions extendedglob

    local command_line="$1"

    local -a rules=(
        'sudo:sudo|doas|su'
        'git:git'
        'rm:rm|trash|trash-put|gio trash|pacman -R*|yay -R*|paru -R*|apt remove|apt purge|apt-get remove|dnf remove|brew uninstall|npm uninstall|pip uninstall|cargo uninstall'
        'cd:cd|z|zi|zoxide|j|autojump'
        'aur:yay|paru|trizen|pikaur|aura|pamac install|pamac build|makepkg'
        'web:npm run*|npm start*|npm test*|pnpm run*|pnpm dev*|pnpm start*|pnpm build*|yarn dev*|yarn start*|yarn build*|yarn test*|bun run*|bun dev*|bun test*|npx|node|deno|vite|next|nuxt|astro|tsc|live-server|http-server|php -S*|python -m http.server*|python3 -m http.server*'
        'package:npm|pnpm|yarn|bun|pip install|pip3 install|pipx|uv add|uv pip install|uv sync|apt install|apt-get install|pacman -S*|dnf install|brew install|cargo install|cargo add|go install|go get|gem install|packseek'
        'build:build.sh|./build.sh|bash build.sh|sh build.sh|zsh build.sh|./build|./configure'
        'cargo:cargo|rustc|rustup'
        'python:python|python3|py|pip|pip3|ipython|pytest|uv|poetry|conda|mamba|virtualenv|pyenv|ruff|black|mypy|jupyter|flask|django-admin'
        'c:gcc|g++|clang|clang++|cc|c++|gdb|lldb|valgrind|cmake|ninja|ctest|objdump'
        'zig:zig|zls'
        'lua:lua|luajit|luarocks|stylua|lua-language-server'
        'go:go|gofmt|gopls|golangci-lint'
        'shell:bash|zsh|fish|sh|dash|source|shellcheck|shfmt|./*.sh'
        'quickshell:quickshell|qs|qmlls|qmlformat|qml|qmlscene|qsdmenu'
        'make:make|gmake|bmake'
        'just:just'
        'arduino:arduino|arduino-cli|arduino-ide|avrdude|esptool|esptool.py|platformio|pio|picocom|minicom|*.ino'
    )

    local normalized="${command_line//[;&|]/$'\n'}"
    local -a segments=("${(@f)normalized}")

    local rule category pattern segment
    local -a patterns
    for rule in "${rules[@]}"; do
        category="${rule%%:*}"
        patterns=("${(@s:|:)${rule#*:}}")
        for pattern in "${patterns[@]}"; do
            for segment in "${segments[@]}"; do
                segment="${segment##[[:space:]]#}"   # trim leading whitespace
                if [[ "$segment" == ${~pattern} ||
                      "$segment" == ${~pattern}" "* ]]; then
                    printf '%s' "$category"
                    return
                fi
            done
        done
    done

    printf 'other'
}

# ------------------------------------------------------------
# Before command execution
# ------------------------------------------------------------

_companion_preexec() {
    local command_line="$1"

    # companion commands print their own dialogue.
    if _companion_is_quote_command "$command_line"; then
        _companion_command_ran=0
        return
    fi

    [[ -z "${command_line//[[:space:]]/}" ]] && return

    # Danger interception: run before categorization so a blocked command
    # never triggers a category line or counts as a real command.
    if ! _companion_danger_check "$command_line"; then
        _companion_command_ran=0
        return
    fi

    _companion_command_ran=1
    _companion_started_at=$EPOCHREALTIME
    _companion_last_command="$command_line"
    (( _companion_total_commands++ ))

    # Keep clear visually clean.
    if [[ "$command_line" == "clear" ||
          "$command_line" == "clear "* ]]; then
        _companion_last_category="clear"
        return
    fi

    _companion_last_category=$(_companion_categorize "$command_line")
    (( _companion_cat_counts[$_companion_last_category]++ ))

    if _companion_roll "$_companion_pre_prob"; then
        _companion_line pre "$_companion_last_category" other ""
        _companion_say "$COMPANION_COLOR_PRE" "$_companion_out"
    fi
}

# ------------------------------------------------------------
# After command execution
# ------------------------------------------------------------

_companion_precmd() {
    local last_status=$?

    (( _companion_command_ran )) || return
    _companion_command_ran=0

    _companion_last_status=$last_status
    _companion_last_duration=$(( EPOCHREALTIME - _companion_started_at ))
    (( _companion_total_duration += _companion_last_duration ))
    if (( _companion_last_duration > _companion_longest_duration )); then
        _companion_longest_duration=$_companion_last_duration
        _companion_longest_command="$_companion_last_command"
    fi

    if (( last_status == 0 )); then
        (( _companion_streak_ok++ ))
        _companion_streak_fail=0
        (( _companion_streak_ok > _companion_best_streak )) && _companion_best_streak=$_companion_streak_ok
    else
        (( _companion_total_failures++ ))
        (( _companion_streak_fail++ ))
        _companion_streak_ok=0
    fi

    _companion_log_entry
    _companion_maybe_notify

    # No automatic after-message for clear.
    if [[ "$_companion_last_category" == "clear" ]]; then
        return
    fi

    local failname

    if (( last_status != 0 )); then
        # Failures are always commented on, in every mode.
        case "$last_status" in
            126)     failname=perm ;;
            127)     failname=notfound ;;
            130)     failname=interrupt ;;
            137|143) failname=kill ;;
            139)     failname=segfault ;;
            *)       failname=generic ;;
        esac
        _companion_line fail "$failname" generic "error"
        _companion_say "$COMPANION_COLOR_ERR" "$_companion_out" "[Error $last_status]"

        if (( _companion_streaks )) && (( _companion_streak_fail == 3 || _companion_streak_fail == 5 || _companion_streak_fail == 10 )); then
            if _companion_line streak fail "" ""; then
                _companion_say "$COMPANION_COLOR_ERR" "$_companion_out" "($_companion_streak_fail in a row)"
            fi
        fi
    else
        if _companion_roll "$_companion_post_prob"; then
            if _companion_rare_chance && _companion_line rare any "" ""; then
                _companion_say "$COMPANION_COLOR_QUOTE" "$_companion_out"
            else
                _companion_line post "$_companion_last_category" other "ok"
                _companion_say "$COMPANION_COLOR_OK" "$_companion_out"
            fi
        fi

        if (( _companion_streaks )) && (( _companion_streak_ok == 10 || _companion_streak_ok == 25 || _companion_streak_ok == 50 || _companion_streak_ok == 100 )); then
            if _companion_line streak ok "" ""; then
                _companion_say "$COMPANION_COLOR_OK" "$_companion_out" "($_companion_streak_ok in a row)"
            fi
        fi
    fi

    if (( _companion_verbose )); then
        printf '\033[%sm  ↳ %s · %s · exit %d\033[0m\n' "$COMPANION_COLOR_VERBOSE" \
            "$_companion_last_category" "$(_companion_fmt_secs $_companion_last_duration)" "$last_status"
    fi
}

# ------------------------------------------------------------
# Theme commands: companion theme / companion themes
# ------------------------------------------------------------

_companion_list_themes() {
    local d tag f n cur mark
    local -A seen
    cur="${_companion_theme_path:A}"
    for d tag in "$_companion_themes_user" user "$_companion_themes_bundled" bundled; do
        for f in "$d"/*.zsh(N); do
            n="${f:t:r}"
            [[ "$n" == _* ]] && continue        # _template etc. are not themes
            [[ -n "${seen[$n]}" ]] && continue  # shadowed by an earlier dir
            seen[$n]=1
            mark=" "
            [[ -n "$cur" && "${f:A}" == "$cur" ]] && mark="*"
            printf '%s %-16s %s\n' "$mark" "$n" "$tag"
        done
    done
    if [[ -n "$_companion_theme_path" && "$_companion_theme_source" == COMPANION_THEME_FILE ]]; then
        printf '* %-16s %s\n' "$COMPANION_THEME_NAME" "file: $_companion_theme_path"
    fi
}

_companion_cmd_theme() {
    setopt localoptions extendedglob
    local arg="$1" tpath value name dest tmpl
    local -a lines
    local -i i

    case "$arg" in
        "")
            printf 'Theme:      %s\n' "$COMPANION_THEME_NAME"
            printf 'File:       %s\n' "${_companion_theme_path:-built-in neutral fallback}"
            printf 'Chosen by:  %s\n' "$_companion_theme_source"
            printf 'Prefix:     %s\n' "$COMPANION_PREFIX"
            ;;
        list)
            _companion_list_themes
            ;;
        new)
            name="$2"
            if [[ -z "$name" || "$name" != [A-Za-z0-9][A-Za-z0-9_-]# ]]; then
                echo "Usage: companion theme new <name>   (letters, digits, - and _)"
                return 1
            fi
            tmpl="$_companion_themes_bundled/_template.zsh"
            dest="$_companion_themes_user/$name.zsh"
            if [[ ! -f "$tmpl" ]]; then
                printf 'Template not found: %s\n' "$tmpl" >&2
                return 1
            fi
            if [[ -e "$dest" ]]; then
                printf 'Already exists: %s\n' "$dest" >&2
                return 1
            fi
            mkdir -p "$_companion_themes_user" || return 1
            # Copy the template, filling in the theme name line.
            lines=("${(@f)$(<"$tmpl")}")
            for (( i = 1; i <= ${#lines}; i++ )); do
                [[ "${lines[i]}" == 'COMPANION_THEME_NAME="mytheme"' ]] &&
                    lines[i]="COMPANION_THEME_NAME=\"$name\""
            done
            print -rl -- "${lines[@]}" >| "$dest"
            printf 'Created %s\n' "$dest"
            _companion_cmd_theme "$name"
            ;;
        *)
            if ! tpath="$(_companion_find_theme "$arg")"; then
                printf 'Unknown theme: %s (see: companion themes)\n' "$arg" >&2
                return 1
            fi
            # Persist a name as a name (so it follows the user dir / bundled
            # lookup) and a path as an absolute path.
            value="$arg"
            [[ "$arg" == */* || "$arg" == *.zsh ]] && value="$tpath"
            _companion_theme_session="$value"
            mkdir -p "${_companion_themefile:h}" 2>/dev/null
            print -r -- "$value" >| "$_companion_themefile"
            _companion_load_theme
            _companion_load_config
            printf 'Theme set to %s (%s)\n' "$COMPANION_THEME_NAME" "$_companion_theme_path"
            if [[ -n "$_companion_sel_file" || -n "$_companion_sel_name" ]]; then
                print -u2 "note: COMPANION_THEME[_FILE] is set in your config/environment and takes"
                print -u2 "      precedence in new shells; remove it for this choice to stick."
            fi
            ;;
    esac
}

# ------------------------------------------------------------
# The companion command
# ------------------------------------------------------------

companion() {
    local subcommand="${1:-help}"

    case "$subcommand" in
        help)
            _companion_msg help_title "companion_term"
            print -r -- "$_companion_out"
            command cat <<'EOF'

Usage: companion <command>

  help          Display this help message
  status        Show session statistics
  report        Detailed report (categories, session length)
  mode [name]   Show or set mode: quiet | normal | chatty | verbose
  log [on|off|show]  Command journal for this session (off by default)
  reload        Re-read the theme and ~/.config/companion_term/config.zsh
  theme [x]     Show the theme, or switch: companion theme <name|path>
                Scaffold your own: companion theme new <name>
  themes        List available themes
  last          Display the last command and its result
  quote         Hear a random piece of wisdom
EOF
            (( $+functions[_companion_theme_help] )) && _companion_theme_help
            ;;

        status)
            _companion_stats short
            ;;

        report)
            _companion_stats full
            ;;

        mode)
            if [[ -z "$2" ]]; then
                printf 'Current mode: %s\n' "$COMPANION_MODE"
                printf 'Available:    quiet normal chatty verbose\n'
            elif _companion_apply_mode "$2"; then
                mkdir -p "${_companion_modefile:h}" 2>/dev/null
                print -r -- "$2" >| "$_companion_modefile"
                _companion_load_config
                _companion_msg mode_set "Mode set to {mode}."
                _companion_say "$COMPANION_COLOR_QUOTE" "$_companion_out"
            else
                printf 'Unknown mode: %s (quiet | normal | chatty | verbose)\n' "$2"
                return 1
            fi
            ;;

        log)
            case "${2:-show}" in
                on)   _companion_log_enabled=1
                      _companion_msg log_on "Journal enabled."
                      _companion_say "$COMPANION_COLOR_PRE" "$_companion_out" ;;
                off)  _companion_log_enabled=0
                      _companion_msg log_off "Journal disabled."
                      _companion_say "$COMPANION_COLOR_PRE" "$_companion_out" ;;
                show)
                    if [[ -f "$_companion_statedir/session.log" ]]; then
                        command tail -n "${3:-20}" "$_companion_statedir/session.log"
                    else
                        echo "No journal yet. Enable it with: companion log on"
                    fi
                    ;;
                *) echo "Usage: companion log [on|off|show]"; return 1 ;;
            esac
            ;;

        reload)
            _companion_load_theme
            _companion_load_config
            _companion_msg reload "Configuration reloaded. Mode: {mode}."
            _companion_say "$COMPANION_COLOR_QUOTE" "$_companion_out"
            ;;

        theme)
            _companion_cmd_theme "${@:2}"
            ;;

        themes)
            _companion_list_themes
            ;;

        last)
            if [[ -z "$_companion_last_command" ]]; then
                _companion_msg last_none "No command has been run yet."
                _companion_say "$COMPANION_COLOR_PRE" "$_companion_out"
            else
                printf 'Last command: %s\n' "$_companion_last_command"
                printf 'Exit status:  %d\n' "$_companion_last_status"
                printf 'Duration:     %.2f seconds\n' \
                    "$_companion_last_duration"
            fi
            ;;

        quote)
            if _companion_line rare any "" ""; then
                _companion_say "$COMPANION_COLOR_QUOTE" "$_companion_out"
            fi
            ;;

        *)
            # Theme-specific extras (e.g. a joke subcommand).
            if (( $+functions[_companion_theme_subcommand] )) && _companion_theme_subcommand "$@"; then
                return 0
            fi
            printf 'Unknown companion command: %s\n' "$subcommand"
            printf 'Try: companion help\n'
            return 1
            ;;
    esac
}

# ------------------------------------------------------------
# Initialise: theme first, then config (so config overrides win)
# ------------------------------------------------------------

_companion_load_theme
_companion_load_config

# ------------------------------------------------------------
# Register hooks without duplicates
# ------------------------------------------------------------

add-zsh-hook -d preexec _companion_preexec 2>/dev/null
add-zsh-hook -d precmd _companion_precmd 2>/dev/null

add-zsh-hook preexec _companion_preexec
add-zsh-hook precmd _companion_precmd
