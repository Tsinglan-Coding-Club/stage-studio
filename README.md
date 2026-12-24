# Stage Studio

**面向互动演出的 macOS 离线编辑器与播放器。** 在同一份工程中编排幻灯片、动画、字幕、影音和节奏游戏。操作员可以同时监看当前页与观众输出，在遮幕时继续操作。应用和离线教程均提供中文与英文。

[中文操作指南](StageStudio/操作指南.md) · [English User Guide](StageStudio/User%20Guide.md) · [快速上手](StageStudio/先读我%20·%20Start%20Here.md) · [构建与验证](StageStudio/README.md) · [维护指南](StageStudio/维护指南.md)

![Stage Studio 的多文稿编辑器](StageStudio/Tutorials/images/zh-window-documents.webp)

## 从源码运行

本仓库包含应用、测试、可编辑矢量素材、示例生成器和离线教程。构建使用 macOS SDK、Swift、Python 3、SDL3、pkg-config 和带 libx264 的 FFmpeg。在装有 Xcode 或 Command Line Tools 的 Mac 上打开终端，缺少开发依赖时可用 `brew install sdl3 pkg-config ffmpeg` 补齐。

```sh
git clone --branch codex/stage-studio-1-5 https://github.com/Tsinglan-Coding-Club/stage-studio.git
cd stage-studio
bash StageStudio/build.sh
open -n "dist/Stage Studio 1.7/Stage Studio.app"
```

构建会合成媒体，生成四份演出、两份独立游戏和教程网站。应用可离线运行。当前测试机为 Apple 芯片 Mac，实测 SDL3 运行库要求 macOS 26.0 或以上。脚本根据本机库调整最低系统版本，采用本地临时签名。已编辑过的示例会在再次构建时保留。

要在本机生成带演示片、排练速查及校验文件的 ZIP，运行 `bash StageStudio/Tools/package.sh`。脚本会检查离线页面并从压缩包解压复核，具体说明见[完整交付包](StageStudio/README.md#制作完整交付包)。

## 试一次排练

1. 在欢迎页选择《星火合奏》，在第 01 页按 ⌥⌘R 开始本机排练。按 N 触发问句，按 → 翻页。
2. 按 B 遮幕，观察当前页和观众输出的差异，再按 B 恢复。
3. 到第 04 页，伴奏首拍后用 J、K 或 L 启动。等预备小节结束，再按对应玩家的分谱跟拍。按 Esc 退出。
4. 按 ⌘, 切换语言。通过“帮助 → 当前功能教程”查找对应操作。独立教程网站位于构建目录的 `教程网站/index.html`。

![三人节奏游戏，右侧显示遮幕后观众看到的画面](StageStudio/Tutorials/images/zh-production-game-blackout.webp)

## 开发与维护

| 任务 | 入口 |
| --- | --- |
| 接手工作 | [协作约定](AGENTS.md) · [术语表](CONTEXT.md) · [代码和测试索引](StageStudio/维护指南.md) |
| 新增游戏或模板 | [游戏类型接入](StageStudio/游戏类型接入.md) · [无音乐示例](StageStudio/Sources/Games/ColorCue.swift) |
| 更新教程和素材 | [网站维护](StageStudio/Tutorials/README.md) · [素材来源](StageStudio/素材来源.md) |
| 复核版本 | [1.7 制作方案](StageStudio/1.7%20制作方案.md) · [1.6 制作方案](StageStudio/1.6%20制作方案.md) · [验证记录](StageStudio/验证记录.md) |

```sh
# Python 3 与 Bash 即可进行源码和离线网站检查
python3 -B StageStudio/Tools/check.py

# Mac 原生检查。省略 --suite 可跑全套
bash StageStudio/Tools/test.sh --suite 通用页面模板 --suite 演出流程
```

键盘、虚拟手柄和离屏窗口可用于排练与回归。真实 Joy-Con、返听延迟、外接显示和现场恢复仍需在场地核验。

本项目使用 [MIT License](LICENSE)。应用随附 SDL3 许可，示例素材和构建工具说明见[素材来源](StageStudio/素材来源.md)。
