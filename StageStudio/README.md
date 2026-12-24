# Stage Studio 1.7

Stage Studio 是运行在 macOS 上的离线舞台编辑器和演出播放器。演出可混排文字、图片、影片、音乐、音效与原生游戏。《主音归来》和《星火合奏》各有中英文两幕五页示例。四份演出和两份独立游戏均可编辑。

[协作约定](AGENTS.md) · [维护指南](维护指南.md) · [1.7 制作方案](1.7%20制作方案.md) · [1.6 制作方案](1.6%20制作方案.md) · [原始功能清单](1.6%20优化与新功能建议.md) · [教程网站](Tutorials/README.md) · [中文操作指南](操作指南.md) · [English User Guide](User%20Guide.md) · [验证记录](验证记录.md) · [预置素材来源](素材来源.md) · [新游戏类型接入](游戏类型接入.md)

**打开成品**　从 `dist/Stage Studio 1.7/` 启动“Stage Studio.app”。同机上有其他版本时，从新版应用内打开文件。在欢迎页打开《主音归来》，选第 04 页按 ⌘↩ 试玩，伴奏首拍后轻按一次 J、K 或 L 启动，预备小节结束后跟拍。Esc 返回编辑。

**同时改两份稿**　⌘O 可一次选择多份演出或游戏。标签栏用 ⇧⌘[、⇧⌘] 切换。节奏与乐谱、字幕与舞台提示、多音轨混音台、运动路径与曲线分别保留草稿。按 ⌘S 在工具里先应用再保存，在工程里只保存已应用的内容。⌘W 关闭当前标签。显示菜单可直接更改主题。

**调整形状和图片**　新图默认跟随选框拉伸，按 Shift 锁定拖动开始时的宽高比。旧稿沿用原有显示方式，选框按实际显示区域定位。首次编辑宽高后启用新规则。图片自带的透明区可通过裁切调整。

**从空白演出写谱**　⇧⌘G 打开游戏页库。点侧栏任意位置切换分类，选纯节奏谱并插入。进入“节奏与乐谱”的拍掌分谱，按 N，顶部选八分音符，再输入 C 和 G。按 0 写休止，按 ⌘↩ 应用。回到工程后按 ⌘↩ 试玩。要换主题，在游戏工作区用“玩法 → 页面样式 → 应用页面模板…”。

**AI 代理协作（MCP）**　在编辑器选择“制作 → AI 代理协作 (MCP)…”可开启本地 `AF_UNIX` 实时协作桥接（默认实时协作，可切到审阅或只读模式）并复制 MCP 配置。命令行可直接运行 `StageStudio --mcp` 以无头或实时代理模式接入 Antigravity、Claude、Cursor 或 Codex。详见[1.7 制作方案](1.7%20制作方案.md)。

**按功能查教程**　用“帮助 → 教程网站”，或浏览器打开 `dist/Stage Studio 1.7/教程网站/index.html`。10 组共 101 个主题，中英文各 101 篇。在编辑器选“帮助 → 当前功能教程”可直接查看当前对象或工具的用法。支持离线搜索正文、快捷键和两种语言的标题。每篇均有单独地址。维护文章或单独生成全站见[教程说明](Tutorials/README.md)。

**体验双监看**　在欢迎页选《星火合奏》，第 01 页按 ⌥⌘R 本机排练。按 N 出问句，按 → 看神奇移动。按 B 遮幕，中央继续显示当前页，右侧显示黑场。再按 B 恢复。切换备用、结算或帧提交延迟时也会并列。图钉可固定双画面。发行包里有 46 秒的“预览/00 星火合奏.mp4”，从第 32 秒开始对照遮幕与现场游戏。

**对照操作画面**　发行包中的“排练速查.html”收录 38 项双语图解，覆盖双监看、写谱、多文稿、画布、编排、动画和现场操作。可用方向键翻阅，点开原图或跳到影片中的示范段。配套的“预览”“教程网站”目录与两份操作指南须和页面一起移动。影片初始静音。

