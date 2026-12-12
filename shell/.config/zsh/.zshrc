# Add to top of .zshrc to profile:
# zmodload zsh/zprof

# If not running interactively, don't do anything
[[ $- != *i* ]] && return

# Enable colors
autoload -U colors && colors

# History in cache directory:
HISTSIZE=10000
SAVEHIST=10000
HISTFILE="${XDG_CACHE_HOME:-$HOME/.cache}/history-zsh"

# Set Ops
setopt HIST_IGNORE_ALL_DUPS      # Remove older duplicate before adding new
setopt HIST_SAVE_NO_DUPS         # Don't write dupes to history file
setopt HIST_REDUCE_BLANKS        # Remove excess whitespace
setopt HIST_FIND_NO_DUPS         # Avoid dupes during reverse search
setopt INC_APPEND_HISTORY        # Append history immediately
setopt SHARE_HISTORY             # Share across terminals
setopt INTERACTIVE_COMMENTS      # Allow # comments in interactive shell
setopt NO_BEEP                   # No beep
setopt AUTO_CD
setopt GLOB_DOTS
setopt EXTENDED_GLOB
setopt EXTENDED_HISTORY
setopt APPEND_HISTORY
setopt HIST_IGNORE_SPACE # Don't record commands that start with space
setopt AUTO_PUSHD                # Make `cd` push the old directory onto the stack
setopt PUSHD_IGNORE_DUPS         # Don't add duplicate directories to the stack
setopt COMPLETE_IN_WORD          # Allow tab-completion from the middle of a word
setopt NO_FLOW_CONTROL           # Disable Ctrl-S / Ctrl-Q flow control so terminal doesn't freeze

# Basic auto/tab complete:
# NOTE: fpath must be extended *before* compinit runs, otherwise the added
# completion functions aren't picked up until the next fresh shell.
fpath+="$PLUGINDIR/zsh-completions/src"

zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list '' 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=*' 'l:|=* r:|=*'
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zmodload zsh/complist

