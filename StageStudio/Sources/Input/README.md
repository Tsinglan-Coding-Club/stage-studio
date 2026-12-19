# macOS 原生手柄输入与归属

`ControllerHub` 在主线程启动、轮询和停止。建议主 RunLoop common 模式约 2ms 轮询。`onPress(player, hostTime)` 同步回调，玩家编号固定 0～2，时间与 `ProcessInfo.processInfo.systemUptime` 同源。宿主可立即发拍手声再交给判定。蓝牙及系统调度延迟仍须现场测量。

## 认领与恢复

新接入的手柄不按发现顺序分配玩家。操作员为 A、B、C 逐个点击「按键认领」，参与者先松开再按配置键；该次只认领，不发声、不计分。认领只截获未认领设备或目标玩家原设备；其他玩家的手柄继续正常发送拍掌，其边沿与时间状态也不会被重置。也可在设备菜单明确指定，已被其他人使用的手柄不可重复选择。默认 SDL 原始按键编号 1，可修改并须现场核对。

只有非空且在已连接设备中唯一的硬件序列号（含 vendor/product 命名空间）才可记忆归属。映射写在本机 UserDefaults 的 `StageStudio.controllerSerialAssignments.v1`，不写进演出工程。掉线保留原玩家位置；唯一已知序列号可恢复原槽。无序列号、同名或重复序列号不会按枚举顺序自动认领，须操作员重新认领。已连接槽位不重排。

手柄长按一次只发一次，松开达到 40ms 才可再次触发。接入、换键、认领时已按住的键必须先松开。认领按下会被消费。超过 250ms 的陈旧事件不补发。

「用键盘」是明确的单人接管，禁用该人的手柄拍掌，即使手柄重连也不取消接管。点击重新认领或选择设备才切回手柄。键盘处理端须检查 `hub.allowsKeyboard(player:)`，忽略 `isARepeat`，使用独立 `ButtonGate`，焦点丢失时重置。初始未认领的三人均可用键盘。

`ControllerAssignment(model:)` 可嵌入设置页和演出控制台，内部直接观察 hub 的 `@Published assignments`。既有宿主的名字与总状态可由 `hub.onChange = { [weak model] in model?.refreshInputs() }` 同步；不要在此改变演出文档。可继续定时 `refreshInputs()`。

## 构建与验证

[共用编译脚本](../../Tools/compile.sh) 通过 `pkg-config` 读取 SDL3 的头文件与动态库目录。本目录不初始化 SDL 音频／视频，发布加载路径由宿主脚本处理。

`runInputTests()` 只模拟按键与纯归属状态，hub 使用 `defaults: nil`，不读写用户默认值、不启动 SDL、不测试真实硬件。覆盖掉线、无序列号同名重插、唯一及重复序列号、原槽恢复、键盘接管及重连长按。真实三只手柄同步、蓝牙重连、返听及投屏仍需现场复测。
