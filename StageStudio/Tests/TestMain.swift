import AppKit
import Foundation

private var assertionCount = 0
private struct TestFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
func expect(_ condition: @autoclosure () throws -> Bool, _ message: String, file: StaticString = #fileID, line: UInt = #line) throws {
    assertionCount += 1
    guard try condition() else { throw TestFailure(message: "\(file):\(line)  \(message)") }
}

@main enum StudioTests {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.dropFirst().first != "--list" {
            _ = NSApplication.shared
            NSApp.appearance = NSAppearance(named: .aqua)
        }
        if args.count == 3 && ["--muted-dress", "--muted-dress-en"].contains(args[1]) {
            let english = args[1] == "--muted-dress-en"
            StudioLanguage.current = english ? .english : .chinese
            do { try MutedDressCheck.run(folder:URL(fileURLWithPath:args[2],isDirectory:true), english:english);return }
            catch { fputs(error.localizedDescription+"\n",stderr);exit(1) }
        }
        if args.count == 3 && ["--sparks-dress", "--sparks-dress-en"].contains(args[1]) {
            let english = args[1] == "--sparks-dress-en"
            StudioLanguage.current = english ? .english : .chinese
            do { try SparksDressCheck.run(folder: URL(fileURLWithPath: args[2], isDirectory: true), english: english); return }
            catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
        }
        if args.count == 3 && args[1] == "--sparks-film" {
            do { try SparksFilm.render(in: URL(fileURLWithPath: args[2], isDirectory: true)); return }
            catch { fputs(error.localizedDescription + "\n", stderr); exit(1) }
        }
        if args.count == 2 && args[1] == "--transition-film" {
            do { try TransitionFilm.render(); return }
            catch { fputs(error.localizedDescription + "\n",stderr); exit(1) }
        }
        if args.count == 3 && args[1] == "--relay-film" {
            do { try RelayFilm.render(in: URL(fileURLWithPath:args[2],isDirectory:true)); return }
            catch { fputs(error.localizedDescription + "\n",stderr); exit(1) }
        }
        var suites: [(String, () throws -> Void)] = [
            ("产品名与本机资料", runProductTests),
            ("标签窗口", runTabWindowTests),
            ("情境教程", runTutorialRouteTests),
            ("文稿与制作标签", runDocumentTabTests),
            ("工具草稿恢复", runToolRecoveryTests),
            ("图片与图形拉伸", runResizeRegressionTests),
            ("整窗自由拉伸", runResizeWindowTests),
            ("页面与控件热区", runHitAreaTests),
            ("通用页面模板", runTemplateNeutralityTests),
            ("写谱工具栏", runScoreToolbarTests),
            ("乐谱刻印", runScoreEngravingTests),
            ("连续谱面", runScorePageTests),
            ("制作面板与现场监看", runStudioProductionInterfaceTests),
            ("制作工具全流程", runStudioProductionTests),
            ("双监看与计时", runProgramMonitorTests),
            ("节拍分析", runBeatAnalysisTests),
            ("写谱采用分析", runScoreAnalysisApplyTests),
            ("版本历史", runVersionHistoryTests),
            ("外观主题", runStudioThemeTests),
            ("欢迎页与最近工程", runWelcomeTests),
            ("面板停靠与布局", runDockWorkspaceTests),
            ("母版与文字样式", runMasterStyleTests),
            ("全局查找替换", runFindReplaceTests),
            ("多对象编辑", runMultiSelectionTests),
            ("运动路径和曲线", runMotionPathTests),
            ("动画触发器", runAnimationTriggerTests),
            ("动画预设与格式刷", runAnimationBrushTests),
            ("神奇移动", runMagicMoveTests),
            ("混音编辑", runMixerEditingTests),
            ("混音回放", runMixerPlaybackTests),
            ("难度版本", runDifficultyTests),
            ("字幕与提示", runCaptionCueTests),
            ("舞台轨道", runStageTrackTests),
            ("整窗语言切换", runLiveLanguageTests),
            ("双语文稿", runStudioLanguageTests),
            ("批量转场与选页", runTransitionBatchTests),
            ("命令搜索", runCommandPaletteTests),
            ("起音替换保护", runOnsetSafetyTests),
            ("转场播放", runTransitionPlaybackTests),
            ("转场渲染", runTransitionRenderTests),
            ("转场检查器", runTransitionInspectorTests),
            ("英文演出示例", runEnglishSampleTests),
            ("英文窗口", runEnglishInterfaceTests),
            ("画布指针与文字", runCanvasPointerTests),
            ("整窗指针派发", runPointerWindowTests),
            ("游戏画布指针", runGamePointerTests),
            ("时间轴指针", runTimelinePointerTests),
            ("波形与速度指针", runAudioPointerTests),
            ("音符与入场指针", runNotePointerTests),
            ("动作时间轴指针", runMotionPointerTests),
            ("素材库", runResourceBrowserTests),
            ("演讲者视图", runPresenterTests),
            ("现场操作保护", runOperatorSafetyTests),
            ("显示路由", runDisplayRoutingTests),
            ("演出前检查", runPreflightTests),
            ("找回素材", runPackageRepairTests),
            ("恢复与重开", runEditorRecoveryTests),
            ("画布文字", runInlineTextTests),
            ("SDL 虚拟手柄", runVirtualJoystickTests),
            ("纹理上传", runSurfaceUploadTests),
            ("入场数字与拖动", runJoinEditingTests),
            ("输入", runInputTests),
            ("设备分配", runAssignmentTests),
            ("恢复存储", runRecoveryTests),
            ("媒体裁切", runMediaCropTests),
            ("幻灯片库", runSlideLibraryTests),
            ("页面浏览", runPageBrowserTests),
            ("更换音轨", runTrackReplacementTests),
            ("舞台字形", runLetteringTests),
            ("校准与节奏", runRhythmTests),
            ("谱面", runScoreTests),
            ("乐句共享", runPhraseTests),
            ("百次保调循环", runScoreLoopRenderTests),
            ("分谱定位", runScorePositionTests),
            ("旋律合谱", runMelodyWorkspaceTests),
            ("局部试玩", runClapExcerptTests),
            ("选段音频", runExcerptTransportTests),
            ("音视频", runMediaTests),
            ("工程包", runPackageTests),
            ("渲染", runRenderTests),
            ("无音乐类型接入", runColorCueTests),
            ("舞台画布", runCanvasTests),
            ("命中反馈", runHotpotTests),
            ("三人接奏", runEnsembleTests),
            ("游戏工作区", runGameWorkspaceTests),
            ("事件动作", runGameMotionTests),
            ("时间轴", runTimelineTests),
            ("编辑与保存", runEditorTests),
            ("结算编辑器", runSettlementEditorTests),
            ("演出流程", runPlaybackTests),
            ("放映记录", runPerformanceLogTests),
            ("编辑器工作区", runWorkspaceTests),
            ("整剧闭环", runProductionFlowTests),
            ("完整窗口", runInterfaceTests),
            ("1.5 工作区与画布", runV15WorkspaceTests),
            ("1.5 写谱与字幕工具", runV15ScoreAndCaptionTests),
            ("1.5 现场与硬件链路", runV15LiveAndHardwareTests),
            ("1.5 音乐可视化同屏", runV15VisualizerTests),
            ("1.5 音频路由与场地档案", runV15AudioRouteTests),
            ("1.5 试听与信号预览", runV15PreviewTests),
            ("1.5 排练复盘与定位", runV15ReplayRegressionTests),
            ("AI 语义编辑与事务", runAgentStageOpsTests),
            ("AI 矢量净化与渲染诊断", runAgentSVGLintTests),
            ("AI 游戏与乐谱协同", runAgentGameOpsTests),
            ("MCP 协议与实时桥接", runAgentMCPBridgeTests),
        ]
        if let path = ProcessInfo.processInfo.environment["STUDIO_LEGACY_EXAMPLES"] {
            suites.append(("旧版工程移机", { try checkLegacyExamples(at: URL(fileURLWithPath:path, isDirectory:true)) }))
        }
        if let folder = ProcessInfo.processInfo.environment["STUDIO_12_EXAMPLES"] {
            suites.append(("1.2 工程移机", { try checkRelease12(at: URL(fileURLWithPath:folder, isDirectory:true)) }))
        }
        if let folder = ProcessInfo.processInfo.environment["STUDIO_13_EXAMPLES"] {
            suites.append(("1.3 六文稿移机", { try checkRelease13(at: URL(fileURLWithPath:folder, isDirectory:true)) }))
        }
        let names = suites.map(\.0)
        guard Set(names).count == names.count else {
            fputs("测试组注册重名，请检查 Tests/TestMain.swift。\n", stderr)
            exit(1)
        }
        if args.count == 2 && args[1] == "--list" {
            print(names.joined(separator: "\n"))
            return
        }
        if args.count > 1 {
            // 先校验所有参数，避免拼错最后一组时仍执行部分测试。
            var requested = Set<String>()
            for index in stride(from: 1, to: args.count, by: 2) {
                guard args[index] == "--suite", index + 1 < args.count,
                      names.contains(args[index + 1]) else {
                    let invalid = args[index...].prefix(2).joined(separator: " ")
                    fputs("无法识别 \(invalid)\n用法：bash StageStudio/Tools/test.sh [--list | --suite 组名 …]\n可选组：" +
                          names.joined(separator: "、") + "\n", stderr)
                    exit(64)
                }
                requested.insert(args[index + 1])
            }
            suites = suites.filter { requested.contains($0.0) }
        }
        var failures = 0
        for (name, test) in suites {
            do {
                let baseline = assertionCount
                try autoreleasepool { try test() }
                print("✓ \(name)  \(assertionCount - baseline) 项检查")
            } catch {
                fputs("✗ \(name)  \(error.localizedDescription)\n", stderr)
                failures += 1
            }
        }
        print("\(suites.count) 组，\(assertionCount) 次断言，\(failures) 组失败")
        if failures > 0 { exit(1) }
    }
}
