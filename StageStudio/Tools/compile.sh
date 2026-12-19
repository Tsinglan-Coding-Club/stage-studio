#!/bin/bash
# 应用和测试共用同一套 Swift、SDL3 和链接参数。单文件工具直接调用 swiftc.sh。
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ $# != 3 ]]; then
    echo "用法: $0 StageStudio|StudioTests debug|release 输出文件" >&2
    exit 64
fi
target="$1"
mode="$2"
output="$3"
sources=(StageStudio/Sources)
flags=(-module-name "$target" -parse-as-library)
case "$target" in
    StageStudio) flags+=(-Xlinker -headerpad_max_install_names) ;;
    StudioTests) sources+=(StageStudio/Tests); flags+=(-D STUDIO_TEST) ;;
    *) echo "未知构建目标 $target" >&2; exit 64 ;;
esac
case "$mode" in
    debug) flags+=(-Onone -j 4) ;;
    release) flags+=(-O -whole-module-optimization -num-threads 4) ;;
    *) echo "未知构建模式 $mode" >&2; exit 64 ;;
esac
# 旧版 CLT 的新链接器在大量 SwiftUI 元数据上触发 Layout.cpp 断言。
if [[ -x "$(xcode-select -p)/usr/bin/ld-classic" && "$(swiftc --version 2>&1)" == *"version 5.10"* ]]; then
    flags+=(-Xlinker -ld_classic)
fi
include="$(pkg-config --variable=includedir sdl3)"
lib="$(pkg-config --variable=libdir sdl3)"
mkdir -p tmp/studio
list="$(mktemp "$PWD/tmp/studio/swift-files.XXXXXX")"
trap 'rm -f "$list"' EXIT
find "${sources[@]}" -type f -name '*.swift' | LC_ALL=C sort > "$list"
bash StageStudio/Tools/swiftc.sh "${flags[@]}" -I StageStudio/Sources/Input \
    -Xcc "-I$include" -L "$lib" -lSDL3 "@$list" -o "$output"
