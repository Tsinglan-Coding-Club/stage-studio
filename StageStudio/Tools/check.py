#!/usr/bin/env python3
"""无需 macOS SDK 的源码检查。另用 test.sh 验证 Swift 行为。"""
import argparse
from collections import Counter
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
from urllib.parse import unquote, urlsplit

sys.dont_write_bytecode = True
from release_version import read_versions, render_guide

ROOT = Path(__file__).resolve().parents[1]
TESTS = ROOT / "Tests"


def require(value, message):
    if not value:
        raise ValueError(message)


def registered_suites():
    """仅检查约定的普通测试入口。需外部旧稿的条件组由 Swift 程序列出。"""
    source = (TESTS / "TestMain.swift").read_text(encoding="utf-8")
    pairs = re.findall(r'\(\s*"([^"]+)"\s*,\s*(run\w+Tests)\s*\)', source)
    require(pairs, "Tests/TestMain.swift 中找不到普通测试组")
    for items in zip(*pairs):
        repeated = [item for item, count in Counter(items).items() if count > 1]
        require(not repeated, f"重复登记的组名或函数 {repeated}")
    files = {}
    for path in TESTS.rglob("*.swift"):
        text = path.read_text(encoding="utf-8")
        for entry in re.findall(r"^(?:@MainActor\s+)?func\s+(run\w+Tests)\s*\(\s*\)", text, re.M):
            require(entry not in files, f"测试入口重复 {entry} · {path}")
            files[entry] = path.relative_to(ROOT)
    registered = {fn for _, fn in pairs}
    missing = sorted(registered - files.keys())
    extra = sorted(files.keys() - registered)
    require(not missing, f"找不到已登记的无参测试函数 {missing}")
    require(not extra, f"测试函数尚未在 Tests/TestMain.swift 登记 {extra}")
    return {name: files[fn] for name, fn in pairs}


def check_docs(suites):
    links = 0
    for path in ROOT.rglob("*.md"):
        for line, text in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
            for href in re.findall(r"\[[^]]*\]\(([^)]+)\)", text):
                url = urlsplit(href.strip("<>"))
                if url.scheme or not url.path:
                    continue
                target = (path.parent / unquote(url.path)).resolve()
                require(ROOT in target.parents and target.exists(),
                        f"{path.relative_to(ROOT)}:{line} · 无法在独立源码内定位 {href}")
                links += 1
    guide = (ROOT / "维护指南.md").read_text(encoding="utf-8")
    # 维护表最后一列用行内代码标出组名，改名后及时指出失效位置。
    for line, text in enumerate(guide.splitlines(), 1):
        if text.startswith("|") and text.endswith("|"):
            for name in re.findall(r"`([^`]+)`", text.split("|")[-2]):
                require(name in suites, f"维护指南.md:{line} · 没有测试组 {name}")
    print(f"文档 · {links} 处本地链接 · {len(suites)} 组常规测试均可定位", flush=True)


def check_release():
    version, build = read_versions()
    with (ROOT / "Resources/Info.plist").open("rb") as source:
        info = plistlib.load(source)
    for key in ("CFBundleName", "CFBundleDisplayName"):
        require(info[key] == "Stage Studio", f"Info.plist · {key} 应为 Stage Studio")
        for locale in ("en", "zh-Hans"):
            path = ROOT / "Resources" / (locale + ".lproj") / "InfoPlist.strings"
            values = re.findall(rf'"{key}"\s*=\s*"([^"]+)"\s*;', path.read_text(encoding="utf-8"))
            require(values == ["Stage Studio"], f"{path} · {key} 应为 Stage Studio")
    page = render_guide()
    require(f"Stage Studio {version}" in page and "@VERSION@" not in page, "速查页版本不一致")
    for script in ROOT.rglob("*.sh"):
        subprocess.run(["bash", "-n", str(script)], check=True)
    print(f"Stage Studio {version} ({build}) · 应用名称、速查页和 Bash 语法通过", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="仅列出常规测试组及其 Swift 文件")
    args = parser.parse_args()
    suites = registered_suites()
    if args.list:
        for name, source in suites.items():
            print(f"{name}\t{source}")
        return
    check_docs(suites)
    check_release()
    with tempfile.TemporaryDirectory(prefix="StageStudio-check-") as work:
        for tool in ("build.py", "verify.py"):
            subprocess.run([sys.executable, "-B", str(ROOT / "Tutorials" / tool),
                            str(Path(work) / "site")], check=True)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"检查失败 · {error}")
