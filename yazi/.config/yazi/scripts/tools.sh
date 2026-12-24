#!/usr/bin/env bash
# Yazi tool belt: the shell commands from ~/.config/lf/lfrc, ported.
#
#   tools.sh <command> <hovered-file> [selected files...]
#
# Yazi's keymap.toml calls it as:   tools.sh <command> %h %s
# The bodies below are copied from lfrc; a small shim at the top translates the
# `lf -remote "send ..."` calls into `ya emit ...` (cd / reveal / open) and
# direct function calls.
#
# Undo: Yazi's own trash / paste / rename are logged by plugins/undo-log.yazi,
# the commands here log themselves, and `tools.sh undo` reverts the last entry.

IFS=$'\n'                # lf: set ifs "\n"
set -eu                  # lf: set shellopts '-eu'

id=0                     # lf's $id, only used inside the shimmed messages
spec=${1:-help}          # "name" or "name:arg1:arg2"  (lf: `map yc yank content`)
cmd_name=${spec%%:*}
cmd_args=""; [ "$spec" = "$cmd_name" ] || cmd_args=${spec#*:}
f=${2:-}                 # lf's $f  (hovered file)
if [ $# -ge 2 ]; then shift 2; else set --; fi
nargs=$#                 # how many selected/yanked files were really passed
fx="$*"                  # lf's $fx (selection, or hovered file when none)
[ -n "$fx" ] || fx=$f
self=$(readlink -f -- "${BASH_SOURCE[0]}")

STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/yazi"
UNDO_LOG="$STATE_DIR/undo.log"
SEP=$'\037'
mkdir -p "$STATE_DIR"

log_undo() { # log_undo <action> <field>...
  local line=$1 a; shift
  for a in "$@"; do
    case $a in *$'\n'*|*"$SEP"*) return 0 ;; esac   # cannot be stored in a line-based log
    line+="$SEP$a"
  done
  printf '%s\n' "$line" >> "$UNDO_LOG"
}

# Run a long job detached, so Yazi stays usable (lf's `&{{ }}`)
background() { # background <spec>
  set -f
  setsid -f bash "$self" "$1" "$f" $fx >/dev/null 2>&1
}

_unq() { # unquote what the lf bodies pass to `cd` / `select`
  local s=$1
  case $s in \"*\") s=${s#\"}; s=${s%\"} ;; \'*\') s=${s#\'}; s=${s%\'} ;; esac
  s=${s//\\\"/\"}; s=${s//\\\\/\\}
  case $s in "~"|"~/"*) s="$HOME${s#\~}" ;; esac
  printf '%s' "$s"
}

# Translate `lf -remote "send <id> <command>"` into Yazi actions
lf() {
  [ "${1:-}" = "-remote" ] || return 0
  local m=${2#send }
  case $m in [0-9]*" "*) m=${m#* } ;; esac
  case $m in *"; cd "*) m="cd ${m#*; cd }" ;; esac
  local verb=${m%% *} rest=""
  [ "$m" = "$verb" ] || rest=${m#* }
  case $verb in
    cd)      ya emit cd "$(_unq "$rest")" ;;
    select)  ya emit reveal "$(_unq "$rest")" ;;
    open)    ya emit open ;;
    echo)    printf '%s\n' "$rest"; command -v notify-send >/dev/null && notify-send -a yazi "$rest" || true ;;
    reload) ya emit plugin git-branch 2>/dev/null || true ;;  # files refresh by themselves
    clear|unselect|set|updir) : ;;
    compress_run|video_gif_run|img_run)                   # prompt step -> background worker
      background "$verb:${rest// /:}" ;;
    *) : ;;
  esac
}

# ── fzf_bookmark ────────────────────────────────────────────────
fzf_bookmark() {
    sel=$(
        for d in \
            "$HOME" "$HOME/.config" "$HOME/Downloads" "$HOME/Documents" \
            "$HOME/Projects" "$HOME/Scripts" "$HOME/Pictures" "$HOME/Music" \
            "$HOME/Videos" "$HOME/Github" "$HOME/.local/scripts" \
            "$HOME/Applications" "$HOME/Archives" "$HOME/Code" "$HOME/Bin" \
            "$HOME/Diffs" "$HOME/Img" "$HOME/Macros" "$HOME/Virt" "$HOME/Other"
        do
            [ -d "$d" ] && printf '%s\n' "$d"
        done | fzf --reverse --prompt='Jump > ' \
            --preview 'eza -alF --group-directories-first --color=always --icons=always {}' \
            --preview-window 'right:50%:wrap'
    )
    [ -n "$sel" ] && lf -remote "send $id cd \"$sel\""
}

# ── media ───────────────────────────────────────────────────────
media() {
    base="/run/media/$USER"
    set -- "$base"/*/
    if [ ! -d "$1" ]; then
        echo "No media mounted."
        exit 0
    fi
    # One device: go straight into it. Several: show the list.
    if [ $# -eq 1 ]; then
        target=${1%/}
    else
        target=$base
    fi
    esc=$(printf '%s' "$target" | sed 's/\\/\\\\/g; s/"/\\"/g')
    lf -remote "send $id cd \"$esc\""
}

# ── mkscr ───────────────────────────────────────────────────────
mkscr() {
    printf " Script name: "
    read -r name
    [ -n "$name" ] || exit 0
    printf " Language (bash/py) [bash]: "
    read -r lang
    printf " Template (basic/adv) [basic]: "
    read -r tmpl

    case "$lang" in
        py|python|python3) l=py ;;
        *)                 l=bash ;;
    esac
    case "$tmpl" in
        a|adv|advanced) t=-a ;;
        *)              t=-b ;;
    esac

    [ -e "$HOME/Scripts/$name" ] && existed=true || existed=false
    if out=$(mkscript -n -l "$l" "$t" "$name" 2>&1); then
        $existed || log_undo mkscr "$HOME/Scripts/$name"
        lf -remote "send $id cd '~/Scripts/'"
    else
        printf '%s\n' "$out" | tail -n 1
        exit 1
    fi
}

# ── mkproj ──────────────────────────────────────────────────────
mkproj() {
    printf " Project name: "
    read -r name
    [ -n "$name" ] || exit 0
    printf " Language (sh/py/lua/nvim/c/cpp/rs/go/zig/ino): "
    read -r lang
    [ -n "$lang" ] || exit 0
    printf " Build system (make/just/sh, blank = default): "
    read -r bs

    if out=$(projtool mkproj -n "$name" -l "$lang" -y ${bs:+-B "$bs"} 2>&1); then
        lf -remote "send $id cd \"$HOME/Projects/$name\""
    else
        printf '%s\n' "$out" | tail -n 1 | sed 's/\x1b\[[0-9;]*m//g'
        exit 1
    fi
}

# ── trash-list ──────────────────────────────────────────────────
trash_list() {
    trash-list | ${PAGER:-less}
}

# ── trash-restore ───────────────────────────────────────────────
trash_restore() {
    clear
    trash-restore
    lf -remote "send $id reload"
}

# ── trash-empty ─────────────────────────────────────────────────
trash_empty() {
    trash-empty
}

# ── chmod ───────────────────────────────────────────────────────
chmod() {
  printf " Chmod bits: "
  read -r bits
  [ -z "$bits" ] && exit
  # Preview the result on a scratch copy of the mode before touching the file
  scratch=$(mktemp)
  command chmod --reference="$f" -- "$scratch"
  if ! command chmod "$bits" -- "$scratch" 2>/dev/null; then
    rm -f "$scratch"
    echo "Invalid mode: $bits"
    exit 1
  fi
  before=$(stat -c %A -- "$f")
  after=$(stat -c %A -- "$scratch")
  rm -f "$scratch"
  printf " %s -> %s  apply? [y/N] " "${before#?}" "${after#?}"
  read -r ans
  case "$ans" in
    y|Y|yes) ;;
    *) echo "Cancelled"; exit 0 ;;
  esac
  oldperms=$(stat -c %a -- "$f")
  command chmod "$bits" "$f"
  log_undo chmod "$oldperms" "$f"
  lf -remote 'send reload'
}

# ── extract ─────────────────────────────────────────────────────
extract() {
  failed=
  before=$(mktemp)
  ls -A > "$before"
  for f in $fx; do
    if ! out=$(archives extract "$f" 2>&1); then
      failed=$(printf '%s\n' "$out" | grep '^Error' | tail -n 1 || true)
      [ -n "$failed" ] || failed="Extract failed: ${f##*/}"
    fi
  done
  new=$(ls -A | grep -vxFf "$before" || true)
  rm -f "$before"
  if [ -n "$new" ]; then
    set -f; paths=()
    for n in $new; do paths+=("$PWD/$n"); done
    log_undo extract "${paths[@]}"
  fi
  lf -remote 'send reload'
  [ -z "$failed" ] || echo "$failed"
}

