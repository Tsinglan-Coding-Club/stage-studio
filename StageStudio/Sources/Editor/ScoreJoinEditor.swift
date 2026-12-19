import SwiftUI

enum ScoreJoinEditing {
    struct Target: Equatable {
        let bar: Int
        let onMarker: Bool
        var pointer: StudioPointer { onMarker ? .openHand : .pointingHand }
    }
    static func target(x: Double, width: Double, bars: Int, join: Int, simultaneous: Bool) -> Target? {
        guard !simultaneous, width.isFinite, width > 0, x.isFinite, bars > 0 else { return nil }
        let candidate = bar(x:x, width:width, bars:bars)
        let marker = min(width, max(0, Double(join - 1) * width / Double(bars)))
        return Target(bar:candidate, onMarker:abs(marker - x) <= 7 && candidate == join)
    }

    static func number(_ text: String, minimum: Int = 1) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = Int(text), (minimum...4096).contains(value) else { return nil }
        return value
    }

    static func bar(x: Double, width: Double, bars: Int) -> Int {
        guard width.isFinite, width > 0, x.isFinite, bars > 1 else { return 1 }
        let count = min(4096, bars)
        let ratio = min(1, max(0, x / width))
        return min(count, Int((ratio * Double(count)).rounded()) + 1)
    }

    static func ticks(bars: Int, width: Double) -> [Int] {
        guard bars > 1 else { return [1] }
        let unit = width / Double(bars)
        let step = [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048].first {
            Double($0) * unit >= 58
        } ?? bars
        var ticks = Array(stride(from: 1, to: bars, by: step))
        if let last = ticks.last, last > 1, Double(bars - last) * unit < 40 { ticks.removeLast() }
        if Double(bars - 1) * unit >= 40 { ticks.append(bars) }
        return ticks
    }

    static func availableBars(map: RhythmTempoMap, duration: Double, start: Int, meter: Int) -> Int? {
        guard duration > 0, duration <= 86400, meter > 0 else { return nil }
        let beat = map.beat(atTime: duration)
        guard beat.isFinite else { return nil }
        return max(0, Int(floor((beat + 1e-8) / Double(meter))) - start + 1)
    }

    static func effectiveBar(_ config: RhythmConfig, player: Int) -> Int {
        config.simultaneousStart ? 1 : config.players[player].joinBar
    }
}

private struct JoinNumber: View {
    let label: String
    @Binding var value: Int
    var minimum = 1
    var color = StudioStyle.white
    @State private var draft: String?
    @FocusState private var focused: Bool

    var body: some View {
        let invalid = draft.map { ScoreJoinEditing.number($0, minimum: minimum) == nil } ?? false
        HStack(spacing: 3) {
            TextField(label, text: Binding(get: { draft ?? String(value) }, set: { text in
                draft = text
                if let n = ScoreJoinEditing.number(text, minimum: minimum) { value = n }
            }))
            .textFieldStyle(.plain).multilineTextAlignment(.center)
            .font(.system(size: 13, weight: .medium).monospacedDigit())
            .foregroundStyle(invalid ? StudioStyle.danger : color)
            .frame(width: 45, height: 23)
            .focused($focused)
            .onSubmit { if !invalid { focused = false } }
            .onChange(of: focused) { _, active in if !active { draft = nil } }
            .onChange(of: value) { _, n in if draft.flatMap(Int.init) != n { draft = nil } }
            Stepper(label, value: Binding(get: { value }, set: { draft = nil; value = $0 }),
                    in: minimum...4096).labelsHidden().controlSize(.small)
        }
        .padding(3).background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(invalid ? StudioStyle.danger : focused ? StudioStyle.accent : StudioStyle.line))
        .overlay(alignment: .bottom) {
            if invalid {
                Text(L("\(minimum)–4096 整数", "Integer \(minimum)–4096")).font(.system(size: 10)).foregroundStyle(StudioStyle.danger)
                    .fixedSize().offset(y: 13)
            }
        }
        .help(L("\(label) · 输入 \(minimum)–4096 的整数，无效输入离开后还原", "\(label) · Enter a whole number from \(minimum) to 4096. Invalid entries revert when you leave the field."))
    }
}

