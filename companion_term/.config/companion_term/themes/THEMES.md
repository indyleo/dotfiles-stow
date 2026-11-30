# Writing companion_term themes

companion_term is a framework; a *theme* is one zsh file that supplies the
personality. The core contains no dialogue. `themes/_template.zsh` is a
copy-paste starter that loads with zero edits.

## Using themes

```zsh
companion themes                        # list bundled + user themes
companion theme glados                  # switch (applies now, remembered)
companion theme /path/to/mytheme.zsh    # a file anywhere
companion theme new myshell             # scaffold ~/.config/companion_term/themes/myshell.zsh and switch to it
companion theme                         # show current theme, file, and how it was chosen
```

In `~/.config/companion_term/config.zsh`: `COMPANION_THEME=glados` (name) or
`COMPANION_THEME_FILE=/path/to/mytheme.zsh` (file).

### Resolution order

First match wins. A choice that can't be found prints a warning and falls through.

0. session choice made with `companion theme <x>` (this shell only; also persisted for step 3)
1. `COMPANION_THEME_FILE`
2. `COMPANION_THEME` name: `~/.config/companion_term/themes/<name>.zsh`, then bundled `themes/<name>.zsh`
3. persisted `companion theme` choice (`~/.cache/companion_term/theme`)
4. `COMPANION_DEFAULT_THEME` (default `minimal`)
5. built-in neutral fallback (no theme file)

Because 1 and 2 beat 3, a `COMPANION_THEME[_FILE]` in your config makes
`companion theme <x>` stick only for the current shell; the command warns
when that happens.

### Load order on every (re)load

1. all theme hook functions are unset, knobs reset to neutral defaults
2. the theme file is sourced (from inside a function: plain top-level
   assignments only, no bare `typeset`/`local`)
3. `_companion_theme_on_load`, if defined
4. `config.zsh` is sourced, so user overrides always win

## The contract

Everything is optional. A file with only `COMPANION_THEME_NAME` is valid.

### Knobs

| Variable | Neutral default | Meaning |
|---|---|---|
| `COMPANION_THEME_NAME` | file name | shown by `companion theme` |
| `COMPANION_PREFIX` | `companion` | label, printed as `<PREFIX>: text` (no colon) |
| `COMPANION_COLOR_PRE` | `1;33` | before-command lines |
| `COMPANION_COLOR_OK` | `1;32` | success lines |
| `COMPANION_COLOR_ERR` | `1;31` | failures, danger warning |
| `COMPANION_COLOR_QUOTE` | `1;35` | rare lines, reports |
| `COMPANION_COLOR_VERBOSE` | `2` | verbose-mode timing line |

Colors are ANSI SGR parameters (the part between `\033[` and `m`).

### Dialogue: two styles, support either or both

```zsh
# Dispatch: print one line, or print nothing and return 1 to pass
_companion_theme_phrase() { ... }   # args: <kind> <name>

# Pool: set the array `reply`; the core picks one at random
_companion_theme_pool() { reply=( ... ) }   # args: <kind> <name>
```

Per lookup the core tries: user override array → `_companion_theme_phrase`
→ `_companion_theme_pool`. First non-empty result wins.

### Kinds and names

| kind | names | when |
|---|---|---|
| `pre` | each category, `other` | before a command |
| `post` | each category, `other` | after a successful command |
| `fail` | `generic`, `notfound` (127), `interrupt` (130), `perm` (126), `kill` (137, 143), `segfault` (139) | after a failed command |
| `streak` | `ok` (10/25/50/100 in a row), `fail` (3/5/10) | streak remark; core appends "(N in a row)" |
| `rare` | `any` | occasional remark on success; also `companion quote` |
| `danger` | `any` | warning above the danger-confirm prompt |
| `msg` | `confirm_prompt`, `confirm_fail`, `confirm_ok`, `mode_set`, `reload`, `log_on`, `log_off`, `last_none`, `help_title` | one-liners around core features; `{mode}` and `{token}` are substituted |

### Categories (emitted by the core's rule table)

`sudo git rm cd aur web package build cargo python c zig lua go shell quickshell make just arduino other`

`other` is the catch-all and acts as your generic pool. (The core also tracks
`clear` internally but never asks for dialogue for it.)

### Fallbacks

* `pre`/`post` `<category>` with no lines → the same kind with name `other`
* `fail` `<specific>` with no lines → `fail generic`
* still nothing → the core's neutral fallback:

| lookup | neutral result |
|---|---|
| `pre` | nothing is printed |
| `post` | `ok` |
| `fail` | `error` |
| `danger` | `Potentially destructive command.` |
| `streak` | nothing is printed |
| `rare` | nothing; a normal `post` line is shown instead |
| `msg` | a plain built-in sentence (`Type "{token}" to confirm, or Ctrl-C to abort:` etc.) |

### Optional hooks

| function | purpose |
|---|---|
| `_companion_theme_confirm_token` | print one confirmation token (no spaces). Empty output → core default (`openssl rand`, then `$RANDOM`) |
| `_companion_theme_on_load` | setup after the file is sourced (before `config.zsh`) |
| `_companion_theme_subcommand <cmd> [args]` | handle theme-only `companion <cmd>`; return 0 if handled, 1 if not |
| `_companion_theme_help` | print extra lines for `companion help` |

### Helpers you may call

* `_companion_say <color> <text>` prints `<PREFIX>: text` in that color (nothing for empty text)
* `_companion_random_line <a> <b> ...` prints one argument at random

## Overriding single pools without a theme

In `config.zsh`, define arrays named `companion_pool_<kind>_<name>`
(`companion_pool_<kind>` when the name is `any`). They replace that one pool
for any active theme:

```zsh
companion_pool_danger=("Are you sure?" "That cannot be undone.")
companion_pool_pre_git=("Committing." "Pushing.")
companion_pool_msg_confirm_fail=("Blocked.")
```

## Gotchas

* The theme file is sourced inside a function. Use plain assignments
  (`my_pool=(...)`), not `typeset`/`local`, or the values stay local to the load.
* The loader's locals (`line`, `cand`, `how`, `value`, `found`, `cands`) are
  visible to your top-level code; prefix your own variables with your theme name.
* Theme functions run in command substitutions on the hot path; keep them cheap.
* Colors, prefix and pool overrides set in `.zshrc` *before* sourcing
  companion_term are reset when the theme loads; put them in `config.zsh`.