# ── archive ─────────────────────────────────────────────────────
archive() {
  printf " Archive name (.tar.gz/.zip/.rar): "
  read -r out
  [ -n "$out" ] || exit 0
  # Pass bare names (we are in the same directory) so the archive does not
  # store the full /home/... path of every member
  set -f
  names=$(printf '%s\n' "$fx" | sed 's|.*/||')
  if ! msg=$(archives archive "$out" $names 2>&1); then
    err=$(printf '%s\n' "$msg" | grep '^Error' | tail -n 1 || true)
    echo "${err:-Archive failed}"
    exit 1
  fi
  case "$out" in /*) path=$out ;; *) path="$PWD/$out" ;; esac
  log_undo archive "$path"
  lf -remote 'send reload'
}

# ── extract_audio ───────────────────────────────────────────────
extract_audio() {
    set -f
    dest=${XDG_MUSIC_DIR:-$HOME/Music}
    okf=$(mktemp); skf=$(mktemp); erf=$(mktemp)
    trap 'rm -f "$okf" "$skf" "$erf"' EXIT

    is_video() {
        case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
            *.mp4|*.mkv|*.webm|*.mov|*.avi|*.m4v|*.flv|*.wmv) return 0 ;;
            *) return 1 ;;
        esac
    }
    report() {
        cnt=$(wc -l < "$2")
        [ "$cnt" -gt 0 ] || return 0
        if command -v notify-send >/dev/null 2>&1; then
            notify-send "$1 ($cnt)" "$(cat "$2")"
        fi
    }

    total=0
    for src in $fx; do
        is_video "$src" && total=$((total + 1))
    done
    [ "$total" -gt 0 ] || { lf -remote "send $id echo No video selected"; exit 0; }
    mkdir -p -- "$dest"

    i=0
    for src in $fx; do
        is_video "$src" || continue
        i=$((i + 1))
        name=${src##*/}
        lf -remote "send $id echo Extracting audio $i/$total"

        # ffmpeg would fail on a video without audio; check first
        if [ -z "$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_type -of csv=p=0 -i "$src" 2>/dev/null)" ]; then
            printf '%s\n' "$name" >> "$skf"
            continue
        fi

        stem=${name%.*}
        out="$dest/$stem.mp3"
        n=1
        while [ -e "$out" ]; do
            out="$dest/${stem}_$n.mp3"
            n=$((n + 1))
        done

        # Write to .part first so a failed run never leaves a broken mp3 behind
        if ffmpeg -nostdin -loglevel error -i "$src" -vn -map a:0 -c:a libmp3lame -q:a 2 -f mp3 "$out.part"; then
            mv -- "$out.part" "$out"
            log_undo convert "$out"
            printf '%s\n' "$name" >> "$okf"
            if [ "${1:-}" = delete ]; then
                if trash-put -- "$src"; then log_undo trash "$src"; fi
            fi
        else
            rm -f -- "$out.part"
            printf '%s\n' "$name" >> "$erf"
        fi
    done

    report "Audio extracted" "$okf"
    report "No audio stream" "$skf"
    report "Extraction failed" "$erf"
    lf -remote "send $id reload"
    lf -remote "send $id echo Audio extraction finished"
}

# ── compress_video ──────────────────────────────────────────────
compress_video() {
    printf " CRF 18-51, lower = better quality (default 28): "
    read -r crf
    case "$crf" in
        ''|*[!0-9]*) crf=28 ;;
    esac
    [ "$crf" -lt 18 ] && crf=18
    [ "$crf" -gt 51 ] && crf=51
    lf -remote "send $id compress_run $crf"
}

# ── compress_run ────────────────────────────────────────────────
compress_run() {
    set -f
    crf=${1:-28}
    okf=$(mktemp); nsf=$(mktemp); erf=$(mktemp)
    trap 'rm -f "$okf" "$nsf" "$erf"' EXIT

    is_video() {
        case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
            *.mp4|*.mkv|*.webm|*.mov|*.avi|*.m4v|*.flv|*.wmv) return 0 ;;
            *) return 1 ;;
        esac
    }
    report() {
        cnt=$(wc -l < "$2")
        [ "$cnt" -gt 0 ] || return 0
        body=$(cat "$2")
        [ -z "${3:-}" ] || body=$(printf '%s\n%s' "$3" "$body")
        if command -v notify-send >/dev/null 2>&1; then
            notify-send "$1 ($cnt)" "$body"
        fi
    }

    total=0
    for src in $fx; do
        is_video "$src" && total=$((total + 1))
    done
    [ "$total" -gt 0 ] || { lf -remote "send $id echo No video selected"; exit 0; }

    i=0
    saved=0
    for src in $fx; do
        is_video "$src" || continue
        i=$((i + 1))
        lf -remote "send $id echo Compressing $i/$total (CRF $crf)"

        dir=${src%/*}
        base=${src##*/}
        stem=${base%.*}
        tmp="$dir/.$stem.compressing.mp4"
        final="$dir/$stem.mp4"
        # a.mkv -> a.mp4, but never clobber a different file that already has that name
        [ -e "$final" ] && [ "$final" != "$src" ] && final="$dir/${stem}_x265.mp4"

        # Keep audio the mp4 container accepts as-is, re-encode the rest (opus, vorbis, flac...)
        case "$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 -i "$src" 2>/dev/null | head -n 1)" in
            ''|aac|mp3|ac3|eac3) set -- -c:a copy ;;
            *)                   set -- -c:a aac -b:a 160k ;;
        esac

        if ffmpeg -nostdin -loglevel error -y -i "$src" \
            -map 0:v:0 -map '0:a:0?' -sn \
            -c:v libx265 -crf "$crf" -tag:v hvc1 "$@" \
            -movflags +faststart -f mp4 "$tmp"; then
            old=$(stat -c %s -- "$src")
            new=$(stat -c %s -- "$tmp")
            if [ "$new" -lt "$old" ]; then
                mv -f -- "$tmp" "$final"
                [ "$final" = "$src" ] || rm -f -- "$src"
                saved=$((saved + old - new))
                printf '%s\n' "$base" >> "$okf"
            else
                rm -f -- "$tmp"
                printf '%s\n' "$base" >> "$nsf"
            fi
        else
            rm -f -- "$tmp"
            printf '%s\n' "$base" >> "$erf"
        fi
    done

    report "Compressed videos" "$okf" "Saved $(numfmt --to=iec "$saved")"
    report "Not smaller, kept original" "$nsf"
    report "Compression failed" "$erf"
    lf -remote "send $id reload"
    lf -remote "send $id echo Compression finished"
}

