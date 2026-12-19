import SwiftUI

/// 现场撤销栈属于本次放映。切页、重播、结算换曲后，旧面板的回调不得修改新路由。
struct LiveMixerKey: Equatable, Hashable {
    let generation: Int
    let channels: [UUID]
}

final class LiveMixerSession {
    private(set) var key: LiveMixerKey?
    private(set) var draft: MixerDraft?

    func read(_ player: ShowPlayer, channels: [MixerChannel]) -> MixerDraft {
        let route = LiveMixerKey(generation: player.generation, channels: channels.map(\.id))
        if route == key, let draft { return draft }
        let page = MixerSettings(player.page)
        let retained = key?.generation == route.generation ? draft : nil
        var original = page
        var current = page
        current.master = player.pageMixVolume
        original.tracks = []
        current.tracks = []
        for channel in channels {
            let stored = page.tracks.first { $0.id == channel.id }
            let baseline = stored ?? retained?.original.tracks.first(where: { $0.id == channel.id })
                ?? MixerTrackSettings(channel)
            var state = baseline
            state.volume = channel.volume
            state.mix = channel.mix
            state.locked = retained?.current.tracks.first(where: { $0.id == channel.id })?.locked ?? baseline.locked
            original.tracks.append(baseline)
            current.tracks.append(state)
        }
        let next = MixerDraft(original: original, current: current)
        key = route
        draft = next
        return next
    }
    func send(_ action: MixerAction, key expected: LiveMixerKey, player: ShowPlayer) {
        guard !player.stopped, !player.mediaRecoveryRequired, expected == key, player.generation == expected.generation,
              player.mixerChannels.map(\.id) == expected.channels, var updated = draft else { return }
        // 演出操作员可以临时解锁推子，不能修改演出快照中的图层名。
        if case .rename = action { return }
        let before = updated.current
        updated.perform(action)
        draft = updated
        updated.current.sendChanges(from: before, masterOutput: { player.pageMixVolume = $0 },
                                    channel: player.setChannelMix)
        player.objectWillChange.send()
    }
}

private extension MixerTrackSettings {
    init(_ channel: MixerChannel) {
        id = channel.id
        name = channel.title
        switch channel.kind {
        case .music: kind = .music
        case .sound: kind = .sound
        case .video: kind = .video
        }
        volume = channel.volume
        mix = channel.mix
        locked = false
        hidden = false
    }
}

struct LiveMixerPanel: View {
    @ObservedObject var player: ShowPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let readings = player.mixerChannels
        let route = LiveMixerKey(generation: player.generation, channels: readings.map(\.id))
        let draft = player.liveMixer.read(player, channels: readings)
        let send: (MixerAction) -> Void = { action in player.liveMixer.send(action, key: route, player: player) }
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("现场混音", "Live Mixer")).font(.system(size: 16, weight: .semibold))
                    Text(L("第 \(player.index + 1) 页", "Slide \(player.index + 1)") + " · " + player.page.name)
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(player.page.name)
                }
                Spacer(minLength: 6)
                MixerHistoryControls(draft: draft, send: send)
                    .disabled(player.stopped || player.mediaRecoveryRequired)
                Button(L("完成", "Done")) { dismiss() }
            }.padding(.horizontal, 16).frame(height: 60)
            Divider()
            HStack {
                Text(studioTime(player.time)).monospacedDigit()
                if player.paused { Label(L("暂停", "Paused"), systemImage: "pause.fill") }
                if player.silent {
                    Label(L("无声排练 · 无电平", "Silent rehearsal · No meters"), systemImage: "speaker.slash.fill")
                } else if player.volume == 0 {
                    Label(L("演出总输出已静音", "Show output muted"), systemImage: "speaker.slash.fill").foregroundStyle(.orange)
                }
                Spacer(minLength: 6)
                MixerTrackSummary(settings: draft.current)
            }.font(.system(size: 12)).padding(.horizontal, 16).frame(height: 34)
            Divider()
            MixerRack(draft: draft, readings: readings, live: true, showOutput: player.volume, send: send)
                .id(route)
                .disabled(player.stopped || player.mediaRecoveryRequired)
            Divider()
            HStack(spacing: 12) {
                if player.mediaRecoveryRequired {
                    Text(player.error ?? L("媒体中断", "Media interrupted")).lineLimit(2).foregroundStyle(.orange)
                    Spacer()
                    Button(L("恢复媒体", "Recover Media")) { player.recover() }
                } else {
                    Text(L("调整仅限本次播放，切页或整页重播后恢复。", "Changes reset on slide change or replay."))
                    Spacer()
                    if !player.silent { Text(L("电平为波形峰值估计", "Meters show estimated peaks")) }
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).frame(height: 42)
        }.frame(width: 746, height: studioSheetHeight(518))
            .background(PresenterStyle.rail).tint(PresenterStyle.blue)
            .environment(\.colorScheme, .dark)
    }
}