# Cache the completion dump and only rebuild it once a day instead of
# rescanning fpath on every single shell startup.
autoload -Uz compinit
_zcompdump="${XDG_CACHE_HOME:-$HOME/.cache}/zcompdump-zsh"
if [[ -n ${_zcompdump}(#qN.mh+24) ]]; then
    compinit -C -d "$_zcompdump"
else
    compinit -d "$_zcompdump"
fi
unset _zcompdump
_comp_options+=(globdots)		# Include hidden files.

# Cached completions for tools that generate them dynamically.
_gen_comp_dir="${XDG_CACHE_HOME:-$HOME/.cache}/zsh-gen-completions"
fpath=("$_gen_comp_dir" $fpath)
mkdir -p "$_gen_comp_dir"

_load_gen_completion() {
    local cmd="$1" gen_args="$2"
    command -v "$cmd" >/dev/null 2>&1 || return
    local cache="$_gen_comp_dir/_$cmd"
    if [[ ! -s "$cache" || -n ${cache}(#qN.mh+24) ]]; then
        ${=cmd} ${=gen_args} >| "$cache" 2>/dev/null
    fi
}
_load_gen_completion gh "completion -s zsh"
_load_gen_completion rustup "completions zsh"
_load_gen_completion rbw "gen-completions zsh"
_load_gen_completion tldr "--print-completion zsh"
_load_gen_completion atuin "gen-completions --shell zsh"
_load_gen_completion rg "--generate=complete-zsh"
unfunction _load_gen_completion

# vi mode
bindkey -v
export KEYTIMEOUT=1

# Use vim keys in tab complete menu:
bindkey -M menuselect 'h' vi-backward-char
bindkey -M menuselect 'k' vi-up-line-or-history
bindkey -M menuselect 'l' vi-forward-char
bindkey -M menuselect 'j' vi-down-line-or-history
bindkey -M menuselect 'left' vi-backward-char
bindkey -M menuselect 'down' vi-down-line-or-history
bindkey -M menuselect 'up' vi-up-line-or-history
bindkey -M menuselect 'right' vi-forward-char
bindkey -v '^?' backward-delete-char

# Change cursor shape for different vi modes.
function zle-keymap-select {
    if [[ ${KEYMAP} == vicmd ]] ||
    [[ $1 = 'block' ]]; then
        echo -ne '\e[1 q'
    elif [[ ${KEYMAP} == main ]] ||
    [[ ${KEYMAP} == viins ]] ||
    [[ ${KEYMAP} = '' ]] ||
    [[ $1 = 'beam' ]]; then
        echo -ne '\e[5 q'
    fi
}
zle -N zle-keymap-select
zle-line-init() {
    zle -K viins # initiate `vi insert` as keymap (can be removed if `bindkey -V` has been set elsewhere)
    echo -ne "\e[5 q"
}
zle -N zle-line-init
echo -ne '\e[5 q' # Use beam shape cursor on startup.
preexec() { echo -ne '\e[5 q' ;} # Use beam shape cursor for each new prompt.

# Edit line in vim
autoload -Uz edit-command-line
zle -N edit-command-line

_edit_command_line() {
    local had_alias=0

    if (( ${+aliases[cat]} )); then
        had_alias=1
        unalias cat
    fi

    zle edit-command-line

    (( had_alias )) && alias cat='bat -pn --pager=""'
}

zle -N _edit_command_line
bindkey -M vicmd 'vv' _edit_command_line
bindkey -M vicmd '^e' _edit_command_line

# Load aliases, functions, and hooks if exists.
[[ -f "$SDOTDIR/alias.zsh" ]] && source "$SDOTDIR/alias.zsh"
[[ -f "$SDOTDIR/function.zsh" ]] && source "$SDOTDIR/function.zsh"
[[ -f "$SDOTDIR/hooks.zsh" ]] && source "$SDOTDIR/hooks.zsh"
[[ -f "$SDOTDIR/companion_term.zsh" ]] && source "$SDOTDIR/companion_term.zsh"

# ------------------------------------------------------------
# direnv: per-directory environment loading
# ------------------------------------------------------------
# Loads/unloads env vars based on .envrc files in the current directory.
# Complements the Python-venv logic in hooks.zsh. Must be loaded after the
# GLaDOS and hooks files above so it doesn't fight over chpwd/precmd.
command -v direnv >/dev/null 2>&1 && eval "$(direnv hook zsh)"

# Oh my posh
command -v oh-my-posh >/dev/null 2>&1 && eval "$(oh-my-posh --init --shell zsh --config ~/.config/ohmyposh/base.toml)"

# Celeste HUD bridge for Oh My Posh
set_poshcontext() {
    export CELESTE_ACTIVE=0
    export CELESTE_STRAWBERRIES=0
    export CELESTE_DEATHS=0
    export CELESTE_BSIDE=0
    export CELESTE_CHAPTER=1
    export CELESTE_CHAPTER_NAME=""

    [[ "$COMPANION_THEME_NAME" == "celeste" ]] || return 0

    export CELESTE_ACTIVE=1
    export CELESTE_STRAWBERRIES=$(( _companion_total_commands - _companion_total_failures ))
    export CELESTE_DEATHS=$_companion_total_failures
    export CELESTE_BSIDE=${_celeste_bside:-0}

    local -a chapters=(
        "Forsaken City" "Old Site" "Celestial Resort" "Golden Ridge"
        "Mirror Temple" "Reflection" "The Summit" "Core" "Farewell"
    )
    local -i ch=${_celeste_chapter:-1}
    (( ch < 1 )) && ch=1
    (( ch > ${#chapters} )) && ch=${#chapters}
    export CELESTE_CHAPTER=$ch
    export CELESTE_CHAPTER_NAME="${chapters[$ch]}"
}

# Bindkeys
bindkey -s '^x' 'lc\n'
bindkey -s '^v' 'chtsh\n'
if [[ -z "$WEZTERM_PANE" ]]; then
    bindkey -s '^g' 'fzftmux\n'
fi
function zvm_after_init() {
    bindkey -M viins '^o' lp
    bindkey -M vicmd '^o' lp
    command -v atuin >/dev/null 2>&1 && eval "$(atuin init zsh --disable-up-arrow)"
}

# Zoxide
command -v zoxide >/dev/null 2>&1 && eval "$(zoxide init zsh --cmd cd)"

# Fzf
# CTRL-t = fzf select
# CTRL-r = fzf history
# ALT-c  = fzf cd
command -v fzf >/dev/null 2>&1 && eval "$(fzf --zsh)"

# ZVM
ZVM_SYSTEM_CLIPBOARD_ENABLED=true

# fzf-tab: must load after compinit and BEFORE autosuggestions/syntax-highlighting.
source $PLUGINDIR/fzf-tab/fzf-tab.plugin.zsh 2>/dev/null
zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always --icons=always $realpath'
zstyle ':fzf-tab:*' switch-group '<' '>'
zstyle ':fzf-tab:*' fzf-flags ${=FZF_DEFAULT_OPTS}

# Loading zsh plugins (LAST)
source $PLUGINDIR/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh 2>/dev/null
source $PLUGINDIR/zsh-autosuggestions/zsh-autosuggestions.zsh 2>/dev/null
source $PLUGINDIR/zsh-autopair/autopair.zsh 2>/dev/null
source $PLUGINDIR/zsh-history-substring-search/zsh-history-substring-search.zsh 2>/dev/null
source $PLUGINDIR/zsh-you-should-use/you-should-use.plugin.zsh 2>/dev/null
source $PLUGINDIR/zsh-vi-mode/zsh-vi-mode.plugin.zsh 2>/dev/null

# Search history
# NOTE: these bind to widgets defined by zsh-history-substring-search, so
# they must come after that plugin is sourced above (previously they were
# bound earlier in the file, before the widgets existed).
bindkey '^[[A' history-substring-search-up
bindkey '^[[B' history-substring-search-down
bindkey -M vicmd 'k' history-substring-search-up
bindkey -M vicmd 'j' history-substring-search-down

# Fastfetch after full init (fixes column width in WezTerm splits)
_fastfetch_once() {
    if [[ -n "$WEZTERM_PANE" ]]; then
        # Give WezTerm time to send SIGWINCH with the real split dimensions
        sleep 0.15
    fi
    fastfetch
    precmd_functions=("${(@)precmd_functions:#_fastfetch_once}")
}
precmd_functions+=(_fastfetch_once)

# Add to bottom:
# zprof > ~/.zprof

. "$HOME/.atuin/bin/env"
