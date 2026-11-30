# companion_term user config
# Copy to ~/.config/companion_term/config.zsh
#
# This file is sourced after the theme is loaded, on every shell start and
# on `companion reload`, so anything set here overrides the theme. Keep it
# to plain assignments (it is also read once in a subshell to find the theme).
# Any value you leave out falls back to the selected mode's / theme's default.

# ---- Theme ---------------------------------------------------------------
# Resolution order (first match wins):
#   COMPANION_THEME_FILE  ->  COMPANION_THEME  ->  `companion theme <x>` choice
#   ->  default (minimal)  ->  built-in neutral fallback
# `companion theme <x>` applies immediately and is remembered, but a value set
# below takes precedence in new shells.
#
# Bundled or user theme by name (looks in ~/.config/companion_term/themes/
# first, then the bundled themes/):
COMPANION_THEME=celeste            # glados | celeste | minimal | <your own>
#
# A specific file (takes precedence over COMPANION_THEME):
# COMPANION_THEME_FILE=~/dotfiles/mytheme.zsh
#
# Handy commands: companion themes | companion theme glados | companion theme new myshell

# ---- Modes ---------------------------------------------------------------
# `companion mode <name>` overrides COMPANION_MODE (and is remembered);
# reload with `companion reload`.
#   quiet    errors only, plus an occasional remark
#   normal   remarks before and after every command
#   chatty   normal, with rare quotes much more often
#   verbose  chatty, plus a dim timing/exit line after every command

COMPANION_MODE=normal       # quiet | normal | chatty | verbose

# COMPANION_PRE_PROB=100    # % chance of a remark before a command
# COMPANION_POST_PROB=100   # % chance of a remark after a successful command
# COMPANION_RARE_ODDS=20    # a rare quote appears 1 in N successful remarks

COMPANION_NOTIFY_AFTER=0    # desktop notification for commands >= N seconds (0 = off)
COMPANION_LOG=0             # 1 = journal commands to ~/.local/state/companion_term/session.log
# (commands may contain secrets - leave off unless needed)

# ---- Look (override whatever the theme chose) ----------------------------
# COMPANION_PREFIX="me"             # printed as "me: ..."
# COMPANION_COLOR_PRE="1;33"        # ANSI SGR codes
# COMPANION_COLOR_OK="1;32"
# COMPANION_COLOR_ERR="1;31"
# COMPANION_COLOR_QUOTE="1;35"
# COMPANION_COLOR_VERBOSE="2"

# ---- Ad-hoc pool overrides -----------------------------------------------
# Replace individual pools without forking a theme. An override REPLACES that
# pool entirely for whichever theme is active. Names are
#   companion_pool_<kind>_<name>      (companion_pool_<kind> when name is "any")
# kinds/names are listed in THEMES.md, e.g.:
#
# companion_pool_danger=(
#     "Are you sure?"
#     "That cannot be undone."
# )
# companion_pool_pre_git=("Committing." "Pushing.")
# companion_pool_post_other=("Done.")
# companion_pool_fail_notfound=("No such command.")
# companion_pool_msg_confirm_fail=("Blocked.")
