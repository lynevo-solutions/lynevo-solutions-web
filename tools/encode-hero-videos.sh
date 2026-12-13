#!/usr/bin/env bash
# Encodes the hero background videos into media/.
#
# The hero shows each clip for 5 s plus a 1.4 s cross-fade, always from t=0,
# so every clip is cut to 6.6 s. Three framings and three codecs:
#
#   land  1920x1080 (hero 4: 1920x1200)  landscape screens
#   wide  2560x1440 (hero 4: 2160x1350)  landscape screens with >= 2200 physical px
#   port  1080x1920 (hero 1:  608x1080)  portrait screens (phones, tablets upright)
#
#   av1   10-bit AV1   smallest; used where the device decodes it in hardware
#         (libaom: the SVT-AV1 in common static ffmpeg builds has no ARM NEON)
#   hevc  HEVC (hvc1)  Apple devices and others with HEVC hardware
#   h264  H.264 High   universal fallback (land and port only)
#
# Quality target: VMAF >= 95 against the source at the output framing
# (the 9.12.2026 files scored 89.5-91). Run with VMAF=1 to print the scores.
# Hero 1 has no original left, only an already-compressed 1080p file, so its
# target is VMAF >= 95 against that file, which needs higher CRFs: re-encoding
# its compression noise at CRF 32 cost more bytes than the file itself.
#
# Sources (not in git, 30 MB each). Pexels, free licence:
#   hero 1  git history of this repo, video1.mp4 @ 6032095 (1920x1080, original not kept)
#   hero 2  Pexels 5717282, 3840x2160
#   hero 3  Pexels 5716884, 3840x2160
#   hero 4  Pexels 5717533, 2160x3840
#
# Usage: tools/encode-hero-videos.sh SRC1 SRC2 SRC3 SRC4
# Needs ffmpeg with libaom, libx265, libx264 (and libvmaf for VMAF=1).
set -euo pipefail

FFMPEG=${FFMPEG:-ffmpeg}
OUT=${OUT:-"$(cd "$(dirname "$0")/.." && pwd)/media"}
DUR=6.6
mkdir -p "$OUT"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

[ $# -eq 4 ] || { echo "usage: $0 SRC1 SRC2 SRC3 SRC4" >&2; exit 2; }
SRC=("" "$1" "$2" "$3" "$4")

# framing filter per hero and variant ("-" = variant not produced)
filter() {
  case "$1-$2" in
    1-land) echo "null" ;;
    1-wide) echo "-" ;;                                   # 1080p source: no upscale
    1-port) echo "crop=608:1080:(iw-608)/2:0" ;;
    2-land|3-land) echo "scale=1920:1080:flags=lanczos" ;;
    2-wide|3-wide) echo "scale=2560:1440:flags=lanczos" ;;
    2-port|3-port) echo "crop=1215:2160:(iw-1215)/2:0,scale=1080:1920:flags=lanczos" ;;
    4-land) echo "crop=2160:1350:0:(ih-1350)/2,scale=1920:1200:flags=lanczos" ;;
    4-wide) echo "crop=2160:1350:0:(ih-1350)/2" ;;
    4-port) echo "scale=1080:1920:flags=lanczos" ;;
  esac
}

# CRF per file, set by two VMAF passes (13.12.2026) so each lands near 95
crf() {
  case "$1-$2-$3" in
    1-land-av1) echo 34 ;; 1-port-av1) echo 36 ;;
    1-land-hevc) echo 26 ;; 1-port-hevc) echo 27 ;;
    1-*-h264) echo 25 ;;
    2-wide-av1) echo 25 ;; 2-port-av1) echo 24 ;;
    3-land-av1|3-wide-av1) echo 32 ;; 3-port-av1) echo 30 ;;
    3-land-hevc|3-port-hevc) echo 24 ;; 3-wide-hevc) echo 25 ;;
    3-*-h264) echo 21 ;;
    4-land-av1|4-wide-av1) echo 34 ;; 4-port-av1) echo 32 ;;
    4-land-hevc) echo 26 ;; 4-wide-hevc) echo 27 ;; 4-port-hevc) echo 24 ;;
    4-land-h264) echo 22 ;; 4-port-h264) echo 21 ;;
    *-av1) echo 28 ;; *-hevc) echo 22 ;; *-h264) echo 20 ;;
  esac
}
# ONLY="3-land-av1 4-port-hevc" re-encodes just those files
want() { [ -z "${ONLY:-}" ] || [[ " $ONLY " == *" $1 "* ]]; }

vmaf() {
  "$FFMPEG" -hide_banner -v error -i "$1" -i "$2" \
    -lavfi "[0:v]format=yuv420p[d];[1:v]format=yuv420p[r];[d][r]libvmaf=n_threads=8:log_fmt=json:log_path=/dev/stdout" \
    -f null - 2>&1 | grep -o '"mean": [0-9.]*' | tail -1 | grep -o '[0-9.]*$'
}

for h in 1 2 3 4; do
  for v in land wide port; do
    vf=$(filter "$h" "$v"); [ "$vf" = "-" ] && continue
    if [ -n "${ONLY:-}" ] && [[ " $ONLY " != *" $h-$v-"* ]]; then continue; fi
    ref="$TMP/ref-$h-$v.mkv"
    "$FFMPEG" -hide_banner -v error -y -t "$DUR" -i "${SRC[$h]}" -vf "$vf" -an \
      -c:v libx264 -qp 0 -preset ultrafast "$ref"
    if [ "$h" = 1 ] && [ "$v" != wide ] && [ -z "${ONLY:-}" ]; then
      # Poster: the clip's first frame, shown until it plays (and instead of it
      # under reduced motion or Save-Data)
      "$FFMPEG" -hide_banner -v error -y -i "$ref" -frames:v 1 -c:v libaom-av1 -still-picture 1 \
        -crf 30 -cpu-used 4 -pix_fmt yuv420p "$OUT/hero-1-poster-$v.avif"
      "$FFMPEG" -hide_banner -v error -y -i "$ref" -frames:v 1 -q:v 5 "$OUT/hero-1-poster-$v.jpg"
      echo "hero-1-poster-$v $(wc -c < "$OUT/hero-1-poster-$v.avif" | tr -d ' ') + $(wc -c < "$OUT/hero-1-poster-$v.jpg" | tr -d ' ') bytes"
    fi
    for c in av1 hevc h264; do
      [ "$v" = wide ] && [ "$c" = h264 ] && continue
      want "$h-$v-$c" || continue
      out="$OUT/hero-$h-$v.$c.mp4"; q=$(crf "$h" "$v" "$c")
      case "$c" in
        av1)  enc=(-c:v libaom-av1 -cpu-used 4 -row-mt 1 -tiles 2x2 -crf "$q" -b:v 0 -pix_fmt yuv420p10le) ;;
        hevc) enc=(-c:v libx265 -preset slow -crf "$q" -pix_fmt yuv420p -tag:v hvc1 -x265-params log-level=error) ;;
        h264) enc=(-c:v libx264 -preset veryslow -crf "$q" -pix_fmt yuv420p -profile:v high) ;;
      esac
      "$FFMPEG" -hide_banner -v error -y -i "$ref" "${enc[@]}" -an -map_metadata -1 \
        -movflags +faststart "$out" 2>/dev/null
      line="hero-$h-$v.$c crf=$q $(wc -c < "$out" | tr -d ' ') bytes"
      [ "${VMAF:-0}" = 1 ] && line="$line vmaf=$(vmaf "$out" "$ref")"
      echo "$line"
    done
  done
done
