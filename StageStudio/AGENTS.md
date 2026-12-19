# Stage Studio 开发约定

适用于本目录的 Swift 应用、测试、教程和构建工具。所有命令在包含 `StageStudio/` 的上一级运行。仅有独立源码时，也可以按本页操作。

## 从改动找入口

1. 先读 [README](README.md) 的运行条件，再按[维护指南](维护指南.md)定位源文件和测试组。新增玩法读[游戏类型接入](游戏类型接入.md)，改教程读[网站说明](Tutorials/README.md)，处理手柄读[输入说明](Sources/Input/README.md)。
2. 确认操作发生在文稿、工具草稿、排练还是演出。先用相应的 `Tests/` 用例复现问题，再改负责这项行为的对象。同一手势或工具提交只产生一次可撤销操作。
3. 产品名在中英文里都写 **Stage Studio**。界面文案用 `L(中文, 英文)`。切界面语言不能改作者的剧本、谱面和观众提示。操作变化需更新两种语言的指南和对应教程。
4. 优先修改源码与可重建的资源。`tmp/studio/`、`dist/`、用户文稿和本机素材目录不作为源码。不要覆盖已编辑的示例或清理其他人的输出。

## 容易破坏的行为

- 文稿拥有选区、素材、撤销和恢复状态。工具只向来源文稿、来源页和目标对象合并自己负责的字段。对象被删或字段冲突时保留草稿。详见 [DocumentTabs](Sources/Editor/DocumentTabs.swift) 和 [ToolTabs](Sources/Editor/ToolTabs.swift)。
- 工程包保存相对引用与稳定 ID。读取失败保留原件。修改持久字段要验证旧稿、未知类型及其素材的打开、复制、保存和重开。发行版本、工程格式版本与游戏数据版本分别维护。
- [ShowPlayer](Sources/Playback/ShowPlayer.swift) 持有演出快照。一次按下沿只产生一次输入，输入反馈与节奏命中独立。判定使用媒体时间，绘制不能推进时钟、计分或播音。遮幕只影响观众输出。
- 新玩法在 `GameRegistry.builtInModules` 登记。模板负责谱面、造型和动作，游戏上报结果，由 `PageFlow` 决定何时跳页。测试专用类型不能进入发行应用。
- 产品配图使用可编辑 SVG、程序绘制、实际界面截图或获授权的非生成素材。更新[素材来源](素材来源.md)，不使用 AI 生成图片或私有演出素材。

## 验证和交接

```sh
python3 -B StageStudio/Tools/check.py
bash StageStudio/Tools/test.sh --list
bash StageStudio/Tools/test.sh --suite 文稿与制作标签 --suite 工具草稿恢复
```

第一条可以离开 Mac 执行。后两条需要 macOS 工具链，按实际变更选择测试组。新测试放在 `Tests/`，并在 [TestMain.swift](Tests/TestMain.swift) 登记。涉及共享文档格式、输入时钟、放映或发行脚本时，补跑[全套和构建检查](README.md)。报告命令、结果、环境和未实测项。离屏窗口、键盘和虚拟手柄的结果不代表真实控制器、观众屏或返听延迟已通过现场验证。