**制作与回退**　用“文件 → 工程版本…”保存改稿前的版本。按 ⇧ 或 ⌘ 加选对象，按 ⌘F 查找和替换。制作菜单提供母版、全局文字样式、字幕、舞台提示、节拍分析、混音、难度和动画工具。显示菜单可切换外观、管理停靠布局。最近工程、布局、工程版本库和自建动画预设留在本机。已应用到页面的内容随文稿保存。

**切换语言**　按 ⌘, 或用“显示 → 语言 · Language”。界面随本机语言选择切换，每个游戏自己的“观众提示”随文稿保存。将工作区改为英文不会改写已打开的中文字稿。要打开英文样本，选 File → Open Sample Show → The Return of the Tonic · English。

**预览转场**　按 ⇧⌘P 搜索命令和页码，或选第 02 页按 ⌥⌘T。悬停试看，单击应用。批量设置可从“浏览全部”多选后点画刷。建议先复制旧版演出，再使用新效果。共 13 种转场。保留 1.1.1、1.2、1.3 和 1.4 原件，避免旧应用重存后移除图像拉伸等新字段。

独立源码包包含完整的 `StageStudio/`。解压后在包含该目录的上一级运行下列命令。产品行为以本目录中的制作方案、源码和验证记录为准。构建不读取图册、旧版程序或外部音乐目录。

## 运行与构建条件

- 本次打包为 arm64，适用 Apple 芯片 Mac。实际使用的 SDL3 运行库要求 macOS 26.0 或更新版本。应用已内置该库、示例和媒体，可以离线使用。无需 Python、Homebrew 或外部素材目录。
- 本地构建采用临时签名，未使用 Developer ID 签名或 Apple 公证。若接收端拦截外来应用，优先从可信的源码在目标机重新构建。不要关闭系统安全检查。
- 构建机需要带 macOS SDK 的 Xcode 或 Command Line Tools、Swift、Python 3、SDL3 头文件和动态库、pkg-config、带 libx264 编码器的 FFmpeg。实测使用 Apple Swift 5.10 和 SDL3 3.4.14。只有构建、媒体检查及导出回放使用 FFmpeg。
- 脚本按本机架构构建。Swift 目标为 macOS 14，构建时按实际 SDL3 最低版本提高应用的最低系统要求。当前工具链可见 SDL3 版本高于 Swift 链接目标的警告。未验证 Intel 机型或更早系统。

所有命令从仓库根目录运行。已有开发依赖时可直接构建。

```sh
bash StageStudio/build.sh
open -n "dist/Stage Studio 1.7/Stage Studio.app"
```

只在缺少依赖的开发机按需安装。使用 Homebrew 时可执行 `brew install sdl3 pkg-config ffmpeg`。用 `xcrun --sdk macosx --show-sdk-path`、`swiftc --version`、`pkg-config --modversion sdl3` 和 `ffmpeg -encoders` 核对工具。

**构建产物**　默认位置是 `dist/Stage Studio 1.7/`。构建会生成配乐、影片、图标、教程网站和应用，写入 SDL3 许可，核验签名，创建并重开六份示例。再次构建会保留该目录已有的“示例”和内容不同的外置“教程网站”，以免覆盖用户文件。移机核验和制作发行版请选全新的输出目录。应用正在运行时，使用新的输出目录。生成干净的调试包可用以下命令。

```sh
bash StageStudio/build.sh --debug --output "$PWD/tmp/studio/开发版"
```

需要新的可编辑样本时，可从应用菜单打开示例副本并另存。也可将内置模板导出到一个新的目录。

```sh
app="$PWD/dist/Stage Studio 1.7/Stage Studio.app/Contents/MacOS/StageStudio"
"$app" --examples "$PWD/tmp/studio/新样本"
"$app" --check "$PWD/tmp/studio/新样本/主音归来.stageshow"
"$app" --check "$PWD/tmp/studio/新样本/节奏火锅.stagegame"
"$app" --lang en --check "$PWD/tmp/studio/新样本/The Return of the Tonic.stageshow"
"$app" --lang en --check "$PWD/tmp/studio/新样本/Hot Pot Rhythm.stagegame"
"$app" --check "$PWD/tmp/studio/新样本/星火合奏.stageshow"
"$app" --lang en --check "$PWD/tmp/studio/新样本/Sparks in Concert.stageshow"
```

