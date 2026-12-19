#!/bin/bash
# 从源码生成一份含速查和影片的干净发行包。所有写入均在新目录完成。
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# -gt 1 ]]; then echo "用法: $0 [新的交付目录]" >&2; exit 64; fi

version="$(python3 -B StageStudio/Tools/release_version.py version)"
name="Stage Studio $version"
target="${1:-$PWD/dist/$name 交付}"
if [[ -e "$target" || -L "$target" ]]; then
    echo "交付目录已存在，请指定一个新目录，原文件已保留。" >&2
    exit 1
fi
mkdir -p "$(dirname "$target")"
work="$(mktemp -d "$(dirname "$target")/.stage-studio.XXXXXX")"
work="$(cd "$work" && pwd -P)"
trap 'rm -rf "$work"' EXIT
folder="$work/out/$name"
mkdir -p "$folder"

python3 -B StageStudio/Tools/check.py
bash StageStudio/build.sh --output "$folder"
bash StageStudio/Tools/rehearsal-guide.sh "$work/guide"
diff -qr "$folder/教程网站" "$work/guide/教程网站"
for file in 预览 验证数据 排练速查.html; do mv "$work/guide/$file" "$folder/"; done
if [[ -f LICENSE ]]; then cp LICENSE "$folder/"; fi
bash StageStudio/Tools/swiftc.sh -parse-as-library StageStudio/Tools/VerifyOffline.swift -o "$work/VerifyOffline"
"$work/VerifyOffline" "$folder"

# 从压缩包解出副本，再检查签名、冷启动和六份示例。
(
    cd "$work/out"
    ditto -c -k --norsrc --keepParent "$name" "$name.zip"
    shasum -a 256 "$name.zip" > SHA256.txt
    ditto -x -k "$name.zip" "$work/unpacked"
)
bash StageStudio/Tools/verify-release.sh "$work/unpacked/$name"
# 以 mkdir 独占交付目录，避免并发制作覆盖另一份成果。
mkdir "$target"
mv "$work/out/"* "$target/"
echo "已核验并生成 $target/$name.zip"
