#!/bin/bash
# 在与源码分离的工作目录中核验未编辑过的交付物。不会打开窗口、系统设备或写入原工程。
set -euo pipefail
base="$(cd "$(dirname "$0")/../.." && pwd -P)"
version="$(python3 -B "$base/StageStudio/Tools/release_version.py" version)"
build_version="$(python3 -B "$base/StageStudio/Tools/release_version.py" build)"
folder="$base/dist/Stage Studio $version"
if [[ $# == 1 ]]; then folder="$1"; elif [[ $# != 0 ]]; then echo "请指定一个发行目录" >&2; exit 64; fi
folder="$(cd "$folder" && pwd -P)"
work="$(mktemp -d -t StageStudioCheck)"
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir -p '移机复核/示例'
cd '移机复核'
ditto "$folder/Stage Studio.app" "Stage Studio.app"
for name in 主音归来.stageshow 节奏火锅.stagegame "The Return of the Tonic.stageshow" "Hot Pot Rhythm.stagegame" 星火合奏.stageshow "Sparks in Concert.stageshow"; do
    ditto "$folder/示例/$name" "示例/$name"
done
app="$PWD/Stage Studio.app"
bin="$app/Contents/MacOS/StageStudio"
res="$app/Contents/Resources"
lib="$app/Contents/Frameworks/libSDL3.0.dylib"
codesign --verify --deep --strict --verbose=2 "$app"
plutil -lint "$app/Contents/Info.plist"
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$version"
test -x "$bin" && test -s "$lib" && test -s "$res/SDL3-LICENSE.txt" || { echo '缺少运行库、许可或入口' >&2; exit 1; }
test -s "$res/AgentSkill/SKILL.md" || { echo '缺少内置 AgentSkill/SKILL.md' >&2; exit 1; }
for file in Bravura.otf Bravura-LICENSE.txt; do
    cmp "$base/StageStudio/Resources/Fonts/$file" "$res/Fonts/$file"
done
for name in 操作指南 "User Guide" 素材来源; do
    cmp "$res/$name.md" "$folder/$name.md"
done
test "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$build_version"
for key in CFBundleName CFBundleDisplayName; do
    test "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" = 'Stage Studio'
    for lang in en zh-Hans; do
        test "$(plutil -extract "$key" raw "$res/$lang.lproj/InfoPlist.strings")" = 'Stage Studio'
    done
done
if [[ -f "$base/LICENSE" ]]; then cmp "$base/LICENSE" "$res/LICENSE"; fi
python3 -B "$base/StageStudio/Tutorials/verify.py" "$res/Tutorials"
diff -qr "$res/Tutorials" "$folder/教程网站"
if [[ -f "$folder/排练速查.html" ]]; then
    python3 -B "$base/StageStudio/Tools/release_version.py" guide >expected-guide.html
    cmp "$folder/排练速查.html" expected-guide.html
    # 普通应用构建无需预览。带速查页的交付包应能离线打开每一项。
    awk -F"'" '$4 ~ /[.](png|mp4)$/ { print $4 }' "$folder/排练速查.html" | LC_ALL=C sort -u >previews.txt
    test "$(grep -c '[.]png$' previews.txt)" = 35 && test "$(grep -c '[.]mp4$' previews.txt)" = 3 || {
        echo '速查页预览清单不完整' >&2; exit 1
    }
    while IFS= read -r name; do
        test -s "$folder/预览/$name" || { echo "速查页缺少 $name" >&2; exit 1; }
    done <previews.txt
    echo '排练速查页、两份指南、35 张静帧及 3 部影片均可定位。'
fi
for lang in en zh-Hans; do
    cmp "$res/$lang.lproj/InfoPlist.strings" "$base/StageStudio/Resources/$lang.lproj/InfoPlist.strings"
    plutil -lint "$res/$lang.lproj/InfoPlist.strings"
done
if otool -L "$bin" "$lib" | grep -E '^[[:space:]]*/(Users/|usr/local/|opt/)' ; then
    echo '发现开发机动态库路径' >&2; exit 1
fi
otool -L "$bin" | grep -F '@executable_path/../Frameworks/libSDL3.0.dylib'
echo "本机构建架构 $(lipo -archs "$bin")，最低 macOS $(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")"
# 素材范围以已记录的 SVG、程序配乐和影片为限。比对文件本身与六份文档内的哈希集合。
art=(overture prologue interlude finale night-cauldron night-broth spark-sky spark-note spark-star icon
     ensemble/board ensemble/knife ensemble/shiitake ensemble/shiitake-cut
     ensemble/tofu ensemble/tofu-cut ensemble/tomato ensemble/tomato-cut)
for name in "${art[@]}"; do
    cmp "$res/Artwork/$name.svg" "$base/StageStudio/Resources/Artwork/$name.svg"
done
if [[ "$(find "$res/Artwork" -type f -name '*.svg' | wc -l | tr -d ' ')" != "${#art[@]}" ]]; then
    echo '发现未登记的预置矢量图' >&2; exit 1
fi
if grep -Einr --include='*.svg' '<(image|script|foreignObject)([[:space:]]|/|>)|data:image|base64,|[[:space:]](xlink:)?href=' "$res/Artwork"; then
    echo '发现非预期外部引用、脚本或内嵌图像' >&2; exit 1
fi
for name in "$res/Music/spark.wav" "$res/Music/rhythm-hotpot.wav" "$res/Music/overture.wav" "$res/Movies/nocturne.mp4"; do test -s "$name"; done
hashes() { shasum -a 256 "$@" | awk '{print $1}' | LC_ALL=C sort; }
hashes "$res/Artwork/"*.svg "$res/Artwork/ensemble/"*.svg "$res/Music/"*.wav "$res/Movies/nocturne.mp4" >all.txt
hashes "$res/Artwork/icon.svg" "$res/Artwork/"spark-*.svg "$res/Music/spark.wav" >extra.txt
grep -vFx -f extra.txt all.txt >show.txt
hashes "$res/Artwork/"spark-*.svg "$res/Artwork/ensemble/"*.svg "$res/Artwork/night-"*.svg "$res/Music/"*.wav >sparks.txt
hashes "$res/Artwork/ensemble/"*.svg "$res/Artwork/night-"*.svg "$res/Music/rhythm-hotpot.wav" >game.txt
# 用 LaunchServices 从交付路径冷启动。--examples 在初始化编辑窗口前返回，
# 所以不会打断操作者、接管已打开的文档、连接手柄或开始输出。
open -gjWn --stdout "$PWD/启动结果.txt" --stderr "$PWD/启动错误.txt" "$folder/Stage Studio.app" --args --examples "$PWD/启动"
cat 启动结果.txt 启动错误.txt
for name in 主音归来.stageshow 节奏火锅.stagegame "The Return of the Tonic.stageshow" "Hot Pot Rhythm.stagegame" 星火合奏.stageshow "Sparks in Concert.stageshow"; do
    test -s "启动/$name/manifest.json" || { echo "冷启动未生成 $name" >&2; exit 1; }
done
# 从独立目录运行。当前目录没有 StageStudio 源文件或 tmp/studio 媒体缓存。
"$bin" --examples "$PWD/重建"
for collection in 示例 启动 重建; do
    for name in 主音归来.stageshow 节奏火锅.stagegame "The Return of the Tonic.stageshow" "Hot Pot Rhythm.stagegame" 星火合奏.stageshow "Sparks in Concert.stageshow"; do
        package="$PWD/$collection/$name"
        "$bin" --lang zh --check "$package"
        result="$("$bin" --lang en --check "$package")"
        printf '%s\n' "$result"
        [[ "$result" = *"Slides: "* && "$result" = *"Assets: "* ]] || exit 1
        if grep -qE '(/Users/|/opt/homebrew/|file://|/private/var/)' "$package/manifest.json"; then
            echo '示例清单中发现本机路径' >&2; exit 1
        fi
        hashes "$package/Media/"* >bundle.txt
        case "$name" in
            星火合奏.stageshow|"Sparks in Concert.stageshow") diff -u sparks.txt bundle.txt ;;
            *.stageshow) diff -u show.txt bundle.txt ;;
            *.stagegame) diff -u game.txt bundle.txt ;;
        esac
    done
done
# 核验无头 MCP stdio 握手与工具清单。
mcp_out="$(printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"verify","version":"1"}}}\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n' | "$bin" --mcp)"
printf '%s\n' "$mcp_out" | python3 -B -c '
import json, sys
lines = [json.loads(line) for line in sys.stdin if line.strip()]
assert len(lines) == 2, f"Expected 2 JSON-RPC responses, got {len(lines)}"
assert lines[0]["result"]["serverInfo"]["name"] == "stage-studio"
tools = lines[1]["result"]["tools"]
assert len(tools) == 18, f"Expected 18 MCP tools, got {len(tools)}"
'
echo '冷启动、签名、运行库、预置素材、MCP 握手、六份文档的迁移、重建与重新打开均通过。'