`--lang en` 或 `--lang zh` 可临时指定本次启动的语言，不写入偏好。`--check` 读取清单、校验相对路径与内容哈希并检查播放计划。它不会启动演出。新构建的发行目录还可做移机检查，需保留原版六份示例。

```sh
bash StageStudio/Tools/verify-release.sh
```

该脚本先通过 macOS LaunchServices 从交付路径冷启动应用，不显示窗口。它还会将应用和六份示例复制到独立临时目录，检查实际加载路径、签名、许可文件、矢量图与示例素材，离开源码工作目录后重新生成六份文档，再比较依赖文件哈希。可用第一个参数指定解压后的发行目录。它只用于核对原版交付物，编辑过的示例请用单独的 `--check`。

## 制作完整交付包

只需要运行应用时用上方的 `build.sh`。交付给演出团队时可执行下面一条命令。它从源码重新生成应用、内置与独立教程、六份示例、排练速查和演示片，检查离线阅读并从 ZIP 解压复核。需图形会话、Metal 和 FFmpeg。

```sh
bash StageStudio/Tools/package.sh
```

默认写入新的 `dist/Stage Studio 1.7 交付/`，内含 `Stage Studio 1.7/`、同名 ZIP 和 `SHA256.txt`。可用第一个参数指定新目录。若目标已存在会退出，不替换已有交付物。在交付目录内运行 `shasum -a 256 -c SHA256.txt` 复核 ZIP。此命令只做本地打包，不发布文件。

## 自动检查与回放

先用 Python 3 标准库核对文档链接、测试注册、版本和离线教程。此检查可以离开 macOS 运行。原生测试和回放仍需 Mac。

```sh
python3 -B StageStudio/Tools/check.py
python3 -B StageStudio/Tools/check.py --list
bash StageStudio/Tools/test.sh --list
bash StageStudio/Tools/test.sh --suite 文稿与制作标签 --suite 工具草稿恢复
bash StageStudio/Tools/test.sh
STUDIO_TEST_RELEASE=1 bash StageStudio/Tools/test.sh
```

`check.py --list` 无需编译，显示普通组名和对应 Swift 文件。`test.sh --list` 从实际测试程序列出可用组，包括已提供旧文稿的条件组。可重复指定 `--suite`。所有名称校验成功后，按登记顺序每组只跑一次。测试程序按源码、编译脚本和工具链信息复用，调试版与优化版分开。需要完全重编测试程序时设置 `STUDIO_REBUILD=1`。已编译且代码未变时可直接用 `tmp/studio/StudioTests --suite "SDL 虚拟手柄"`。可选的旧稿测试用法见下文。

```sh
bash StageStudio/Tools/relay-film.sh
bash StageStudio/Tools/transition-film.sh
bash StageStudio/Tools/sparks-film.sh
```

**单独重建速查页**　运行 `bash StageStudio/Tools/rehearsal-guide.sh`。脚本调用同一套界面测试和影片导出器，在 `tmp/studio/排练速查/` 生成 35 张 PNG、3 部 MP4、两份演示事件表、教程网站、双语速查页及指南。可用第一个参数指定新的目录。该步骤需要图形会话和 FFmpeg。只构建应用时不必运行它。

**检查完整发行包的离线页面**　以下操作用非持久的 WebKit 会话加载速查和教程，窗口保持隐藏。仅有应用和独立教程时，使用[网站检查](Tutorials/README.md)即可。

```sh
bash StageStudio/Tools/swiftc.sh -parse-as-library StageStudio/Tools/VerifyOffline.swift -o tmp/studio/VerifyOffline
tmp/studio/VerifyOffline "dist/Stage Studio 1.7 交付/Stage Studio 1.7"
```

测试组入口在 [TestMain.swift](Tests/TestMain.swift)。普通全量检查包含离屏窗口、虚拟手柄、Metal 纹理读回、音视频解码与五页往返。用有图形会话和 Metal 设备的本机运行。独立运行组名拼写错误时会列出所有可用组。中文和英文界面分别写入 `tmp/studio/screens/`、`tmp/studio/screens-en/`，新增制作面板与双监看分别写入 `tmp/studio/production-zh/`、`tmp/studio/production-en/`，同窗往返保存在 `tmp/studio/language-switch/`。接奏回放、关键帧和事件表写入 `tmp/studio/relay/`。静音转场对比片为 `tmp/studio/转场预览.mp4`。双画面演示片与操作记录保存在 `tmp/studio/sparks/`。回放由实际判定和渲染代码生成，输入来自测试脚本。离线混音不会启动扬声器。