# ── video_gif ───────────────────────────────────────────────────
video_gif() {
    printf " Width in px (default 480): "
    read -r w
    case "$w" in ''|*[!0-9]*) w=480 ;; esac
    [ "$w" -lt 16 ] && w=16
    printf " Frame rate 1-30 (default 12): "
    read -r fps
    case "$fps" in ''|*[!0-9]*) fps=12 ;; esac
    [ "$fps" -lt 1 ] && fps=1
    [ "$fps" -gt 30 ] && fps=30
    printf " Seconds to convert from the start (default 10): "
    read -r secs
    case "$secs" in ''|*[!0-9]*) secs=10 ;; esac
    [ "$secs" -lt 1 ] && secs=1
    lf -remote "send $id video_gif_run $w $fps $secs"
}

# ── video_gif_run ───────────────────────────────────────────────
video_gif_run() {
    set -f
    w=${1:-480}
    fps=${2:-12}
    secs=${3:-10}
    okf=$(mktemp); erf=$(mktemp)
    trap 'rm -f "$okf" "$erf"' EXIT

    is_video() {
        case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
            *.mp4|*.mkv|*.webm|*.mov|*.avi|*.m4v|*.flv|*.wmv) return 0 ;;
            *) return 1 ;;
        esac
    }
    report() {
        cnt=$(wc -l < "$2")
        [ "$cnt" -gt 0 ] || return 0
        if command -v notify-send >/dev/null 2>&1; then
            notify-send "$1 ($cnt)" "$(cat "$2")"
        fi
    }

    total=0
    for src in $fx; do
        is_video "$src" && total=$((total + 1))
    done
    [ "$total" -gt 0 ] || { lf -remote "send $id echo No video selected"; exit 0; }

    i=0
    for src in $fx; do
        is_video "$src" || continue
        i=$((i + 1))
        lf -remote "send $id echo Making gif $i/$total"

        dir=${src%/*}
        name=${src##*/}
        stem=${name%.*}
        out="$dir/$stem.gif"
        n=1
        while [ -e "$out" ]; do
            out="$dir/${stem}_$n.gif"
            n=$((n + 1))
        done

        # Write to .part first so a failed run never leaves a broken gif behind
        if ffmpeg -nostdin -loglevel error -t "$secs" -i "$src" \
            -vf "fps=$fps,scale=min($w\,iw):-1:flags=lanczos,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5" \
            -loop 0 -f gif "$out.part"; then
            mv -- "$out.part" "$out"
            log_undo convert "$out"
            printf '%s\n' "${out##*/}" >> "$okf"
        else
            rm -f -- "$out.part"
            printf '%s\n' "$name" >> "$erf"
        fi
    done

    report "Gifs created" "$okf"
    report "Gif failed" "$erf"
    lf -remote "send $id reload"
    lf -remote "send $id echo Gif conversion finished"
}

# ── img_convert ─────────────────────────────────────────────────
img_convert() {
    printf " Convert to (png/jpg/webp/avif/gif/bmp/tiff/ico) [png]: "
    read -r fmt
    fmt=$(printf '%s' "${fmt:-png}" | tr 'A-Z' 'a-z' | sed 's/^\.//')
    case "$fmt" in
        jpeg) fmt=jpg ;;
        tif)  fmt=tiff ;;
    esac
    case "$fmt" in
        png|jpg|webp|avif|gif|bmp|tiff|ico) ;;
        *) echo "Unsupported format: $fmt"; exit 1 ;;
    esac
    lf -remote "send $id img_run convert $fmt"
}

# ── img_resize ──────────────────────────────────────────────────
img_resize() {
    printf " Size (50%%, 1280x, x720, 800x600, add ! to force) [50%%]: "
    read -r geo
    geo=${geo:-50%}
    case "$geo" in
        *[!0-9x%\!^\<\>]*) echo "Invalid size: $geo"; exit 1 ;;
    esac
    lf -remote "send $id img_run resize $geo"
}

# ── img_rotate ──────────────────────────────────────────────────
img_rotate() {
    printf " Rotate (r = 90 right, l = 90 left, f = 180, a = auto-orient) [r]: "
    read -r choice
    case "${choice:-r}" in
        r|R) arg=90 ;;
        l|L) arg=270 ;;
        f|F) arg=180 ;;
        a|A) arg=auto ;;
        *)   echo "Invalid choice: $choice"; exit 1 ;;
    esac
    lf -remote "send $id img_run rotate $arg"
}

# ── img_compress ────────────────────────────────────────────────
img_compress() {
    printf " Quality 1-100, lower = smaller (default 80): "
    read -r q
    case "$q" in ''|*[!0-9]*) q=80 ;; esac
    [ "$q" -lt 1 ] && q=1
    [ "$q" -gt 100 ] && q=100
    lf -remote "send $id img_run compress $q"
}

# ── img_colorspace ──────────────────────────────────────────────
img_colorspace() {
    printf " Colour space (gray/srgb/cmyk/lab/hsl/hsb/hwb/xyz/ycbcr) [gray]: "
    read -r cs
    cs=$(printf '%s' "${cs:-gray}" | tr 'A-Z' 'a-z')
    case "$cs" in
        gray|grey|g) arg=Gray ;;
        srgb)        arg=sRGB ;;
        cmyk)        arg=CMYK ;;
        lab)         arg=Lab ;;
        hsl)         arg=HSL ;;
        hsb)         arg=HSB ;;
        hwb)         arg=HWB ;;
        xyz)         arg=XYZ ;;
        ycbcr)       arg=YCbCr ;;
        *) echo "Unsupported colour space: $cs"; exit 1 ;;
    esac
    lf -remote "send $id img_run colorspace $arg"
}

