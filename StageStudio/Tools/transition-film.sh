#!/bin/bash
# 使用应用内的渲染器，以中英文示例制作 13 种转场预览，含尾声副本的神奇移动。
set -euo pipefail
cd "$(dirname "$0")/../.."
runner="$(bash StageStudio/Tools/test.sh --prepare)"
target="${1:-tmp/studio/转场预览.mp4}"
mkdir -p "$(dirname "$target")"
work="$(mktemp -d "$PWD/tmp/studio/transition-demo.XXXXXX")"
trap 'rm -rf "$work"' EXIT
"$runner" --transition-film | ffmpeg -hide_banner -nostdin -loglevel error \
    -f rawvideo -pixel_format rgba -video_size 1920x1080 -framerate 30 -i - -an \
    -c:v libx264 -threads 4 -crf 15 -preset fast -pix_fmt yuv420p -vf "scale=out_color_matrix=bt709" \
    -color_primaries bt709 -colorspace bt709 -color_trc bt709 -g 30 -movflags +faststart "$work/transitions.mp4"
mv "$work/transitions.mp4" "$target"
echo "转场预览已生成到 $target"
