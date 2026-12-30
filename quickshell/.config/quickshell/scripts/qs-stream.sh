#!/usr/bin/env bash
# wf-recorder -> v4l2loopback -> ffmpeg (+ chroma-keyed OVERLAY) -> Twitch.
#
# usage: qs-stream.sh OUTPUT WIDTH HEIGHT OVERLAY(0|1) DESKTOP_AUDIO MIC_SOURCE PIDFILE
# env:   TWITCH_TOKEN (required). Never placed in any argument list.
#        FPS BITRATE_K OUT_W OUT_H CODEC V4L_MAIN V4L_OVERLAY KEY_COLOR INGEST_URL
set -u -o pipefail

[[ $# -eq 7 ]] || { echo "usage: $0 OUTPUT W H OVERLAY AUDIO MIC PIDFILE" >&2; exit 64; }
OUTPUT=$1 W=$2 H=$3 OVERLAY=$4 AUDIO=$5 MIC=$6 PIDFILE=$7

FPS=${FPS:-30}
BITRATE_K=${BITRATE_K:-4500}
OUT_W=${OUT_W:-1920}
OUT_H=${OUT_H:-1080}
CODEC=${CODEC:-libx264}
V4L_MAIN=${V4L_MAIN:-/dev/video10}
V4L_OVERLAY=${V4L_OVERLAY:-/dev/video11}
KEY_COLOR=${KEY_COLOR:-0x00ff00}
INGEST_URL=${INGEST_URL:-rtmp://ingest.global-contribute.live-video.net/app}

die() { echo "qs-stream: $*" >&2; exit "${2:-1}"; }

[[ -n ${TWITCH_TOKEN:-} ]] || die "TWITCH_TOKEN is not set" 3
KEY=$TWITCH_TOKEN
export -n KEY
unset TWITCH_TOKEN          # children (wf-recorder, ffmpeg) don't inherit it

for c in wf-recorder ffmpeg ffprobe; do
    command -v "$c" >/dev/null || die "missing dependency: $c" 4
done
[[ -w $V4L_MAIN ]] || die "$V4L_MAIN missing - load v4l2loopback" 5
[[ $OVERLAY == 0 || -w $V4L_OVERLAY ]] || die "$V4L_OVERLAY missing - load v4l2loopback" 5

PIDS=()
FFPID=
cleanup() {
    trap - EXIT
    trap '' INT TERM HUP
    [[ -n $FFPID ]] && kill -TERM "$FFPID" 2>/dev/null
    ((${#PIDS[@]})) && kill -INT "${PIDS[@]}" 2>/dev/null
    for _ in {1..20}; do
        [[ -z $(jobs -pr) ]] && break
        sleep 0.1
    done
    local left
    left=$(jobs -pr)
    [[ -n $left ]] && kill -KILL $left 2>/dev/null
    rm -f "$PIDFILE"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
echo $$ >"$PIDFILE"

capture() { # output device
    # -D: emit frames even when nothing changes, or a still screen stalls ffmpeg.
    # -y: the device node "exists", don't prompt about overwriting it.
    wf-recorder -y -D -o "$1" -r "$FPS" --muxer=v4l2 --codec=rawvideo -x yuv420p -f "$2" </dev/null &
    PIDS+=($!)
}
wait_for() { # device
    for _ in {1..40}; do
        timeout 2 ffprobe -v error -f v4l2 -i "$1" >/dev/null 2>&1 && return 0
        sleep 0.25
    done
    die "no frames on $1 (did wf-recorder start?)" 6
}

capture "$OUTPUT" "$V4L_MAIN"
[[ $OVERLAY == 1 ]] && capture OVERLAY "$V4L_OVERLAY"
wait_for "$V4L_MAIN"
[[ $OVERLAY == 1 ]] && wait_for "$V4L_OVERLAY"

vin=(-thread_queue_size 512 -use_wallclock_as_timestamps 1 -f v4l2)
ain=(-thread_queue_size 1024 -use_wallclock_as_timestamps 1 -f pulse)

inputs=("${vin[@]}" -i "$V4L_MAIN")
n=1
base="[0:v]"
filter=
if [[ $OVERLAY == 1 ]]; then
    inputs+=("${vin[@]}" -i "$V4L_OVERLAY")
    filter="[1:v]scale=${W}:${H},colorkey=${KEY_COLOR}:0.30:0.05[ov];[0:v][ov]overlay=0:0:eof_action=pass[mix];"
    base="[mix]"
    n=2
fi
filter+="${base}scale=${OUT_W}:${OUT_H}:force_original_aspect_ratio=decrease,pad=${OUT_W}:${OUT_H}:(ow-iw)/2:(oh-ih)/2,fps=${FPS},format=yuv420p[v]"

amap=()
audio=()
[[ -n $AUDIO ]] && audio+=("$AUDIO")
[[ -n $MIC ]] && audio+=("$MIC")
for src in "${audio[@]}"; do
    inputs+=("${ain[@]}" -i "$src")
done
case ${#audio[@]} in
    1) filter+=";[${n}:a]aresample=async=1[a]" ;;
    2) filter+=";[${n}:a][$((n + 1)):a]amix=inputs=2:duration=longest:normalize=0,aresample=async=1[a]" ;;
esac
((${#audio[@]})) && amap=(-map "[a]" -c:a aac -b:a 160k -ar 48000)

if [[ $CODEC == *nvenc* ]]; then
    venc=(-c:v "$CODEC" -preset p4 -tune hq -rc cbr)
else
    venc=(-c:v "$CODEC" -preset veryfast)
fi

# The key reaches ffmpeg as an ffmpeg preset read from a pipe (-fpre), so it is
# not in /proc/<pid>/cmdline. printf is a builtin: no process carries it in argv.
ffmpeg -hide_banner -loglevel warning -nostdin \
    "${inputs[@]}" \
    -filter_complex "$filter" -map "[v]" "${amap[@]}" \
    "${venc[@]}" -b:v "${BITRATE_K}k" -maxrate "${BITRATE_K}k" -bufsize "$((BITRATE_K * 2))k" \
    -g "$((FPS * 2))" \
    -f flv -fpre <(printf 'rtmp_playpath=%s\n' "$KEY") "$INGEST_URL" &
FFPID=$!

# If any part of the pipeline dies, take the rest down and report it.
wait -n "${PIDS[@]}" "$FFPID"
status=$?
echo "qs-stream: a pipeline process exited ($status)" >&2
exit "$((status == 0 ? 1 : status))"