# ── img_run ─────────────────────────────────────────────────────
img_run() {
    set -f
    op=${1:-}
    arg=${2:-}
    okf=$(mktemp); skf=$(mktemp); erf=$(mktemp)
    trap 'rm -f "$okf" "$skf" "$erf"' EXIT

    command -v magick >/dev/null 2>&1 || { lf -remote "send $id echo magick not found, install imagemagick"; exit 1; }
    case "$op" in
        convert|resize|rotate|strip|compress|colorspace|monochrome) ;;
        *) lf -remote "send $id echo Unknown image operation: $op"; exit 1 ;;
    esac
    case "$op" in
        resize)   suffix=_resized ;;
        rotate)   case "$arg" in auto) suffix=_oriented ;; *) suffix=_rot$arg ;; esac ;;
        strip)    suffix=_clean ;;
        compress) suffix=_small ;;
        colorspace) suffix=_$(printf '%s' "$arg" | tr 'A-Z' 'a-z') ;;
        monochrome) suffix=_mono ;;
        *)        suffix= ;;
    esac

    is_image() {
        case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
            *.jpg|*.jpeg|*.png|*.gif|*.webp|*.bmp|*.tif|*.tiff|*.avif|*.heic|*.heif|*.ico) return 0 ;;
            *) return 1 ;;
        esac
    }
    report() {
        cnt=$(wc -l < "$2")
        [ "$cnt" -gt 0 ] || return 0
        body=$(cat "$2")
        [ -z "${3:-}" ] || body=$(printf '%s\n%s' "$3" "$body")
        if command -v notify-send >/dev/null 2>&1; then
            notify-send "$1 ($cnt)" "$body"
        fi
    }

    total=0
    for src in $fx; do
        is_image "$src" && total=$((total + 1))
    done
    [ "$total" -gt 0 ] || { lf -remote "send $id echo No image selected"; exit 0; }

    i=0
    saved=0
    for src in $fx; do
        is_image "$src" || continue
        i=$((i + 1))
        lf -remote "send $id echo Image $op $i/$total"

        dir=${src%/*}
        name=${src##*/}
        stem=${name%.*}
        sext=$(printf '%s' "${name##*.}" | tr 'A-Z' 'a-z')
        case "$sext" in
            jpeg) norm=jpg ;;
            tif)  norm=tiff ;;
            heif) norm=heic ;;
            *)    norm=$sext ;;
        esac

        if [ "$op" = convert ]; then ext=$arg; else ext=$sext; fi
        if [ "$op" = convert ] && [ "$ext" = "$norm" ]; then
            printf '%s\n' "$name" >> "$skf"
            continue
        fi

        # First frame only, unless the result can be animated (gif/webp)
        frames='[0]'
        case "$ext" in gif|webp) frames= ;; esac
        set -- "$src$frames"
        if [ -z "$frames" ]; then
            set -- "$@" -coalesce
        fi
        set -- "$@" -auto-orient

        case "$op" in
            convert)
                case "$ext" in
                    jpg) set -- "$@" -background white -alpha remove -alpha off ;;
                    ico) set -- "$@" -resize '256x256>' -define icon:auto-resize=256,128,64,48,32,16 ;;
                esac
                ;;
            resize) set -- "$@" -resize "$arg" ;;
            rotate)
                case "$arg" in
                    auto) ;;
                    *)    set -- "$@" -rotate "$arg" ;;
                esac
                ;;
            strip) set -- "$@" -strip ;;
            colorspace) set -- "$@" -colorspace "$arg" ;;
            monochrome) set -- "$@" -monochrome ;;
            compress)
                # PNG is lossless, so quality does not apply: use maximum compression
                case "$ext" in
                    png) set -- "$@" -strip -define png:compression-level=9 ;;
                    *)   set -- "$@" -strip -quality "$arg" ;;
                esac
                ;;
        esac
        if [ "$ext" = gif ] && [ -z "$frames" ]; then
            set -- "$@" -layers Optimize
        fi

        # Write to a hidden temp file first so a failed run never leaves a broken image behind
        tmp="$dir/.$stem.lfimg.$ext"
        if magick "$@" "$tmp" 2>/dev/null; then
            if [ "$op" = compress ]; then
                old=$(stat -c %s -- "$src")
                new=$(stat -c %s -- "$tmp")
                if [ "$new" -ge "$old" ]; then
                    rm -f -- "$tmp"
                    printf '%s\n' "$name" >> "$skf"
                    continue
                fi
                saved=$((saved + old - new))
            fi
            out="$dir/$stem$suffix.$ext"
            n=1
            while [ -e "$out" ]; do
                out="$dir/$stem${suffix}_$n.$ext"
                n=$((n + 1))
            done
            mv -- "$tmp" "$out"
            log_undo convert "$out"
            printf '%s\n' "${out##*/}" >> "$okf"
        else
            rm -f -- "$tmp"
            printf '%s\n' "$name" >> "$erf"
        fi
    done

    extra=
    [ "$op" != compress ] || extra="Saved $(numfmt --to=iec "$saved")"
    report "Images: $op" "$okf" "$extra"
    report "Skipped, nothing to do" "$skf"
    report "Image $op failed" "$erf"
    lf -remote "send $id reload"
    lf -remote "send $id echo Image $op finished"
}

# ── img_pdf ─────────────────────────────────────────────────────
img_pdf() {
    set -f
    command -v magick >/dev/null 2>&1 || { echo "magick not found, install imagemagick"; exit 1; }
    printf " PDF name [images.pdf]: "
    read -r name
    name=${name:-images.pdf}
    case "$name" in
        */*) echo "Invalid name: $name"; exit 1 ;;
        *.pdf) ;;
        *) name=$name.pdf ;;
    esac
    if [ -e "$name" ]; then
        echo "Target exists: $name"
        exit 1
    fi

    set --
    for p in $fx; do
        case "$(printf '%s' "$p" | tr 'A-Z' 'a-z')" in
            *.jpg|*.jpeg|*.png|*.gif|*.webp|*.bmp|*.tif|*.tiff|*.avif|*.heic|*.heif)
                set -- "$@" "${p}[0]" ;;
        esac
    done
    [ $# -gt 0 ] || { echo "No image selected"; exit 0; }

    if err=$(magick "$@" -auto-orient "$name" 2>&1); then
        log_undo convert "$PWD/$name"
        lf -remote "send $id reload"
        lf -remote "send $id select \"$PWD/$name\""
    else
        rm -f -- "$name"
        printf '%s\n' "$err" | head -n 1
        exit 1
    fi
}

# ── pdf_merge ───────────────────────────────────────────────────
pdf_merge() {
    set -f
    command -v pdfunite >/dev/null 2>&1 || { echo "pdfunite not found, install poppler"; exit 1; }
    printf " Merged PDF name [merged.pdf]: "
    read -r name
    name=${name:-merged.pdf}
    case "$name" in
        */*) echo "Invalid name: $name"; exit 1 ;;
        *.pdf) ;;
        *) name=$name.pdf ;;
    esac
    if [ -e "$name" ]; then
        echo "Target exists: $name"
        exit 1
    fi

    set --
    for p in $fx; do
        case "$(printf '%s' "$p" | tr 'A-Z' 'a-z')" in
            *.pdf) set -- "$@" "$p" ;;
        esac
    done
    [ $# -ge 2 ] || { echo "Select at least two PDFs"; exit 1; }

    if err=$(pdfunite "$@" "$name" 2>&1); then
        log_undo convert "$PWD/$name"
        lf -remote "send $id reload"
        lf -remote "send $id select \"$PWD/$name\""
    else
        rm -f -- "$name"
        printf '%s\n' "$err" | head -n 1
        exit 1
    fi
}

