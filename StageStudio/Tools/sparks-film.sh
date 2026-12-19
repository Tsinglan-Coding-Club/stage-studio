#!/bin/bash
# 由同一演出时钟生成当前页、输出预览和双语说明，配乐离线合成。
set -euo pipefail
cd "$(dirname "$0")/../.."
runner="$(bash StageStudio/Tools/test.sh --prepare)"
target="${1:-tmp/studio/sparks}"
mkdir -p "$target"
work="$(mktemp -d "$PWD/tmp/studio/sparks.XXXXXX")"
trap 'rm -rf "$work"' EXIT
"$runner" --sparks-film "$work" | ffmpeg -hide_banner -nostdin -loglevel error \
    -f rawvideo -pix_fmt rgba -video_size 1920x1080 -framerate 30 -i - -an \
    -c:v libx264 -threads 5 -crf 15 -preset fast -pix_fmt yuv420p -vf "scale=out_color_matrix=bt709" \
    -color_primaries bt709 -colorspace bt709 -color_trc bt709 -g 30 "$work/stage.mp4"
ffmpeg -hide_banner -nostdin -loglevel error -i "$work/stage.mp4" -f f32le -ar 48000 -ac 2 -i "$work/mix.f32" \
    -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -movflags +faststart "$work/星火合奏.mp4"
cp "$work/星火合奏.mp4" "$work/星火合奏演示.csv" "$target/"
echo "双画面示范片与演示事件表已生成至 $target"
