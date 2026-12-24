#!/bin/bash
# 本地生成可搬移的 .app。构建目录内不覆盖使用者改过的示例文档。
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in swiftc python3 pkg-config ffmpeg codesign install_name_tool; do
    command -v "$tool" >/dev/null || { echo "找不到构建工具 $tool" >&2; exit 1; }
done
version="$(python3 -B StageStudio/Tools/release_version.py version)"
DEST="$PWD/dist/Stage Studio $version"
mode=release
while [[ $# -gt 0 ]]; do
    case "$1" in
        --debug) mode=debug; shift ;;
        --output) DEST="${2:?请指定输出目录}"; shift 2 ;;
        *) echo "用法: $0 [--debug] [--output <目录>]" >&2; exit 64 ;;
    esac
done
mkdir -p tmp/studio "$DEST"
DEST="$(cd "$DEST" && pwd -P)"
bash StageStudio/Tools/media.sh
STAGE="$(mktemp -d "$PWD/tmp/studio/release.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Stage Studio.app"
RES="$APP/Contents/Resources"
BIN="$APP/Contents/MacOS/StageStudio"
DYLIB="$APP/Contents/Frameworks/libSDL3.0.dylib"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$RES/Music"
sdl="$(pkg-config --variable=prefix sdl3)"
lib="$(pkg-config --variable=libdir sdl3)/libSDL3.0.dylib"
cp -L "$lib" "$DYLIB"
chmod u+w "$DYLIB"
sdlroot="$(cd "$(dirname "$lib")" && pwd -P)"
if [[ -f "$sdl/opt/sdl3/LICENSE.txt" ]]; then cp "$sdl/opt/sdl3/LICENSE.txt" "$RES/SDL3-LICENSE.txt"; else cp "$sdlroot/../LICENSE.txt" "$RES/SDL3-LICENSE.txt"; fi
cp StageStudio/Resources/Info.plist "$APP/Contents/"
cp -R StageStudio/Resources/Fonts "$RES/"
if [[ -f LICENSE ]]; then cp LICENSE "$RES/LICENSE"; fi
for lang in en zh-Hans; do
    mkdir -p "$RES/$lang.lproj"
    cp "StageStudio/Resources/$lang.lproj/InfoPlist.strings" "$RES/$lang.lproj/"
done
# 运行系统需同时满足 Swift 目标和本机 SDL 库的最低版本。
minos="$(xcrun vtool -show-build "$lib" | awk '/minos/ {print $2; exit}')"
if [[ -n "$minos" && "${minos%%.*}" -ge 14 ]]; then
    plutil -replace LSMinimumSystemVersion -string "$minos" "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist"
mkdir -p "$RES/Artwork" "$RES/Movies"
cp -R StageStudio/Resources/Artwork/ensemble "$RES/Artwork/"
if [[ -d StageStudio/Resources/AgentSkill ]]; then cp -R StageStudio/Resources/AgentSkill "$RES/"; fi
for name in overture prologue interlude finale night-broth night-cauldron spark-sky spark-note spark-star icon; do
    cp "StageStudio/Resources/Artwork/$name.svg" "$RES/Artwork/"
done
for name in 操作指南 "User Guide" 素材来源; do
    if [[ -f "StageStudio/$name.md" ]]; then cp "StageStudio/$name.md" "$RES/"; fi
done
python3 -B StageStudio/Tutorials/build.py "$RES/Tutorials"
python3 -B StageStudio/Tutorials/verify.py "$RES/Tutorials"
cp tmp/studio/media/{rhythm-hotpot,overture,spark}.wav "$RES/Music/"
cp tmp/studio/media/nocturne.mp4 "$RES/Movies/"
StageStudio/Tools/swiftc.sh StageStudio/Tools/Icon.swift -o "$STAGE/Icon"
"$STAGE/Icon" "$STAGE/Studio.iconset" "$RES/Artwork/icon.svg" "$RES/Studio.icns"
bash StageStudio/Tools/compile.sh StageStudio "$mode" "$BIN"
identity="$(otool -D "$lib" | tail -1)"
install_name_tool -id @executable_path/../Frameworks/libSDL3.0.dylib "$DYLIB"
install_name_tool -change "$identity" @executable_path/../Frameworks/libSDL3.0.dylib "$BIN"
if otool -L "$BIN" | grep -E '/opt/homebrew|/usr/local/' ; then echo '成品仍依赖开发机，停止打包。' >&2; exit 1; fi
codesign --force --sign - "$DYLIB"
codesign --force --sign - "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
"$BIN" --examples "$STAGE/示例"
"$BIN" --check "$STAGE/示例/主音归来.stageshow"
"$BIN" --check "$STAGE/示例/节奏火锅.stagegame"
"$BIN" --check "$STAGE/示例/The Return of the Tonic.stageshow"
"$BIN" --check "$STAGE/示例/Hot Pot Rhythm.stagegame"
"$BIN" --check "$STAGE/示例/星火合奏.stageshow"
"$BIN" --lang en --check "$STAGE/示例/Sparks in Concert.stageshow"
if [[ -e "$DEST/Stage Studio.app" ]]; then
    test "$(plutil -extract CFBundleIdentifier raw "$DEST/Stage Studio.app/Contents/Info.plist")" = "org.muxu.studio"
    if ps -axo command | grep -F "$DEST/Stage Studio.app/Contents/MacOS/StageStudio" | grep -v 'grep -F' >/dev/null; then
        echo "目标中的 Stage Studio 正在运行，请另选 --output 目录。" >&2; exit 1
    fi
    mv "$DEST/Stage Studio.app" "$STAGE/old.app"
fi
if ! mv "$APP" "$DEST/"; then
    if [[ -d "$STAGE/old.app" ]]; then mv "$STAGE/old.app" "$DEST/Stage Studio.app"; fi
    exit 1
fi
if [[ ! -e "$DEST/示例" ]]; then mv "$STAGE/示例" "$DEST/示例"; else echo '已保留输出目录中的既有示例，可在应用内随时重新生成。'; fi
for name in 操作指南 "User Guide" 素材来源 验证记录 "$version 制作方案" "先读我 · Start Here"; do
    if [[ -f "StageStudio/$name.md" ]]; then cp "StageStudio/$name.md" "$DEST/"; fi
done
if [[ ! -e "$DEST/教程网站" ]]; then
    cp -R "$DEST/Stage Studio.app/Contents/Resources/Tutorials" "$DEST/教程网站"
elif ! diff -qr "$DEST/教程网站" "$DEST/Stage Studio.app/Contents/Resources/Tutorials" >/dev/null; then
    echo '已保留输出目录内不同的教程网站。应用内使用本次构建的教程。'
fi
echo "已构建 $DEST/Stage Studio.app"