# ── burn ────────────────────────────────────────────────────────
burn() {
    echo "󰈸 Burning ISO: $f"
    caligula burn "$f"
}

# ── drag ────────────────────────────────────────────────────────
drag() {
  dragon-drop -a -x -T $fx
}

# ── scp ─────────────────────────────────────────────────────────
scp() {
  clear
  read -rp " Port (default 22): " port
  port="${port:-22}"
  read -rp " Host (user@host:/path): " host
  [ -z "$host" ] && exit
  if [ -n "$fx" ]; then
    printf '%s\n' "$fx" | xargs -d '\n' -I{} scp -P "$port" "{}" "$host"
  else
    command scp -P "$port" "$f" "$host"
  fi
}

# ── git_branch ──────────────────────────────────────────────────
git_branch() {
    branch=$(
        {
            git for-each-ref --format='%(refname)' refs/heads | sed 's#^refs/heads/##'
            git for-each-ref --format='%(refname)' refs/remotes | sed 's#^refs/remotes/[^/]*/##'
        } | grep -vx 'HEAD' | awk '!seen[$0]++' |
            fzf --reverse --prompt='Branch > ' \
                --preview 'git log --oneline --color=always -n 15 {} -- 2>/dev/null'
    )
    [ -n "$branch" ] || exit 0
    if ! git switch "$branch"; then
        printf "Press Enter to continue..."
        read -r _
        exit 1
    fi
    pwd_shell="$(pwd | sed 's/\\/\\\\/g;s/"/\\"/g')"
    lf -remote "send $id updir; cd \"$pwd_shell\""
}

# ── git_add ─────────────────────────────────────────────────────
git_add() {
    git add -- $fx 2>&1 | tail -n 1
    lf -remote "send $id reload"
}

# ── git_unstage ─────────────────────────────────────────────────
git_unstage() {
    git restore --staged -- $fx 2>&1 | tail -n 1
    lf -remote "send $id reload"
}

# ── git_commit ──────────────────────────────────────────────────
git_commit() {
    printf " Commit message: "
    read -r msg
    [ -n "$msg" ] || exit 0
    git commit -m "$msg" 2>&1 | head -n 1
    lf -remote "send $id reload"
}

# ── git_pull ────────────────────────────────────────────────────
git_pull() {
    git pull 2>&1 | tail -n 1
    lf -remote "send $id reload"
}

# ── git_push ────────────────────────────────────────────────────
git_push() {
    git push 2>&1 | tail -n 1
}

# ── git_discard ─────────────────────────────────────────────────
git_discard() {
    git restore -- $fx 2>&1 | tail -n 1
    lf -remote "send $id reload"
}

# ── git_diff ────────────────────────────────────────────────────
git_diff() {
    git diff --color=always HEAD -- "$f" | less -R
}

# ── git_log ─────────────────────────────────────────────────────
git_log() {
    git log --oneline --graph --decorate --color=always | less -R
}

# ── git_status ──────────────────────────────────────────────────
git_status() {
    git -c color.status=always status -sb | less -R
}

# ── git_stash ───────────────────────────────────────────────────
git_stash() {
    git stash 2>&1 | head -n 1
    lf -remote "send $id reload"
}

# ── git_stash_pop ───────────────────────────────────────────────
git_stash_pop() {
    git stash pop 2>&1 | tail -n 1
    lf -remote "send $id reload"
}

# ── git_blame ───────────────────────────────────────────────────
git_blame() {
    git blame -- "$f" | less
}

