# Stage Studio 1.7（170）

**本发行包适用于搭载 Apple 芯片、运行 macOS 26.0 或更高版本的 Mac。** 请在解压后的“Stage Studio 1.7”文件夹中双击打开 `Stage Studio.app`。如果电脑上同时保留了旧版 Stage Studio，请先打开本文件夹里的应用，再从菜单栏选择“文件 → 打开…”载入文稿。修改旧工程前，建议先按 `⇧⌘S` 另存一份工作副本。

## 五分钟快速上手

1. **自由拉伸与等比缩放**：按 `⌘N` 新建空白演出，插入一个圆形。直接拖动四边可把它拉成任意宽高的椭圆；按住 `Shift`（`⇧`）拖动四角，即可锁定当前比例缩放。
2. **插入互动游戏并换装**：按 `⇧⌘G` 打开游戏页库，在左侧点击“游戏”分类，先选干净通用的**“纯节奏谱”**插入页面。想切换成火锅或接力视觉主题时，双击舞台游戏区，在“玩法 → 页面样式”中点**“应用页面模板…”**即可保留分谱一键换肤。
3. **用蓝色光标写拍掌谱**：打开“节奏与乐谱”标签页的**拍掌分谱**，点选一个音符后按 `N` 进入输入模式，在顶部工具栏点选 `1/8`，依次按键盘 `C`、`G` 写入两个八分音符（蓝色光标会自动向前推进一拍），最后按 `⌘↩`（应用到游戏页）把草稿写回舞台。
4. **多文稿与草稿蓝点**：按 `⌘O` 可一次打开多份演出或独立游戏，用 `⇧⌘[` 和 `⇧⌘]` 左右切换标签。**工程标签上的蓝点**代表文件尚未保存到磁盘；**工具标签上的蓝点**代表草稿尚未应用回页面。
5. **AI 代理协作（MCP）**：选择“制作 → AI 代理协作 (MCP)…”（或在 `⇧⌘P` 搜索 `MCP`），打开顶部开关即可启用本地实时协作（单步 `⌘Z` 可撤销，首次修改前自动保留安全副本），也可切换为审阅或只读模式，一键复制 MCP 配置与导出 Agent Skill。
6. **随时查看图文教程**：对眼前的面板拿不准时，点菜单“帮助 → 当前功能教程”即可直达对应说明；也可直接打开文件夹内的 `教程网站/index.html`，按 `⌘K` 搜索全部 101 篇双语教程。完整发行包另附含 35 张界面图与 3 部示范片的 `排练速查.html`。

**保存前先看一眼当前在哪个标签页：** 在工具标签里按 `⌘S`，会先自动应用当前这份工具草稿、再保存所属工程；在工程标签里按 `⌘S`，则只保存已经应用的内容，其他工具标签里未应用的草稿仍会原样保留。

本版本采用本机临时签名（ad-hoc），未经 Apple 公证。若传输到其他 Mac 后被系统安全策略拦截，可在目标机从可信源码本地执行 `bash StageStudio/build.sh` 重新构建，请勿关闭系统安全防护。正式演出前，务必在剧场现场完成手柄、观众大屏与返听音响的实测核对。

**开演前核对**：首选声卡断开时须重新连接或在“设备与输出”明确重选，软件不会自动回退。控制台锁定后须先按 `⌃⌘L` 解锁才能退出。跟拍合录未收到有效输入的声部保留原谱；录完先检查草稿再应用。

## Start here

This release runs on Apple silicon Macs with macOS 26.0 or later. Launch `Stage Studio.app` from the extracted `Stage Studio 1.7` folder, then open your projects from inside the app. Press `⇧⌘S` to save a separate working copy before updating older shows, and press `⌘,` (or choose **显示 → 语言 · Language → English**) to switch the workspace to English.

- **Insert a game slide**: Press `⇧⌘G` and choose **Rhythm Only** for a clean, neutral starting point—**Part Relay** and **Hot Pot Rhythm** are optional editable visual templates you can apply or swap anytime.
- **Write a clap rhythm**: In **Rhythm & Score → Clap Parts**, select a note, press `N` to turn on the blue input cursor, pick `1/8` in the top bar, and type `C` then `G`. Press `⌘↩` (**Apply to Game Slide**) to commit your draft back to the slide.
- **Multi-document & tool tabs**: Use `⌘O` to open several shows or standalone games side by side. A blue dot marks unsaved disk changes on a document tab, or an unapplied draft on a tool tab. Pressing `⌘S` inside a tool tab applies that draft first before saving its parent show, while leaving other open tool drafts untouched.
- **AI agent collaboration (MCP)**: Open **Production → AI Agent Collaboration (MCP)…** (or search `MCP` in `⇧⌘P`) to turn on the local `AF_UNIX` bridge (defaults to **Live Apply** with single-step `⌘Z` undo and an automatic session safety copy; **Review** and **Read-Only** modes are also available). Copy the MCP config JSON or export the bundled Agent Skill, or run `StageStudio --mcp` headlessly on `.stageshow` and `.stagegame` files.
- **Context-sensitive offline tutorials**: Choose **Help → Tutorial for Current Tool**, or open `教程网站/en/index.html` in your browser and press `⌘K` to search all 101 bilingual guides. The complete distribution also includes the illustrated quick-reference `排练速查.html` (with an English toggle) and three demo videos.

This local build is ad-hoc signed and has not been notarized by Apple. If macOS blocks a transferred copy, rebuild locally from trusted source (`bash StageStudio/build.sh`) rather than disabling system security protections. Always verify controllers, external displays, and audio latency on site at the venue before curtain.

Before playback, reconnect a missing preferred interface or explicitly choose another output in Devices & Output; there is no silent fallback. Unlock a locked console with `⌃⌘L` before exiting. In multi-part tap recording, parts without valid input retain their score; review the draft before applying.