以下检查会启动本机音视频设备链路，程序内部静音，不改变系统音量。第一条生成或复用测试媒体，第二条开启静音集成检查。分别对中英文《主音归来》运行两遍五页联排，逐页统计时钟刷新间隔和 1920×1080 离屏合成耗时。中英文《星火合奏》每种语言各跑一遍，另接 640×200 离屏观众视图，核对动画、遮幕与恢复回执。每遍会生成一份 CSV。

```sh
bash StageStudio/Tools/media.sh
STAGE_MEDIA_MUTED_VIDEO="$PWD/tmp/studio/media/nocturne.mp4" \
STAGE_MEDIA_MUTED_TRACK="$PWD/tmp/studio/media/rhythm-hotpot.wav" \
bash StageStudio/Tools/test.sh
STUDIO_TEST_RELEASE=1 bash StageStudio/Tools/test.sh --muted-dress tmp/studio/联排
tmp/studio/StudioTests-optimized --muted-dress-en tmp/studio/英文联排
tmp/studio/StudioTests-optimized --sparks-dress tmp/studio/中文星火
tmp/studio/StudioTests-optimized --sparks-dress-en tmp/studio/英文星火
```

普通全量测试不要求安装旧版。有未编辑的 1.1.1 出厂示例时，可在测试前设置 `STUDIO_LEGACY_EXAMPLES` 指向其“示例”目录，增加原始文稿迁移、重开和撤销验证。有原始 1.2 示例时，将 `STUDIO_12_EXAMPLES` 指向其“示例”目录，可追加中英文演出与游戏回归。设置 `STUDIO_13_EXAMPLES` 可在同窗打开 1.3 的全部六份原稿，核对拉伸、另存、撤销及原文件保护。旧包仅作为输入，重存到系统临时目录。

要覆盖发行时的附加测试，除三组旧稿外，还需设置 `STUDIO_SCORE_SNAPSHOTS` 为窗口图输出目录，`HIT_AREA_SNAPSHOT` 为已有目录里的 PNG 输出路径。两者都不设置时跳过额外取图。

## 源码入口

| 目录 | 主要职责 |
| --- | --- |
| [Application](Sources/Application/) | 应用入口、系统菜单、窗口、键盘、声卡识别、观众屏路由 |
| [Editor](Sources/Editor/) | 欢迎与最近工程、工作区停靠、画布多选、查找替换、制作面板、动画与字幕轨、游戏与写谱 |
| [Tutorials](Tutorials/) | 离线双语文章、目录与全文索引、静态网站构建和浏览器检查 |
| [Core](Sources/Core/) | 工程结构、版本存档、母版与样式、曲线与触发器、字幕、演出与游戏包、自动恢复和示例 |
| [Games](Sources/Games/) | 类型注册、游戏实例、节奏与拍位、分谱、动作绑定、示例编排 |
| [Input](Sources/Input/README.md) | SDL3 事件、认领、去抖与独立键盘接管 |
| [Media](Sources/Media/) | 自动节拍分析、音视频预载、AVAudioEngine 混音及声像、视频取帧、同步、循环和故障重建 |
| [Playback](Sources/Playback/) | 演出快照、时间与输入仲裁、分支、双监看、现场混音、倒计时、性能统计和放映记录 |
| [Render](Sources/Render/) | Core Graphics 舞台合成、文字与节奏谱、SpriteKit 和 Metal 观众输出 |
| [Resources](Resources/) 和 [Tools](Tools/) | 可编辑 SVG、文档类型声明、图标生成与示例音视频合成 |

工程格式版本与软件版本分开记录。`.stageshow` 和 `.stagegame` 都是含 `manifest.json` 与 `Media/` 的文件包。请整体复制，避免手动替换包内单个文件。实验媒体、构建缓存和输出分别留在 `tmp/studio/` 与 `dist/`，源码目录只保留可重建内容。
