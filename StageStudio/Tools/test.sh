#!/bin/bash
# --prepare 只返回已构建程序的路径，供速查和影片脚本复用。
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p tmp/studio
mode=debug
runner=tmp/studio/StudioTests
if [[ "${STUDIO_TEST_RELEASE:-0}" == 1 ]]; then
    mode=release
    runner=tmp/studio/StudioTests-optimized
fi
if [[ "${1:-}" != --list ]]; then bash StageStudio/Tools/media.sh >&2; fi

# 文件增删或源码、头文件、编译参数和工具链变化均须重建。编译失败保留可用的旧程序。
work="$(mktemp -d "$PWD/tmp/studio/test-build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
{
    printf '%s\n' "$mode" "$PWD" "$(uname -m)"
    xcode-select -p
    xcrun --sdk macosx --show-sdk-path
    swiftc --version 2>&1
    pkg-config --modversion sdl3
    pkg-config --cflags --libs sdl3
    shasum -a 256 StageStudio/Tools/{test,compile,swiftc}.sh
    find StageStudio/Sources StageStudio/Tests -type f \
        \( -name '*.swift' -o -name '*.h' -o -name '*.modulemap' \) -exec shasum -a 256 {} + | LC_ALL=C sort
} > "$work/inputs"
if [[ "${STUDIO_REBUILD:-0}" == 1 || ! -x "$runner" ]] || ! cmp -s "$work/inputs" "$runner.inputs"; then
    bash StageStudio/Tools/compile.sh StudioTests "$mode" "$work/StudioTests" >&2
    mv -f "$work/StudioTests" "$runner"
    mv -f "$work/inputs" "$runner.inputs"
fi
if [[ "${1:-}" == --prepare && $# == 1 ]]; then
    printf '%s\n' "$runner"
else
    "$runner" "$@"
fi
