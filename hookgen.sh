#!/usr/bin/env bash
set -euo pipefail

FONT_PATH="/System/Library/Fonts/Supplemental/Arial Bold.ttf"
# alt punchier choice: "/System/Library/Fonts/Supplemental/Impact.ttf"
FONT_SIZE=52
TEXT_COLOR=white
BAR_COLOR="rgba(0,0,0,0.6)"
BAR_PADDING_V=22
Y_FRACTION=0.18
MAX_CHARS_PER_LINE=32

if [[ $# -lt 2 || $# -gt 3 ]]; then
  echo "usage: $0 <video.mp4> <hooks.txt> [duration_seconds]" >&2
  exit 1
fi

VIDEO="$1"
HOOKS_FILE="$2"
DURATION="${3:-}"

if [[ -n "$DURATION" ]]; then
  [[ "$DURATION" =~ ^[0-9]+(\.[0-9]+)?$ ]] || { echo "duration must be a number: $DURATION" >&2; exit 1; }
  OVERLAY_ENABLE=":enable='between(t,0,$DURATION)'"
else
  OVERLAY_ENABLE=""
fi

[[ -f "$VIDEO" ]] || { echo "video not found: $VIDEO" >&2; exit 1; }
[[ -f "$HOOKS_FILE" ]] || { echo "hooks file not found: $HOOKS_FILE" >&2; exit 1; }

VIDEO_W=$(ffprobe -v error -select_streams v:0 -show_entries stream=width -of csv=p=0 "$VIDEO")
[[ -n "$VIDEO_W" ]] || { echo "couldn't read video width" >&2; exit 1; }

mkdir -p out

slug() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9]+/-/g' \
    | sed -E 's/^-+//; s/-+$//' \
    | cut -c1-50
}

total=$(grep -cvE '^[[:space:]]*(#|$)' "$HOOKS_FILE" || true)
i=0

while IFS= read -r raw <&3 || [[ -n "$raw" ]]; do
  hook="$(printf '%s' "$raw" | sed -E 's/^[[:space:]]+|[[:space:]]+$//g')"
  [[ -z "$hook" || "$hook" == \#* ]] && continue

  i=$((i+1))
  text_only="/tmp/hookgen_$$_${i}_text.png"
  bar_png="/tmp/hookgen_$$_${i}_bar.png"
  max_text_w=$((VIDEO_W - 80))

  # 1. render text. wrap tighter until it fits within video width.
  chars=$MAX_CHARS_PER_LINE
  while true; do
    wrapped="$(printf '%s' "$hook" | python3 -c "import sys, textwrap; sys.stdout.write(textwrap.fill(sys.stdin.read().strip(), width=$chars, break_long_words=False))")"
    magick \
      -background none \
      -fill "$TEXT_COLOR" \
      -font "$FONT_PATH" \
      -pointsize "$FONT_SIZE" \
      -gravity center \
      label:"$wrapped" \
      "$text_only"
    text_w=$(magick identify -format "%w" "$text_only")
    if (( text_w <= max_text_w )); then
      break
    fi
    chars=$((chars - 2))
    if (( chars < 10 )); then
      break
    fi
  done

  # 2. composite text onto a full-video-width semi-transparent bar
  text_h=$(magick identify -format "%h" "$text_only")
  bar_h=$((text_h + 2 * BAR_PADDING_V))
  magick \
    -size "${VIDEO_W}x${bar_h}" \
    "xc:$BAR_COLOR" \
    "$text_only" -gravity center -composite \
    "$bar_png"

  out="out/$(printf '%03d' "$i")_$(slug "$hook").mp4"
  echo "[$i/$total] $hook"

  errlog="/tmp/hookgen_$$_${i}.err"
  if ffmpeg -y -i "$VIDEO" -i "$bar_png" \
       -filter_complex "[0:v][1:v]overlay=0:H*$Y_FRACTION$OVERLAY_ENABLE" \
       -c:a copy -loglevel error "$out" 2>"$errlog"; then
    echo "  -> $out"
  else
    echo "  failed:" >&2
    sed 's/^/    /' "$errlog" >&2
  fi

  rm -f "$text_only" "$bar_png" "$errlog"
done 3< "$HOOKS_FILE"

echo
echo "done - $i variants in ./out/"