# ── yank ────────────────────────────────────────────────────────
yank() {
    command -v wl-copy >/dev/null 2>&1 || command -v xclip >/dev/null 2>&1 || {
        echo "No clipboard tool (wl-copy/xclip) found."
        exit 1
    }
    clip() {
        if command -v wl-copy >/dev/null 2>&1; then
            wl-copy >/dev/null 2>&1
        else
            xclip -selection clipboard >/dev/null 2>&1
        fi
    }
    what="${1:-path}"
    case "$what" in
        path) printf '%s' "$fx" | clip ;;
        name) printf '%s' "$fx" | sed 's|.*/||' | clip ;;
        dir)  printf '%s' "$PWD" | clip ;;
        content)
            [ -f "$f" ] || { echo "Not a file."; exit 1; }
            case "$(file --mime-type -Lb -- "$f")" in
                text/*|application/json|application/xml) ;;
                *) echo "Not a text file."; exit 1 ;;
            esac
            [ "$(stat -c %s -- "$f")" -le 1048576 ] || { echo "File is over 1 MiB."; exit 1; }
            clip < "$f"
            ;;
        image)
            [ -f "$f" ] || { echo "Not a file."; exit 1; }
            mime=$(file --mime-type -Lb -- "$f")
            case "$mime" in image/*) ;; *) echo "Not an image."; exit 1 ;; esac
            # Most apps only accept png from the clipboard, so convert anything else
            png=$(mktemp --suffix=.png)
            trap 'rm -f "$png"' EXIT
            if [ "$mime" = image/png ]; then
                cp -- "$f" "$png"
            else
                command -v magick >/dev/null 2>&1 || { echo "magick not found, install imagemagick"; exit 1; }
                magick "${f}[0]" -auto-orient "$png" 2>/dev/null || { echo "Conversion failed."; exit 1; }
            fi
            if command -v wl-copy >/dev/null 2>&1; then
                wl-copy --type image/png < "$png" >/dev/null 2>&1
            else
                xclip -selection clipboard -t image/png -i "$png" >/dev/null 2>&1
            fi
            ;;
        *) echo "usage: yank path|name|dir|content|image"; exit 1 ;;
    esac
    echo "Copied $what to clipboard"
}

# ── duplicate ───────────────────────────────────────────────────
duplicate() {
    for src in $fx; do
        dir=$(dirname -- "$src")
        base=$(basename -- "$src")
        stem=$base
        ext=
        if [ ! -d "$src" ]; then
            case "$base" in
                .*.*|[!.]*.*) stem=${base%.*}; ext=.${base##*.} ;;
            esac
        fi
        target="$dir/${stem}_copy$ext"
        n=1
        while [ -e "$target" ]; do
            target="$dir/${stem}_copy$n$ext"
            n=$((n + 1))
        done
        cp -r -- "$src" "$target"
        log_undo duplicate "$target"
    done
    lf -remote "send $id reload"
}

# ── fzf_cd ──────────────────────────────────────────────────────
fzf_cd() {
    res=$(fd --type d --hidden --exclude .git . 2>/dev/null |
        fzf --reverse --prompt='cd > ' \
            --preview 'eza -a --tree --level=1 --group-directories-first --color=always --icons {} 2>/dev/null')
    [ -n "$res" ] || exit 0
    esc=$(printf '%s' "$res" | sed 's/\\/\\\\/g; s/"/\\"/g')
    lf -remote "send $id cd \"$esc\""
}

# ── fzf_recent ──────────────────────────────────────────────────
fzf_recent() {
    res=$(fd --type f --hidden --exclude .git --changed-within 7d . 2>/dev/null |
        fzf --reverse --prompt='Recent > ' \
            --preview 'bat --color=always --style=numbers --line-range=:100 {} 2>/dev/null || cat {}')
    [ -n "$res" ] || exit 0
    abs="$PWD/$res"
    esc_dir=$(dirname -- "$abs" | sed 's/\\/\\\\/g; s/"/\\"/g')
    esc_abs=$(printf '%s' "$abs" | sed 's/\\/\\\\/g; s/"/\\"/g')
    lf -remote "send $id cd \"$esc_dir\""
    lf -remote "send $id select \"$esc_abs\""
}

# ── mount_dev ───────────────────────────────────────────────────
mount_dev() {
    dev=$(lsblk -prnl -o NAME,FSTYPE,MOUNTPOINT,SIZE,LABEL |
        awk -F'[ ]' '$2 != "" && $3 == "" && $2 !~ /^(swap|LVM2_member|crypto_LUKS)$/ {printf "%s\t%s\t%s\t%s\n", $1, $4, $2, $5}' |
        fzf --reverse --prompt='Mount > ' | cut -f1)
    [ -n "$dev" ] || exit 0
    if ! out=$(udisksctl mount -b "$dev" 2>&1); then
        printf '%s\n' "$out"
        printf "Press Enter to continue..."
        read -r _
        exit 1
    fi
    mnt=${out##* at }
    mnt=${mnt%.}
    esc=$(printf '%s' "$mnt" | sed 's/\\/\\\\/g; s/"/\\"/g')
    lf -remote "send $id cd \"$esc\""
}

# ── umount_dev ──────────────────────────────────────────────────
umount_dev() {
    dev=$(lsblk -prnl -o NAME,FSTYPE,MOUNTPOINT,SIZE,LABEL |
        awk -F'[ ]' '$3 ~ /^\/run\/media\// {printf "%s\t%s\t%s\n", $1, $4, $3}' |
        fzf --reverse --prompt='Unmount > ' | cut -f1)
    [ -n "$dev" ] || exit 0
    mnt=$(findmnt -no TARGET "$dev" | head -n 1)
    case "$PWD/" in
        "$mnt"/*) lf -remote "send $id cd ~"; sleep 0.3 ;;
    esac
    if out=$(udisksctl unmount -b "$dev" 2>&1); then
        lf -remote "send $id echo \"Unmounted $dev\""
    else
        printf '%s\n' "$out"
        printf "Press Enter to continue..."
        read -r _
        exit 1
    fi
}

# ── term ────────────────────────────────────────────────────────
term() {
    setsid -f ${TERMINAL:-st} >/dev/null 2>&1
}

# ── checksum ────────────────────────────────────────────────────
checksum() {
    command -v wl-copy >/dev/null 2>&1 || command -v xclip >/dev/null 2>&1 || {
        echo "No clipboard tool (wl-copy/xclip) found."
        exit 1
    }
    out=$(sha256sum -- $fx 2>&1) || { printf '%s\n' "$out" | head -n 1; exit 1; }
    if [ "$(printf '%s\n' "$fx" | wc -l)" -eq 1 ]; then
        text=${out%% *}
    else
        text=$out
    fi
    if command -v wl-copy >/dev/null 2>&1; then
        printf '%s' "$text" | wl-copy >/dev/null 2>&1
    else
        printf '%s' "$text" | xclip -selection clipboard >/dev/null 2>&1
    fi
    echo "sha256 copied: ${out%% *}"
}

# ── du_sort ─────────────────────────────────────────────────────
du_sort() {
    clear
    echo "Calculating disk usage for: $PWD"
    du -h --max-depth=1 2>/dev/null | sort -hr | ${PAGER:-less}
}

# ── fzf_filter ──────────────────────────────────────────────────
fzf_filter() {
    printf " Extension (blank = any): "
    read -r ext
    printf " Size, e.g. +10M or -500k (blank = any): "
    read -r size
    printf " Modified within, e.g. 2d, 3h, 1w (blank = any): "
    read -r age

    set --
    [ -z "$ext" ]  || set -- "$@" -e "${ext#.}"
    [ -z "$size" ] || set -- "$@" --size "$size"
    [ -z "$age" ]  || set -- "$@" --changed-within "$age"

    res=$(fd --type f --hidden --exclude .git "$@" . 2>/dev/null |
        fzf --reverse --prompt='Filter > ' \
            --preview 'bat --color=always --style=numbers --line-range=:100 {} 2>/dev/null || cat {}') || true
    [ -n "$res" ] || exit 0
    abs="$PWD/$res"
    esc_dir=$(dirname -- "$abs" | sed 's/\\/\\\\/g; s/"/\\"/g')
    esc_abs=$(printf '%s' "$abs" | sed 's/\\/\\\\/g; s/"/\\"/g')
    lf -remote "send $id cd \"$esc_dir\""
    lf -remote "send $id select \"$esc_abs\""
}

# ── find_dupes ──────────────────────────────────────────────────
find_dupes() {
    clear
    echo "Scanning $PWD for duplicates..."
    find . -type f -size +0 -not -path '*/.git/*' -printf '%s\t%p\n' |
        sort -n |
        awk -F'\t' '
            $1 == prev { if (!shown) { print prevline; shown = 1 } print $0; next }
            { shown = 0; prev = $1; prevline = $0 }
        ' |
        cut -f2- | tr '\n' '\0' |
        xargs -0 -r sha256sum 2>/dev/null |
        sort | uniq -w64 -D > /tmp/lf_dupes_$USER
    if [ -s /tmp/lf_dupes_$USER ]; then
        echo "Groups of identical files (same hash = same content):" | cat - /tmp/lf_dupes_$USER | ${PAGER:-less}
    else
        printf "No duplicates found. Press Enter to continue..."
        read -r _
    fi
    rm -f /tmp/lf_dupes_$USER
}

# ── compare ─────────────────────────────────────────────────────
compare() {
    n=$(printf '%s\n' "$fx" | grep -c . || true)
    if [ "$n" -ne 2 ]; then
        printf "Select exactly two files first (space). Press Enter to continue..."
        read -r _
        exit 0
    fi
    a=$(printf '%s\n' "$fx" | sed -n 1p)
    b=$(printf '%s\n' "$fx" | sed -n 2p)
    nvim -d -- "$a" "$b"
}

# ── dua ─────────────────────────────────────────────────────────
dua() {
    if type -P dua >/dev/null 2>&1; then
        command dua interactive "$PWD"
    elif command -v dust >/dev/null 2>&1; then
        dust -r "$PWD" | ${PAGER:-less -R}
    else
        du -h --max-depth=1 2>/dev/null | sort -hr | ${PAGER:-less}
    fi
}

# ── rsync ───────────────────────────────────────────────────────
rsync() {
    set -f
    printf " Destination (dir or user@host:/path): "
    IFS= read -r dest
    [ -n "$dest" ] || exit 0

    # -s keeps spaces in remote paths intact
    set -- -ahs --partial-dir=.rsync-partial

    case "$dest" in
        *:*)
            set -- "$@" -z
            printf " SSH port (blank = ssh default): "
            read -r port
            case "$port" in
                '') ;;
                *[!0-9]*) echo "Invalid port: $port"; exit 1 ;;
                *) set -- "$@" -e "ssh -p $port" ;;
            esac
            ;;
        "~"|"~/"*) dest=$HOME${dest#"~"} ;;
    esac

    # Always treat the destination as a directory ("host:" already means remote home)
    case "$dest" in
        */|*:) ;;
        *) dest=$dest/ ;;
    esac

    for src in $fx; do
        set -- "$@" "$src"
    done

    changes=$(command rsync --dry-run --itemize-changes "$@" "$dest")
    [ -n "$changes" ] || { echo "Already up to date."; exit 0; }
    printf '%s\n' "$changes" | ${PAGER:-less}

    printf " Sync to %s? [y/N] " "$dest"
    read -r ans
    case "$ans" in
        y|Y|yes) ;;
        *) echo "Cancelled"; exit 0 ;;
    esac

    command rsync --info=progress2 "$@" "$dest"
    lf -remote "send $id reload"
}

