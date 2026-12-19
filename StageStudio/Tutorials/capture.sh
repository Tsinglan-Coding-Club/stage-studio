#!/bin/bash
# 更新网站所用的真实界面配图。先运行 Tools/test.sh，普通构建不需要图像编码器。
set -euo pipefail
cd "$(dirname "$0")/../.."
command -v cwebp >/dev/null
out="StageStudio/Tutorials/images"
mkdir -p "$out"
python3 -B - <<'PY' | while read -r key; do
import sys
sys.path.insert(0,"StageStudio/Tutorials")
from catalog import FIGURES
print("\n".join(sorted({item[1] for item in FIGURES})))
PY
  for lang in zh en; do
    name="${key#*/}"
    case "${key%/*}" in
        production) folder="tmp/studio/production-$lang" ;;
        window) folder="tmp/studio/v14/window-$lang" ;;
        screens) folder="tmp/studio/screens"; if [[ "$lang" = en ]]; then folder="$folder-en"; fi ;;
        *) echo "未知图片组 $key" >&2; exit 1 ;;
    esac
    src="$folder/$name.png"
    test -s "$src" || { echo "缺少 $src" >&2; exit 1; }
    cwebp -quiet -mt -m 4 -q 89 -sharp_yuv "$src" -o "$out/$lang-${key/\//-}.webp"
  done
done
echo "已更新网站界面图"
