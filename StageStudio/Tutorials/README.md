# Stage Studio 教程网站

打开 `dist/Stage Studio 1.6/Stage Studio.app` 启动应用。发行目录打开“教程网站/index.html”，英文入口为“教程网站/en/index.html”。应用内选择“帮助 → 教程网站”会按界面语言打开内置版本。选“帮助 → 当前功能教程”会直接打开对应工具或对象的说明页。独立站点和应用内站点使用同一套来源，支持直接用浏览器打开本机文件，也可以整体放到静态服务器的任意子目录。

## 从源码构建

从含有 `StageStudio/` 的上级目录执行。只需要 Python 3 标准库，图片已经随源码提供。构建会拒绝覆盖已有内容，重建时请指定新的输出目录。

```sh
python3 -B StageStudio/Tutorials/build.py tmp/studio/教程预览
python3 -B StageStudio/Tutorials/verify.py tmp/studio/教程预览
open tmp/studio/教程预览/index.html
```

`StageStudio/build.sh` 会自动生成并检查应用内的 `Contents/Resources/Tutorials` 以及旁边的独立站点。若原目录有不同的独立网站，脚本会留下原文件。要完整验证新版本，可用 `--output` 指定新目录。

## 增补一项功能

1. 在 `catalog.py` 的 `GROUPS` 中放入一个简短的英文文件名。顺序决定分组、前一篇和后一篇。若要支持习惯叫法、其他语言或快捷键，在 `ALIASES` 添加搜索词。
2. 分别编写 `lessons/文件名.zh.md` 与 `lessons/文件名.en.md`。两篇各有一个一级标题、一段导语和 2 到 6 个二级标题。每段单独占一行，步骤从 1 连续编号。支持无序列表、加粗、行内代码和以 `> ` 开头的说明。
3. 先写操作入口、具体动作和可见结果，说明会覆盖什么以及如何撤销。两种语言的按钮名分别按真实界面核对。需要配图时在 `FIGURES` 登记文章、截图键与两种语言的图注。
4. 运行构建与检查。确认中英文互切后保留同一主题，输入快捷键可以搜到文章。新增功能后同步更新应用内指南中列出的总数。

## 界面图与截图清单

原[截图任务清单](截图任务清单.md)的 44 组中英文截图已全部补齐，另加了 3 组补图。清单提供每组图片的链接、所在章节和重拍步骤。配图来自 Stage Studio 的中英文示例、离屏编辑器和控制台，统一编码为 WebP。首页装饰来自项目内的可编辑 SVG。

- **文章配图**　在 `catalog.py` 的 `FIGURES` 中登记图片和双语图注。中英文文件保存在 `images/` 下，如 `zh-window-score-notes.webp` 与 `en-window-score-notes.webp`。
- **指定章节的配图**　在 `SCREENSHOT_REQUESTS` 中登记图片、所属章节（`section`）、画面重点、重拍步骤与双语图注。若缺少某种语言的 WebP，该语言的页面会显示占位卡。补图后重新构建即可点击放大。
- **批量更新截图**　先运行 `bash StageStudio/Tools/test.sh`，按清单补拍需要更新的画面，再运行 `bash StageStudio/Tutorials/capture.sh`。转码脚本使用 `cwebp` 将 `tmp/studio/` 下的 PNG 写入 `images/`。指定章节的截图若没有对应 PNG，脚本会保留已有 WebP。重新构建后核对两种语言的页码、画面与图注。

## 可选的浏览器检查

`verify.py` 会核对 Stage Studio 标题与导航品牌，并拒绝页面中的旧产品名；也会核对语言、正文、标题、唯一锚点、相对链接、配图和全文索引。浏览器回归另需本机 Chrome、Node.js 和 `playwright-core`。可将依赖装在单独的临时目录中。已验证使用 playwright-core 1.68.2。可用 `CHROME_PATH` 指定浏览器可执行文件。

```sh
npm install --prefix tmp/studio/教程检查 --no-save --no-package-lock playwright-core@1.68.2
NODE_PATH="$PWD/tmp/studio/教程检查/node_modules" \
  node StageStudio/Tutorials/verify-ui.cjs tmp/studio/教程预览 tmp/studio/教程检查/预览图
```

浏览器在独立的无头离线会话中逐页检查 1320、360 和 320 像素宽度，另测目录、全文搜索、键盘、语言、图片放大、打印和关闭脚本后的正文阅读。站内切换两种语言后，分别用 100 篇中文标题和 100 篇英文标题检索，400 次查询都应把目标页放在首位。常用说法和完整问句也有独立检查。发行网站没有网络请求和运行时安装步骤。只分发生成的整个网站目录即可，源码和测试工具不必放到服务器。
