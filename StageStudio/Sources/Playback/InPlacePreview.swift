import SwiftUI

struct CleanStage: View {
    var frame: RenderFrame
    var body: some View {
        StageCanvas(frameData: frame, selection: nil, interactive: false, select: { _ in }, edit: { _ in }, transform: { _,_,_ in }, remove: { _ in })
            .aspectRatio(3.2, contentMode: .fit)
            .allowsHitTesting(false)
    }
}

struct InPlacePreview: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if let step = player.nextAnimationStep {
                    Button(L("动画 \(step)  N", "Build \(step)  N")) { player.advanceAnimation() }
                        .disabled(!player.canAdvanceAnimation).controlSize(.small)
                }
                Label(player.mode == .local ? L("局部试玩", "Excerpt Playtest") : player.page.game != nil ? L("整局试玩", "Full Playtest") : L("页面预览", "Slide Preview"), systemImage: "play.rectangle")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(StudioStyle.accent)
                Spacer()
                if player.silent { Label(L("无声排练", "Silent Rehearsal"), systemImage: "speaker.slash.fill").foregroundStyle(StudioStyle.amber) }
                Text(studioTime(player.time)).monospacedDigit()
            }.padding(.horizontal, 18).frame(height: 44).background(StudioStyle.surface)
            Spacer()
            CleanStage(frame: player.frame()).padding(.horizontal, 12)
            Spacer()
            VStack(spacing: 14) {
                PlayerFeedback(player: player)
                if player.page.game != nil { InputKeys(model: model, player: player) }
                HStack {
                    Button { player.togglePause() } label: {
                        Label(player.excerptEnded ? L("再来一遍", "Play Again") : player.paused ? L("继续", "Resume") : L("暂停", "Pause"), systemImage: player.paused ? "play.fill" : "pause.fill")
                    }.buttonStyle(StudioButtonStyle())
                        .help(player.excerptEnded ? L("再来一遍  P", "Play again  P") : L("暂停或继续  P", "Pause or resume  P"))
                    if player.error != nil {
                        Button(L("恢复", "Recover")) { player.recover() }.buttonStyle(StudioButtonStyle(primary: true))
                    }
                    if player.mode == .local && !player.excerptEnded {
                        Button(L("从头重试", "Restart")) { player.replayPage() }.buttonStyle(StudioButtonStyle())
                            .help(L("从头重试  R", "Restart  R"))
                    }
                    Button(model.tryingScore ? L("返回谱面", "Back to Score") : L("退出并返回编辑", "Back to Editor")) { model.endPlayback() }.buttonStyle(StudioButtonStyle())
                        .help(model.tryingScore ? L("返回谱面  Esc", "Back to score  Esc") : L("退出并返回编辑  Esc", "Back to editor  Esc"))
                }
            }.padding(20).frame(maxWidth: .infinity).background(StudioStyle.panel)
        }.background(Color(hex: "#0D1013"))
    }
}

private struct PlayerFeedback: View {
    @ObservedObject var player: ShowPlayer
    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(player.status).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(StudioStyle.accent)
                if player.page.game != nil {
                    Spacer()
                    Text(player.lastSignal).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(StudioStyle.muted)
                }
            }
            if let error = player.error {
                HStack {
                    Text(error).foregroundStyle(StudioStyle.danger).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L("恢复", "Recover")) { player.recover() }.fixedSize()
                }.font(.system(size: 12))
            } else if let description = player.presentation?.score, !description.isEmpty {
                Text(description).font(.system(size: 12, design: .monospaced)).foregroundStyle(StudioStyle.muted)
            }
        }
    }
}
private struct InputKeys: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var player: ShowPlayer
    var body: some View {
        HStack(spacing: 11) {
            Text(L("模拟输入", "Simulate Input")).font(.caption).foregroundStyle(StudioStyle.muted)
            ForEach(0..<player.playerCount, id: \.self) { i in
                Button([L("A   J / A / 空格", "A   J / A / Space"), "B   K", "C   L"][i]) { model.handlePress(i, time: ProcessInfo.processInfo.systemUptime) }
                    .buttonStyle(StudioButtonStyle(compact: true)).disabled(!player.canReceive)
            }
            Spacer()
        }
    }
}