struct ScoreJoinEditor: View {
    @Binding var config: RhythmConfig
    let musicDuration: Double
    let seek: (Double) -> Void
    @Binding var originalStartBar: Int
    @GestureState private var preview: (player: Int, bar: Int)?
    @State private var hover: (player: Int, target: ScoreJoinEditing.Target)?
    private let colors = ScorePartPalette.ink
    private let fills = ScorePartPalette.fill
    private let names = ["A", "B", "C"]
    private let column: CGFloat = 154
    private var players: Range<Int> { 0..<max(0, min(3, config.playerCount, config.players.count)) }
    private func bar(_ player: Int) -> Int {
        if let preview, preview.player == player { return preview.bar }
        return ScoreJoinEditing.effectiveBar(config, player: player)
    }

    var body: some View {
        let map = try? RhythmTempoMap(bpm: config.bpm, firstBeat: config.firstBeat + config.offsetMS / 1000, points: config.tempoPoints)
        let available = map.flatMap { ScoreJoinEditing.availableBars(map: $0, duration: musicDuration, start: originalStartBar, meter: config.beatsPerBar) }
        let length = config.bars > 0 ? config.bars : available
        let extent = min(4096, max(1, length ?? max(24, config.players.map(\.joinBar).max() ?? 1)))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(L("入场方式", "Entry"))
                Picker(L("入场方式", "Entry"), selection: $config.simultaneousStart) {
                    Text(L("同时开始", "Together")).tag(true)
                    Text(L("分阶段加入", "Staggered")).tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 222)
                Spacer()
                Text(L("正式段总长", "Round Length"))
                JoinNumber(label: L("正式段总长", "Round Length"), value: $config.bars, minimum: 0)
                Text(config.bars == 0 ? L("剩余完整小节", "All full bars left") : L("小节", config.bars == 1 ? "bar" : "bars")).foregroundStyle(.secondary)
            }
            Divider()
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack {
                        Text(L("声部", "Part"))
                        Spacer()
                        Text(L("加入小节", "Entry Bar"))
                        Spacer()
                        VStack(spacing: 4) { Text(L("正式段", "Round")); Text(L("原曲", "Track")) }
                    }.frame(width: column).font(.caption).foregroundStyle(.secondary)
                    ruler(extent)
                }.frame(height: 40)
                ForEach(players, id: \.self) { p in
                    HStack(spacing: 0) {
                        HStack(spacing: 12) {
                            badge(p)
                            JoinNumber(label: L("玩家 \(names[p]) 加入小节", "Player \(names[p]) Entry Bar"), value: Binding(
                                get: { bar(p) }, set: { config.players[p].joinBar = $0 }
                            ), color: colors[p])
                            .disabled(config.simultaneousStart).id(config.simultaneousStart)
                        }.frame(width: column, alignment: .leading)
                        lane(p, extent, length: length).id(StudioLanguage.current)
                    }.frame(height: 55)
                }
            }
            .padding(.trailing, 8)
            simulation(map: map)
            if let length, players.contains(where: { bar($0) > length }) {
                let latePlayers = players.filter { bar($0) > length }.map { names[$0] }
                let late = latePlayers.joined(separator: L("、", ", "))
                let subject = latePlayers.count == 1 ? "Player \(late) joins" : "Players \(late) join"
                warning(L("玩家 \(late) 加入过晚。正式段只有 \(length) 个完整小节。",
                          "\(subject) too late. The round has only \(length) full \(length == 1 ? "bar" : "bars")."))
            } else if let available, config.bars > available {
                let missing = config.bars - available
                warning(L("从模拟起点到曲尾只有 \(available) 个完整小节，还差 \(missing) 小节。",
                          "From the preview start, the track has \(available) full \(available == 1 ? "bar" : "bars") left. The round needs \(missing) more."))
            } else if map == nil {
                warning(L("请检查首拍、偏移与速度图，当前无法定位试听。", "Cannot locate the preview. Check the first beat, offset and tempo map."))
            } else if config.bars == 0, let available, available > 4096 {
                warning(L("剩余完整小节超过 4096，请指定正式段总长。", "More than 4096 full bars remain. Set a round length."))
            }
            Text(config.simultaneousStart
                 ? L("全员在预备后同时加入。切回分阶段加入可恢复各自的加入小节。", "Everyone joins after the count-in. Switch back to Staggered to restore individual entry bars.")
                 : L("输入小节或拖动菱形。加入前免判，每人从分谱第 1 小节开始。", "Enter a bar or drag a diamond. Scoring starts when each player joins at bar 1 of their part."))
            .font(.callout).foregroundStyle(.secondary)
            Text(L("共用一次启动和一小节预备。总长填 0 使用剩余完整小节，实际启动时复核曲尾。", "All players share one start and a one-bar count-in. Set the length to 0 to use all remaining full bars. Track length is checked again at the start."))
                .font(.caption).foregroundStyle(.secondary)
        }.padding(14).background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(StudioStyle.line))
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(StudioStyle.danger)
    }

    private func badge(_ p: Int) -> some View {
        Text(names[p]).font(.system(size: 12, weight: .semibold)).foregroundStyle(colors[p])
            .frame(width: 24, height: 24).background(colors[p].opacity(0.12), in: Circle())
    }

    private func ruler(_ count: Int) -> some View {
        Canvas { context, size in
            let unit = size.width / Double(count)
            for tick in ScoreJoinEditing.ticks(bars: count, width: size.width) {
                let x = min(size.width - 16, max(16, (Double(tick) - 0.5) * unit))
                let font = Font.system(size: 11, weight: .medium).monospacedDigit()
                context.draw(Text(String(tick)).font(font).foregroundColor(StudioStyle.white), at: CGPoint(x: x, y: 11))
                context.draw(Text(String(originalStartBar + tick - 1)).font(font).foregroundColor(StudioStyle.muted), at: CGPoint(x: x, y: 29))
            }
        }
    }

    private func lane(_ p: Int, _ count: Int, length: Int?) -> some View {
        let join = bar(p)
        let late = length.map { join > $0 } ?? false
        let color = late ? StudioStyle.danger : colors[p]
        return GeometryReader { geo in
            let unit = geo.size.width / Double(count)
            let x = min(geo.size.width, max(0, Double(join - 1) * unit))
            let hint = !config.simultaneousStart && preview == nil && hover?.player == p ? hover?.target : nil
            let highlight = hint?.bar == join || preview?.player == p
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 5).fill(StudioStyle.field).frame(height: 32)
                RoundedRectangle(cornerRadius: 5).fill(fills[p]).frame(height: 32)
                    .mask(alignment: .trailing) { Rectangle().frame(width: geo.size.width - x) }
                Canvas { context, size in
                    let ticks = ScoreJoinEditing.ticks(bars: count, width: size.width)
                    let marks = unit >= 6 ? Array(1...count) : ticks
                    for mark in marks + [count + 1] {
                        let rect = CGRect(x: Double(mark - 1) * unit, y: 0, width: 1, height: size.height)
                        context.fill(Path(rect), with: .color(StudioStyle.white.opacity(ticks.contains(mark) ? 0.19 : 0.09)))
                        if rect.minX > x {
                            context.fill(Path(CGRect(x: rect.minX, y: size.height / 2 - 16, width: 1, height: 32)), with: .color(StudioStyle.surface.opacity(0.85)))
                        }
                    }
                    let remaining = size.width - x
                    let title = late ? L("第 \(join) 小节超界", "Bar \(join) out of range") : L("第 \(join) 小节加入", "Join at bar \(join)")
                    func resolved(_ text: String) -> GraphicsContext.ResolvedText {
                        context.resolve(Text(text).font(.system(size: 12, weight: .medium)).foregroundColor(color))
                    }
                    let titleLabel = resolved(title)
                    let fullLabel = resolved(title + L("   /   分谱从 1 开始", "   /   Part starts at bar 1"))
                    let titleWidth = titleLabel.measure(in: size).width
                    let left = remaining < titleWidth + 16
                    let label = remaining >= fullLabel.measure(in: size).width + 16 ? fullLabel : titleLabel
                    context.draw(label, at: CGPoint(x: left ? x - 10 : x + 10, y: size.height / 2), anchor: left ? .trailing : .leading)
                    let waiting = context.resolve(Text(L("等待加入", "Waiting")).font(.callout).foregroundColor(StudioStyle.muted))
                    if x > waiting.measure(in: size).width + 24 + (left ? titleWidth + 10 : 0) {
                        context.draw(waiting, at: CGPoint(x: 12, y: size.height / 2), anchor: .leading)
                    }
                }
                if let hint, hint.bar != join {
                    let destination = Double(hint.bar - 1) * unit
                    Rectangle().fill(color.opacity(0.55)).frame(width: 1, height: 43).offset(x: destination)
                    Image(systemName: "diamond").font(.system(size: 11, weight: .semibold))
                        .frame(width: 14).foregroundStyle(color).offset(x: destination - 7, y: -21)
                }
                Rectangle().fill(color).frame(width: 2, height: 43).offset(x: x - 1)
                Image(systemName: "diamond.fill").font(.system(size: 11))
                    .frame(width: 14).foregroundStyle(color)
                    .background(Circle().fill(color.opacity(highlight ? 0.17 : 0)).frame(width: 21, height: 21))
                    .offset(x: x - 7, y: -21)
            }
            .contentShape(Rectangle())
            .studioPointer(drag: preview?.player == p && !config.simultaneousStart ? .closedHand : nil) { point, size in
                return ScoreJoinEditing.target(x:point.x,width:size.width,bars:count,join:join,simultaneous:config.simultaneousStart)?.pointer
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase,
                   let target = ScoreJoinEditing.target(x:point.x,width:geo.size.width,bars:count,join:join,simultaneous:config.simultaneousStart) {
                    if hover?.player != p || hover?.target != target { hover = (p,target) }
                } else if hover?.player == p { hover = nil }
            }
            .gesture(DragGesture(minimumDistance: 0)
                .updating($preview) { event, state, _ in
                    state = (p, ScoreJoinEditing.bar(x: event.location.x, width: geo.size.width, bars: count))
                }
                .onEnded { event in
                    config.players[p].joinBar = ScoreJoinEditing.bar(x: event.location.x, width: geo.size.width, bars: count)
                }, including: config.simultaneousStart ? .none : .all)
            .help(config.simultaneousStart ? L("切换到分阶段加入即可拖动", "Choose Staggered to move this marker.") : L("拖动菱形或点按轨道，按整小节吸附", "Drag the diamond or click the lane to snap to a bar."))
        }
    }

    private func simulation(map: RhythmTempoMap?) -> some View {
        VStack(spacing: 9) {
            HStack {
                Text(L("模拟入场", "Entry Preview")).font(.headline).foregroundStyle(StudioStyle.accent)
                Spacer()
                Text(L("正式段从原曲第", "Round starts at track bar"))
                JoinNumber(label: L("模拟起点", "Preview Start Bar"), value: $originalStartBar)
                if !StudioLanguage.isEnglish { Text("小节开始") }
            }
            HStack(spacing: 8) {
                ForEach(players, id: \.self) { p in
                    let original = originalStartBar + bar(p) - 1
                    let seconds = map?.time(atBeat: Double(original - 1) * Double(config.beatsPerBar))
                    HStack(spacing: 8) {
                        badge(p)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("原曲第 \(String(original)) 小节", "Track bar \(original)")).font(.callout.weight(.medium))
                            Text(seconds.map { String(format: L("%.3f 秒", "%.3f s"), $0) } ?? L("无法定位", "Unavailable"))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Button { if let seconds { seek(seconds) } } label: {
                            Image(systemName: "play.circle.fill").font(.system(size: 19))
                        }
                        .buttonStyle(.plain).foregroundStyle(StudioStyle.accent).disabled(!(seconds.map { $0 >= 0 && $0 < musicDuration } ?? false))
                        .accessibilityLabel(L("从玩家 \(names[p]) 入场位置试听", "Play from player \(names[p])’s entry"))
                        .help(L("从玩家 \(names[p]) 入场位置试听", "Play from player \(names[p])’s entry"))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }.padding(12).background(StudioStyle.accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ScoreMixer:View {
    @Binding var channels:[ScoreMixChannel]
    @Binding var rate:Double
    let playerCount:Int
    var body:some View {VStack(alignment:.leading,spacing:18) {
        HStack {Text(L("试听混音", "Preview Mix")).font(.headline);Spacer();Button(L("原曲独听", "Track Only")) {preset(.original)};Button(L("谱音独听", "Melody Only")) {preset(.melody)};Button(L("原曲合听", "Full Mix")) {for i in channels.indices {channels[i].solo=false;channels[i].muted=false};channels[0].volume=0.65;channels[1].volume=0.8}}
        ForEach(channels.indices,id:\.self) {index in
            if channels[index].track.rawValue<3 || channels[index].track.rawValue<3+playerCount {
                HStack(spacing:12) {
                    let track = channels[index].track.title
                    Text(track).frame(width:130,alignment:.leading)
                    Toggle("S",isOn:$channels[index].solo).toggleStyle(.button).accessibilityLabel(L("独奏 \(track)", "Solo \(track)")).help(L("独奏此声部；可同时独奏多个声部", "Solo this track. You can solo several tracks together."))
                    Toggle("M",isOn:$channels[index].muted).toggleStyle(.button).accessibilityLabel(L("静音 \(track)", "Mute \(track)")).help(L("静音此声部", "Mute this track"))
                    Slider(value:$channels[index].volume,in:0...1).accessibilityLabel(L("\(track) 音量", "\(track) Volume")).help(L("声部音量", "Track volume"))
                    Text("\(Int(channels[index].volume*100))%").font(.system(.caption,design:.monospaced)).frame(width:40,alignment:.trailing)
                }
            }
        }.id(StudioLanguage.current)
        Divider()
        HStack {Text(L("保调速度", "Speed"));Picker(L("保调速度", "Speed"),selection:$rate){ForEach([0.25,0.5,0.75,1,1.25,1.5,2],id:\.self){Text(String(format:"%g×",$0)).tag($0)}}.labelsHidden().frame(width:110);Spacer();Text(L("原曲和所有写谱声部同步慢放，音高保持不变。", "Change the speed of the track and all parts together without changing pitch.")).font(.caption).foregroundStyle(.secondary)}
        Text(L("混音仅供本编辑器校对；正式演出默认关闭旋律、节拍器和分谱提示。音高不参与拍掌判定。", "This mix is for preview only. The melody, metronome and clap cues are off by default during a show. Pitch does not affect clap scoring.")).font(.caption).foregroundStyle(.secondary)
    }}
    private func preset(_ track:ScoreMixTrack) {for i in channels.indices {channels[i].solo=channels[i].track==track;channels[i].muted=false};if let index=channels.firstIndex(where:{$0.track==track}),channels[index].volume==0 {channels[index].volume=0.8}}
}
