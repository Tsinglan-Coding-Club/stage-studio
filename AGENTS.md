# Stage Studio 仓库约定

这里维护 macOS 上的离线舞台编辑器和演出播放器。产品名在两种界面语言中都使用 **Stage Studio**。项目说明使用中文，产品界面、操作指南与教程同时维护中文和英文。

- 从[仓库说明](README.md)和[术语表](CONTEXT.md)了解产品。进入应用目录前阅读 [StageStudio/AGENTS.md](StageStudio/AGENTS.md)，按[维护指南](StageStudio/维护指南.md)选择最小的改动入口和回归组。
- 在仓库根目录执行 `python3 -B StageStudio/Tools/check.py` 做快速检查。`python3 -B StageStudio/Tools/check.py --list` 可查普通测试组和对应文件。Swift 编译、原生测试与发行核验按[构建说明](StageStudio/README.md)执行。
- 现有应用、示例和测试完全来自 `StageStudio/`。本机音乐、演出工程、恢复副本、测试输出、签名材料和设备信息留在本地。不要把旧项目目录或生成的 `dist/` 加入提交。
- 先确认现有改动的归属，只处理本次任务的文件。多人协作时明确每人负责的文件，保留他人的修改。区分设计目标、代码行为、软件验证和现场实测。交付时说明做过的检查和未覆盖项。
