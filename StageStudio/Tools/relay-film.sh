#!/bin/bash
# 沿用自动检查的同一程序，导出带伴奏与实际输入反馈的九秒回放。没有扬声器输出。
set -euo pipefail
cd "$(dirname "$0")/../.."
runner="$(bash StageStudio/Tools/test.sh --prepare)"
target="${1:-tmp/studio/relay}"
mkdir -p "$target"
work="$(mktemp -d "$PWD/tmp/studio/relay.XXXXXX")"
trap 'rm -rf "$work"' EXIT
"$runner" --relay-film "$work" | ffmpeg -hide_banner -nostdin -loglevel error \
    -f rawvideo -pix_fmt rgba -video_size 2560x800 -framerate 60 -i - -an \
    -c:v libx264 -threads 5 -crf 15 -preset fast -pix_fmt yuv420p -vf "scale=out_color_matrix=bt709" \
    -color_primaries bt709 -colorspace bt709 -color_trc bt709 -g 60 "$work/stage.mp4"
ffmpeg -hide_banner -nostdin -loglevel error -i "$work/stage.mp4" -f f32le -ar 48000 -ac 2 -i "$work/mix.f32" \
    -map 0:v -map 1:a -c:v copy -c:a aac -b:a 256k -movflags +faststart "$work/三人接奏.mp4"
cp "$work/三人接奏.mp4" "$work/接奏事件.csv" "$work/"*.png "$target/"
echo "回放、事件表与关键帧已生成至 $target"
