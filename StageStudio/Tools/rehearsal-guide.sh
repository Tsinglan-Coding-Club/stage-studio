#!/bin/bash
# 从真实界面与渲染器重建离线排练手册。只在新目录中写入，不更改发行包或演出工程。
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -B StageStudio/Tools/release_version.py version >/dev/null
if [[ $# -gt 1 ]]; then echo "用法: $0 [新建的输出目录]" >&2; exit 64; fi
target="${1:-tmp/studio/排练速查}"
if [[ -e "$target" || -L "$target" ]]; then
    echo '输出目录已存在，请指定新的目录。' >&2
    exit 1
fi
mkdir -p tmp/studio
work="$(mktemp -d "$PWD/tmp/studio/quick-guide.XXXXXX")"
trap 'rm -rf "$work"' EXIT
folder="$work/guide"
preview="$folder/预览"
mkdir -p "$preview"
runner="$(bash StageStudio/Tools/test.sh --prepare)"
"$runner" --suite 制作面板与现场监看
STUDIO_POINTER_PREVIEWS=1 "$runner" --suite 整窗指针派发
"$runner" --suite 标签窗口
"$runner" --suite 整窗自由拉伸
"$runner" --suite 完整窗口
python3 -B StageStudio/Tutorials/build.py "$folder/教程网站"
python3 -B StageStudio/Tutorials/verify.py "$folder/教程网站"
while IFS='|' read -r file title; do
    cp "tmp/studio/$file.png" "$preview/$title.png"
done <<'SHOTS'
production-zh/game-blackout|02 遮幕时继续看游戏
production-zh/console-blackout|03 遮幕时的当前页与字幕
production-zh/console-transition|04 转场中的两幅画面
production-zh/console-backup|05 备用画面
screens/hover-text|06 文字框指针
production-zh/launch|07 启动欢迎页
production-en/editor|08 English Editor
production-zh/workspace|09 浮动检查器
production-zh/layouts|10 停靠与布局
production-en/multiple|11 Multiple Selection
production-zh/masters|12 母版与全局样式
production-zh/find|13 查找与替换
production-zh/versions|14 工程版本
production-zh/transitions|15 转场与神奇移动
v14/window-zh/path|16 运动路径与曲线
production-zh/trigger|17 触发器与音乐驱动
production-zh/presets|18 动画预设与格式刷
production-zh/beats|19 节拍分析
v14/window-en/mixer|20 Multitrack Mixer
production-zh/difficulty|21 游戏难度
v14/window-zh/captions|22 字幕与舞台提示
production-zh/console-cue|23 操作提示
production-zh/live-mixer|24 现场混音
production-zh/performance|25 性能监视
production-zh/pre-show|26 开演倒数
production-zh/timer|27 演出剩余时间
production-zh/stage-2|28 观众画面
v14/window-zh/documents|29 多文稿
v14/window-zh/resize|30 自由拉伸
screens/picker|31 选择游戏模板
v14/window-zh/score-notes|32 写入两个八分音符
v14/window-zh/score-grid|33 节奏网格
v14/window-zh/score-range|34 原曲与选区
v14/window-zh/melody|35 旋律写谱
v14/window-zh/dark|36 深色工作区
SHOTS
bash StageStudio/Tools/transition-film.sh "$preview/01 转场预览.mp4"
bash StageStudio/Tools/sparks-film.sh "$work/sparks"
bash StageStudio/Tools/relay-film.sh "$work/relay"
cp "$work/sparks/星火合奏.mp4" "$preview/00 星火合奏.mp4"
cp "$work/relay/三人接奏.mp4" "$preview/"
mkdir -p "$folder/验证数据"
cp "$work/sparks/星火合奏演示.csv" "$work/relay/接奏事件.csv" "$folder/验证数据/"
python3 -B StageStudio/Tools/release_version.py guide >"$folder/排练速查.html"
cp 'StageStudio/操作指南.md' 'StageStudio/User Guide.md' "$folder/"
for file in "$preview/"*; do
    test -s "$file" && grep -Fq "${file##*/}" "$folder/排练速查.html" || { echo "未登记预览 $file" >&2; exit 1; }
done
mkdir -p "$(dirname "$target")"
mkdir "$target"
mv "$folder/"* "$target/"
echo "已生成 $target/排练速查.html"