# ── mkdir / mkfile (logged for undo) ────────────────────────────
mkdir_prompt() {
    printf " Directory name: "
    read -r name
    [ -n "$name" ] || exit 0
    [ -e "$name" ] && existed=true || existed=false
    mkdir -pv -- "$name"
    case "$name" in /*) path=$name ;; *) path="$PWD/$name" ;; esac
    $existed || log_undo mkdir "$path"
    ya emit reveal "$path"
}

mkfile_prompt() {
    printf " File name: "
    read -r name
    [ -n "$name" ] || exit 0
    [ -e "$name" ] && existed=true || existed=false
    touch -- "$name"
    case "$name" in /*) path=$name ;; *) path="$PWD/$name" ;; esac
    $existed || log_undo mkfile "$path"
    ya emit reveal "$path"
}

# ── rename (name or s/pattern/replacement/) ─────────────────────
rename_file() {
    old="$f"
    oldname=$(basename -- "$old")
    dir=$(dirname -- "$old")

    printf " Rename %s\n New name or substitution (s/pattern/replacement/): " "$oldname"
    IFS= read -r input
    [ -n "$input" ] || exit 0

    case "$input" in
        s/*)
            if ! newname=$(printf '%s\n' "$oldname" | sed -e "$input"); then
                echo "Invalid substitution."
                exit 1
            fi
            ;;
        *) newname="$input" ;;
    esac

    case "$newname" in
        ""|.|..|*/*) echo "Invalid filename: $newname" >&2; exit 1 ;;
    esac

    [ "$newname" != "$oldname" ] || exit 0
    newpath="$dir/$newname"

    if [ -e "$newpath" ] || [ -L "$newpath" ]; then
        echo "Target exists: $newpath" >&2
        exit 1
    fi

    mv -- "$old" "$newpath"
    log_undo rename "$old" "$newpath"
    ya emit reveal "$newpath"
}

# ── bulk_rename (selection, else every non-hidden file) ─────────
bulk_rename() {
    olds=$(mktemp)
    names=$(mktemp)
    edited=$(mktemp)
    tg=$(mktemp)
    chg=$(mktemp)
    stage=$(mktemp -d "$PWD/.bulk_rename.XXXXXX")

    cleanup() {
        rm -f "$olds" "$names" "$edited" "$tg" "$chg"
        rmdir "$stage" 2>/dev/null || true
    }
    trap cleanup EXIT
    trap 'exit 1' HUP INT TERM

    # Full paths of the files to rename
    if [ "$nargs" -gt 0 ]; then
        printf '%s\n' "$fx"
    else
        find "$PWD" -mindepth 1 -maxdepth 1 ! -name '.*' | sort
    fi > "$olds"

    [ -s "$olds" ] || { echo "Nothing to rename." >&2; exit 1; }

    # The editor shows basenames only
    sed 's|.*/||' "$olds" > "$names"
    cp "$names" "$edited"
    eval "${EDITOR:-nvim} \"\$edited\""

    # Abort if the number of lines changed
    [ "$(wc -l < "$names")" -eq "$(wc -l < "$edited")" ] || {
        echo "Rename aborted: line count changed." >&2
        exit 1
    }

    # Validate names and build full target paths
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        case "$new" in
            ""|.|..|*/*) echo "Invalid filename: $new" >&2; exit 1 ;;
        esac
        printf '%s/%s\n' "${old%/*}" "$new"
    done 3< "$olds" 4< "$edited" > "$tg"

    dup=$(sort "$tg" | uniq -d | head -n 1)
    [ -z "$dup" ] || { echo "Duplicate target: ${dup##*/}" >&2; exit 1; }

    # Find which files are actually changing
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        [ "${old##*/}" = "$new" ] || printf '%s\n' "$old"
    done 3< "$olds" 4< "$edited" > "$chg"

    [ -s "$chg" ] || { echo "No changes."; exit 0; }

    # Reject targets that exist and aren't being moved out of the way
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        [ "${old##*/}" = "$new" ] && continue
        t="${old%/*}/$new"
        if [ -e "$t" ] || [ -L "$t" ]; then
            grep -qxF -- "$t" "$chg" || { echo "Target exists: $t" >&2; exit 1; }
        fi
    done 3< "$olds" 4< "$edited"

    echo "Rename preview:"
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        [ "${old##*/}" = "$new" ] && continue
        printf '  %s  ->  %s\n' "${old##*/}" "$new"
    done 3< "$olds" 4< "$edited"
    printf 'Apply these renames? [y/N] '
    read -r ans
    case "$ans" in
        y|Y|yes) ;;
        *) echo "Rename aborted."; exit 0 ;;
    esac

    # Phase 1: stage changed originals (allows swaps and cycles)
    i=0
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        i=$((i + 1))
        [ "${old##*/}" = "$new" ] || mv -- "$old" "$stage/$i"
    done 3< "$olds" 4< "$edited"

    # Phase 2: move into final names
    i=0
    pairs=()
    while IFS= read -r old <&3 && IFS= read -r new <&4; do
        i=$((i + 1))
        [ "${old##*/}" = "$new" ] && continue
        mv -- "$stage/$i" "${old%/*}/$new" || {
            echo "Move failed; remaining files are in $stage" >&2
            exit 1
        }
        pairs+=("$old" "${old%/*}/$new")
    done 3< "$olds" 4< "$edited"

    log_undo bulk_rename "${pairs[@]}"
    ya emit escape --select
}

# ── symlink the yanked files here (":symlink rel" = relative) ───
symlink() {
    [ "$nargs" -gt 0 ] || { echo "Nothing copied or cut."; exit 1; }
    flags=-s
    [ "${1:-}" != rel ] || flags=-sr
    set -f
    made=()
    for src in $fx; do
        base=$(basename -- "$src")
        target="$PWD/$base"
        n=1
        while [ -e "$target" ] || [ -L "$target" ]; do
            target="$PWD/${base}_$n"
            n=$((n + 1))
        done
        command ln "$flags" -- "$src" "$target"
        made+=("$target")
    done
    for t in "${made[@]}"; do log_undo link "$t"; done
}

# ── zoxide query (lf :z) ────────────────────────────────────────
zq() {
    printf " z "
    read -r query
    [ -n "$query" ] || exit 0
    IFS=' ' read -r -a words <<< "$query"
    result=$(zoxide query --exclude "$PWD" -- "${words[@]}")
    ya emit cd "$result"
}

