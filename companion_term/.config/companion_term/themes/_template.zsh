# ============================================================
# companion_term theme template
#
# Copy this file to ~/.config/companion_term/themes/<name>.zsh
# (or run `companion theme new <name>`) and edit. It loads as-is:
# with only COMPANION_THEME_NAME set you get neutral output
# (silent before commands, "ok" after, "error" on failure).
# Everything below the name is optional.
#
# THEME CONTRACT (the same text lives in THEMES.md)
# ------------------------------------------------------------
# Load order, per `companion reload` / theme switch:
#   1. every theme hook function is unset, knobs reset to neutral defaults
#   2. THIS FILE is sourced (from inside a function: use plain
#      assignments at top level, never bare `typeset`/`local`)
#   3. _companion_theme_on_load runs, if defined
#   4. ~/.config/companion_term/config.zsh is sourced, so the user's
#      overrides always win over the theme
#
# 1. Knobs (plain variables)
#   COMPANION_THEME_NAME     shown by `companion theme`; defaults to file name
#   COMPANION_PREFIX         label on every line, printed as "<PREFIX>: text"
#                            (no colon; neutral default: companion)
#   COMPANION_COLOR_PRE      ANSI SGR code, e.g. "1;33"   before-command lines
#   COMPANION_COLOR_OK       "1;32"                       success lines
#   COMPANION_COLOR_ERR      "1;31"                       failures, danger
#   COMPANION_COLOR_QUOTE    "1;35"                       rare lines, reports
#   COMPANION_COLOR_VERBOSE  "2"                          verbose-mode timing line
#
# 2. Dialogue: define ONE of these (or both; dispatch wins per lookup)
#
#   _companion_theme_phrase <kind> <name>
#       Print exactly one line, or print nothing and return 1 to pass.
#
#   _companion_theme_pool <kind> <name>
#       Set the array `reply` to the candidate lines (the core picks one at
#       random), or leave it empty to pass. Do not print.
#
#   Every lookup that finds nothing falls back as follows:
#     pre/post <category>  -> same kind with name "other"  -> neutral
#     fail <specific>      -> fail generic                  -> neutral
#     everything else      -> neutral
#   Neutral fallbacks: pre = nothing, post = "ok", fail = "error",
#   danger = "Potentially destructive command.", streak/rare = nothing
#   (a rare lookup that comes up empty just prints a normal post line),
#   msg = a plain built-in sentence.
#
#   KINDS AND NAMES
#     pre     before a command ........ <category> | other
#     post    after a successful cmd .. <category> | other
#     fail    after a failed command .. generic | notfound (exit 127) |
#                                       interrupt (130) | perm (126) |
#                                       kill (137, 143) | segfault (139)
#     streak  "N in a row" remarks .... ok (10/25/50/100 successes)
#                                       fail (3/5/10 failures)
#     rare    occasional remark ....... any   (also used by `companion quote`)
#     danger  danger-confirm warning .. any
#     msg     one-liners around core features. Placeholders {mode} and
#             {token} are filled in by the core:
#               confirm_prompt  default: Type "{token}" to confirm, or Ctrl-C to abort:
#               confirm_fail    confirm_ok      mode_set    reload
#               log_on          log_off         last_none   help_title
#
#   CATEGORIES emitted by the core (pre/post names):
#     sudo git rm cd aur web package build cargo python c zig lua go
#     shell quickshell make just arduino other
#   ("other" is the catch-all and doubles as your generic pool. The core
#   also tracks "clear" internally but never asks for dialogue for it.)
#
# 3. Optional hooks
#   _companion_theme_confirm_token   print one confirmation token (no
#                                    spaces); default is a short random
#                                    string. Empty output -> default.
#   _companion_theme_on_load         one-time setup after the file is sourced
#   _companion_theme_subcommand <cmd> [args]
#                                    handle theme-only `companion <cmd>`;
#                                    return 0 if handled, 1 if not
#   _companion_theme_help            print extra lines for `companion help`
#
# 4. Helpers you may call from your functions
#   _companion_say <color> <text>    print "<PREFIX>: text" in that color
#   _companion_random_line <a> <b>…  print one argument at random
#
# 5. Users can override any single pool without touching a theme, via
#    arrays in their config.zsh named companion_pool_<kind>_<name>
#    (companion_pool_<kind> for name "any"), e.g.
#      companion_pool_danger=("Careful.")
#      companion_pool_pre_git=("Committing." "Pushing.")
#
# Tips: avoid short generic variable names at top level (the loader's
# locals are visible to sourced files); prefix your own with the theme name.
# ============================================================

COMPANION_THEME_NAME="mytheme"

# ---- Knobs (uncomment to use) --------------------------------
# COMPANION_PREFIX="mytheme"
# COMPANION_COLOR_PRE="1;33"
# COMPANION_COLOR_OK="1;32"
# COMPANION_COLOR_ERR="1;31"
# COMPANION_COLOR_QUOTE="1;35"
# COMPANION_COLOR_VERBOSE="2"

# ---- Dialogue, pool style (uncomment to use) -----------------
# mytheme_pre_other=("Running." "On it.")
# mytheme_post_other=("Done." "Finished.")
# mytheme_post_git=("Git done.")
# mytheme_fail_generic=("That failed.")
# mytheme_danger=("This looks destructive.")
#
# _companion_theme_pool() {
#     local kind="$1" name="$2"
#     case "$kind:$name" in
#         pre:other)     reply=("${mytheme_pre_other[@]}") ;;
#         post:other)    reply=("${mytheme_post_other[@]}") ;;
#         post:git)      reply=("${mytheme_post_git[@]}") ;;
#         fail:generic)  reply=("${mytheme_fail_generic[@]}") ;;
#         danger:any)    reply=("${mytheme_danger[@]}") ;;
#     esac
# }

# ---- Dialogue, dispatch style (alternative) ------------------
# _companion_theme_phrase() {
#     case "$1:$2" in
#         pre:sudo)     print -r -- "Careful." ;;
#         post:other)   print -r -- "ok." ;;
#         fail:generic) print -r -- "failed." ;;
#         *)            return 1 ;;
#     esac
# }
