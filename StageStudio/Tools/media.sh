#!/bin/bash
# 仅在构建期合成可重建的示例媒体，运行时不需要开发环境或 FFmpeg。
set -euo pipefail
cd "$(dirname "$0")/../.."
dest="$PWD/tmp/studio/media"
mkdir -p "$dest"
work="$(mktemp -d "$dest/build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
lead="StageStudio/Sources/Games/HotpotLead.swift"
# 任一音轨缺失或过期都要重建整套，三首配乐使用同一份合成参数。
tracks=(rhythm-hotpot.wav overture.wav spark.wav)
rebuild=0
for name in "${tracks[@]}"; do
    if [[ ! -s "$dest/$name" || StageStudio/Tools/ComposeMusic.swift -nt "$dest/$name" || "$lead" -nt "$dest/$name" || StageStudio/Tools/media.sh -nt "$dest/$name" ]]; then
        rebuild=1
    fi
done
if [[ "$rebuild" == 1 ]]; then
    cp StageStudio/Tools/ComposeMusic.swift "$work/main.swift"
    StageStudio/Tools/swiftc.sh -O "$work/main.swift" "$lead" -o "$work/composer"
    "$work/composer" "$work"
    for file in "${tracks[@]}"; do mv "$work/$file" "$dest/$file"; done
fi
if [[ ! -s "$dest/nocturne.mp4" || StageStudio/Tools/media.sh -nt "$dest/nocturne.mp4" || StageStudio/Tools/NightFilm.swift -nt "$dest/nocturne.mp4" || StageStudio/Resources/Artwork/prologue.svg -nt "$dest/nocturne.mp4" ]]; then
    StageStudio/Tools/swiftc.sh -O StageStudio/Tools/NightFilm.swift -o "$work/film"
    "$work/film" StageStudio/Resources/Artwork/prologue.svg | ffmpeg -nostdin -hide_banner -loglevel error \
        -f rawvideo -pixel_format rgba -video_size 1920x600 -framerate 30 -i - -an -vcodec libx264 -preset fast \
        -crf 15 -pix_fmt yuv420p -color_primaries bt709 -colorspace bt709 -color_trc bt709 -g 30 -movflags +faststart "$work/nocturne.mp4"
    mv "$work/nocturne.mp4" "$dest/"
fi