# ── fileinfo ────────────────────────────────────────────────────
fileinfo() {
    {
        stat -- "$f"
        echo
        file --brief -- "$f"
        echo
        if command -v exiftool >/dev/null 2>&1; then
            exiftool "$f" 2>/dev/null || true
        elif command -v mediainfo >/dev/null 2>&1; then
            mediainfo "$f" 2>/dev/null || true
        fi
    } | less -R
}

# ── undo ────────────────────────────────────────────────────────
pop_log() { sed -i '$d' "$UNDO_LOG"; }

# Undo cannot proceed: say why, and let a stale entry be discarded
undo_fail() {
    printf '%s\n' "$1"
    printf 'Drop this entry from the undo history? [y/N] '
    read -r ans || ans=
    case "$ans" in y|Y|yes) pop_log ;; esac
    exit 0
}

# Remove something an earlier action created. It goes to the trash, not rm.
discard() {
    command -v trash-put >/dev/null 2>&1 || undo_fail "trash-put is needed to undo this (install trash-cli)."
    for p in "$@"; do
        if [ -e "$p" ] || [ -L "$p" ]; then trash-put -- "$p"; fi
    done
}

# Put the newest trashed copy of $1 back (XDG trash, home or per-mount)
untrash() {
    local path=$1 info dir top enc dec date best= bestdate= uid
    uid=$(id -u)
    top=$(df --output=target -- "$(dirname -- "$path")" 2>/dev/null | tail -n 1)
    for dir in "${XDG_DATA_HOME:-$HOME/.local/share}/Trash" "${top%/}/.Trash-$uid" "${top%/}/.Trash/$uid"; do
        for info in "$dir"/info/*.trashinfo; do
            [ -f "$info" ] || continue
            enc=$(sed -n 's/^Path=//p' "$info" | head -n 1)
            enc=${enc//\\/%5C}
            printf -v dec '%b' "${enc//%/\\x}"
            case $dec in /*) ;; *) dec="${top%/}/$dec" ;; esac   # per-mount trash stores relative paths
            [ "$dec" = "$path" ] || continue
            date=$(sed -n 's/^DeletionDate=//p' "$info" | head -n 1)
            if [[ -z $best || $date > $bestdate ]]; then best=$info; bestdate=$date; fi
        done
    done
    [ -n "$best" ] || return 1
    local name=${best##*/}; name=${name%.trashinfo}
    mkdir -p -- "$(dirname -- "$path")"
    mv -n -- "${best%/info/*}/files/$name" "$path"
    rm -f -- "$best"
}

# Move pairs back: restore_pairs <old> <new> ...  (all checks before any change)
restore_pairs() {
    local -a olds=() news=()
    while [ $# -ge 2 ]; do olds+=("$1"); news+=("$2"); shift 2; done
    local i j ok stage
    for i in "${!news[@]}"; do
        [ -e "${news[i]}" ] || [ -L "${news[i]}" ] || undo_fail "Cannot undo: missing ${news[i]}"
        if [ -e "${olds[i]}" ] || [ -L "${olds[i]}" ]; then
            # occupied is fine only if this same undo moves that file away (swaps)
            ok=
            for j in "${!news[@]}"; do [ "${news[j]}" != "${olds[i]}" ] || ok=1; done
            [ -n "$ok" ] || undo_fail "Cannot undo: target exists: ${olds[i]}"
        fi
    done
    stage=$(mktemp -d "$(dirname -- "${news[0]}")/.yazi_undo.XXXXXX")
    for i in "${!news[@]}"; do mv -- "${news[i]}" "$stage/$i"; done
    for i in "${!olds[@]}"; do
        mv -- "$stage/$i" "${olds[i]}" || { echo "Undo failed; files are in $stage"; exit 1; }
    done
    rmdir -- "$stage"
}

undo() {
    [ -s "$UNDO_LOG" ] || { echo "Nothing to undo."; sleep 1; return 0; }
    local last action p
    local -a fields=()
    last=$(tail -n 1 "$UNDO_LOG")
    IFS=$SEP read -r -a fields <<< "$last"
    action=${fields[0]}
    set -- "${fields[@]:1}"
    [ $# -gt 0 ] || undo_fail "Empty undo entry."

    case "$action" in
        move|rename|bulk_rename) restore_pairs "$@" ;;
        copy|duplicate|convert|mkscr|extract) discard "$@" ;;
        link)
            [ -L "$1" ] || undo_fail "Not removed (no longer a symlink): $1"
            rm -f -- "$1" ;;
        archive) discard "$1" ;;
        chmod) command chmod "$1" -- "$2" || undo_fail "Cannot restore mode of $2" ;;
        mkdir) rmdir -- "$1" 2>/dev/null || undo_fail "Not removed (missing or not empty): $1" ;;
        mkfile)
            [ -f "$1" ] && [ ! -s "$1" ] || undo_fail "Not removed (missing or has content): $1"
            rm -f -- "$1" ;;
        trash)
            local missing=
            for p in "$@"; do
                if [ -e "$p" ] || [ -L "$p" ]; then missing+=" [exists: $p]"; continue; fi
                untrash "$p" || missing+=" [not in trash: $p]"
            done
            [ -z "$missing" ] || undo_fail "Could not restore:$missing" ;;
        *) undo_fail "Unknown undo entry: $action" ;;
    esac
    pop_log
    ya emit plugin git-branch 2>/dev/null || true
}

undo_history() {
    [ -s "$UNDO_LOG" ] || { printf "Undo history is empty. Press Enter to continue..."; read -r _; return 0; }
    tail -n 40 "$UNDO_LOG" | tr '\037' ' ' | cat -n | ${PAGER:-less}
}

# ── dispatcher ───────────────────────────────────────────────────────────────
case $cmd_name in
  # prompts + fzf need the terminal; yazi runs us with --block for those
  help) echo "usage: tools.sh <command> <hovered> [selected...]"; exit 1 ;;
esac
fn=${cmd_name//-/_}
case $fn in   # commands whose output would flash past: wait for Enter
  checksum|git_pull|git_push|git_commit|git_stash|git_stash_pop|git_add|git_unstage|git_discard|extract|archive|scp|rsync|trash_empty|trash_restore|compare|mkscr|mkproj|mount_dev|umount_dev) PAUSE=1 ;;
esac
if ! declare -F "$fn" >/dev/null; then echo "tools.sh: unknown command '$cmd_name'"; sleep 2; exit 1; fi
IFS=':'; set -- $cmd_args; IFS=$'\n'
# Run outside any `||` / `if`, so `set -e` stays active inside the function
set +e
( set -e; "$fn" "$@" )
rc=$?
set -e
[ $rc -ne 130 ] || exit 0          # cancelled in fzf or with Ctrl-C
case $fn in fzf_*) [ $rc -ne 1 ] || exit 0 ;; esac
if [ "${PAUSE:-0}" = 1 ] || [ $rc -ne 0 ]; then
  if [ -t 0 ]; then printf '\n[press Enter to return to yazi] '; read -r _ || true; fi
fi
exit $rc
