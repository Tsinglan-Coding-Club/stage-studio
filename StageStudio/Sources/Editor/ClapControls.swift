import SwiftUI
import AppKit

extension ClapGameModule {
    func authorPanel(model: EditorStore) -> AnyView { AnyView(ClapControls(model:model)) }
    func builtInImage(_ slot: String) -> NSImage? { EnsembleArt.asset(slot) }
    func trajectory(game: GameDocument, object: GameObject, action: GameAction) -> (CGPoint,CGPoint,CGPoint)? {
        guard action.motion == .flight else { return nil }
        return HotpotRenderer.trajectory(in:game.resolvedVisuals(self),item:object,action:action,
                                        defaultControl:.init(x:game.flight.controlX,y:game.flight.controlY),strength:game.flight.strength)
    }
}

private struct ClapControls: View {
    @ObservedObject var model: EditorStore
    private func field(_ path: WritableKeyPath<RhythmConfig,Int>, fallback: Int) -> Binding<Int> {
        Binding(get:{ config?[keyPath:path] ?? fallback },set:{ value in
            guard var g = model.page.game, var c = config else { return }
            let old = c.playerCount
            c[keyPath:path] = value
            guard let data = try? JSONValue.storing(c) else { return }
            g.settings = data
            if c.playerCount != old {
                let resized = EnsembleTemplate.adapted(model.design,from:old,to:c.playerCount)
                guard resized.valid else { model.issue = L("增加玩家需要更多图层或动作，请先移除不需要的对象。", "Remove unused layers or actions to make room for more players."); return }
                g.visuals = resized
                model.stopSimulation()
            }
            model.updateGame(g,key:"game."+String(describing:path))
            if c.playerCount != old {
                if let player = model.gameSelection?.player, player >= c.playerCount { model.selectGameObject(nil) }
                model.gamePlayer = min(model.gamePlayer,c.playerCount-1)
            }
        })
    }
    private var config: RhythmConfig? { try? model.page.game?.settings.read(RhythmConfig.self) }
    private func visual(_ key: WritableKeyPath<GameVisuals,Bool>) -> Binding<Bool> {
        Binding(get:{ model.design[keyPath:key] }, set:{ value in model.editDesign { $0[keyPath:key] = value } })
    }
    var body: some View {
        if let config, (1...3).contains(config.playerCount), (1...32).contains(config.beatsPerBar) {
            InspectorBlock(L("拍掌节奏", "Clap Rhythm")) {
                Picker(L("参与人数", "Players"),selection:field(\.playerCount,fallback:3)) {
                    ForEach(1...3,id:\.self) { i in Text(L("\(i) 人", "\(i)")).tag(i) }
                }.pickerStyle(.segmented)
                let sourceID = model.pageID
                Picker(L("观众提示", "Audience Cues"), selection: Binding(
                    get: { config.cues }, set: { model.setAudienceLanguage($0, on: sourceID) }
                )) {
                    Text("中文").tag(StageCueLanguage.chinese)
                    Text("English").tag(StageCueLanguage.english)
                }.pickerStyle(.segmented)
                    .help(L("只改本游戏的开局、预备、入场和默认结果提示。", "Change this game’s start, count-in, entry and default outcome cues."))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing:5) { scoreTools }.fixedSize()
                    LazyVGrid(columns:[GridItem(.flexible()), GridItem(.flexible())]) { scoreTools }
                }.controlSize(.small)
                ForEach(0..<config.playerCount,id:\.self) { i in
                    let bar = config.simultaneousStart || !config.players.indices.contains(i) ? 1 : config.players[i].joinBar
                    PropertyRow(L("玩家 ", "Player ") + ["A","B","C"][i]) {
                        Button(L("正式段第 \(bar) 小节加入", "Enter at Bar \(bar)")) { model.openGameTool(2) }.buttonStyle(.link)
                    }
                }
                let bars = config.bars == 0 ? L("剩余整曲", "Rest of track") : L("\(config.bars) 小节", config.bars == 1 ? "1 bar" : "\(config.bars) bars")
                let limit = config.maxMistakes == 0 ? L("不限", "None") : L("\(config.maxMistakes) 拍", config.maxMistakes == 1 ? "1 beat" : "\(config.maxMistakes) beats")
                Stepper(L("局长    ", "Round    ") + bars, value:field(\.bars,fallback:24),in:0...4096)
                Stepper(L("错误上限    ", "Mistake limit    ") + limit,value:field(\.maxMistakes,fallback:24),in:0...1000000)
            }
            InspectorBlock(L("读谱", "Notation")) {
                Toggle(L("扩展谱面，隐藏右侧装饰", "Expand score and hide decorations"),isOn:visual(\.expandedStaff)).disabled(model.design.neutral)
                Toggle(L("带音高的分谱显示五线谱", "Use five lines for pitched parts"),isOn:visual(\.pitchedStaff))
                let issues = StaffDensity.inspect(config)
                if let item = issues.first {
                    Label(item.message,systemImage:"exclamationmark.triangle").font(.caption).foregroundStyle(StudioStyle.amber)
                    Button(L("前往谱面…", "Go to Score…")) { model.openGameTool(0) }.buttonStyle(.link)
                }
                Text(L("固定拍掌线，向右预读至少两个完整小节。", "The clap line stays fixed. At least two full bars are visible to its right.")).studioText()
            }
            InspectorBlock(L("页面样式", "Slide Style")) {
                Menu(L("应用页面模板…", "Apply Slide Template…")) {
                    ForEach(ClapGameModule().templates.filter(\.offersVisuals)) { template in
                        Button(template.displayName) {
                            guard let game = model.page.game else { return }
                            do {
                                let updated = try ClapGameModule().applyingVisualTemplate(template.id, to:game)
                                model.updateGame(updated); model.selectGameObject(nil)
                            } catch { model.issue = error.localizedDescription }
                        }
                    }
                }

                Text(L("替换当前内置图层和关联动作，保留分谱、规则与自建图层。可撤销。", "Replaces built-in layers and their actions. Keeps parts, rules and custom layers. You can undo this change.")).studioText()
            }
        } else {
            InspectorBlock(L("拍掌节奏", "Clap Rhythm")) {
                Text(L("无法读取玩法参数，请检查人数和拍号。", "Can’t read game settings. Check the player count and time signature.")).studioText()
            }
        }
    }
    @ViewBuilder private var scoreTools: some View {
        Button(L("分谱…", "Parts…")) { model.openGameTool(0) }
        Button(L("旋律…", "Melody…")) { model.openGameTool(1) }
        Button(L("入场…", "Entry…")) { model.openGameTool(2) }
        Button(L("合听…", "Mixer…")) { model.openGameTool(3) }
    }
}

extension ClapGameModule: GameLayerLayoutProvider {
    func layerLayout(_ game: GameDocument, context: GameContext, event: String?) -> GameLayerLayout {
        let design = game.resolvedVisuals(self)
        var layout = GameLayerLayout(design, hidden:game.hiddenSlots, state:context.previewState ?? "playing")
        guard let frame = preview(game, context:context, event:event, time:0) else {
            layout.poses.removeAll()
            layout.inactive = Set(design.objects.map(\.id))
            return layout
        }
        let expanded = design.expandedStaff || design.neutral || frame.dense
        let bindings = Dictionary(grouping:design.bindings.filter(\.enabled),by:\.target)
        for var item in design.objects {
            let key = item.id, group = String(key.prefix { $0 != "." })
            if let player = item.player, ["ingredient","slice"].contains(group) {
                let other = (group == "slice" ? "ingredient." : "slice.") + String(player)
                if design.object(other) != nil { layout.related[key] = other }
            }
            if (item.player ?? -1) >= frame.config.playerCount || game.hiddenSlots.contains(group)
                || (expanded && !item.custom && !["background","staff","marker"].contains(group)) {
                layout.inactive.insert(key)
                layout.poses.removeValue(forKey:key)
            }
            guard !layout.inactive.contains(key) else { continue }
            if group == "slice" || (group == "splash" && game.images[key] == nil) {
                layout.effects.insert(key)
                layout.poses.removeValue(forKey:key)
                continue
            }
            for binding in bindings[key] ?? [] {
                guard let value = HotpotRenderer.metric(binding.metric, snapshot:frame.snapshot) else { continue }
                let amount = binding.map(value)
                switch binding.property {
                case .opacity: item.pose.opacity = min(1,max(0,amount))
                case .horizontal: item.pose.x += amount
                case .vertical: item.pose.y += amount
                case .scale:
                    let scale = min(100,max(0.001,amount))
                    item.pose.width = min(51200,item.pose.width*scale)
                    item.pose.height = min(51200,item.pose.height*scale)
                case .rotation: item.pose.rotation += amount
                case .fill: break
                }
            }
            if group == "knife" {
                item.pose.rotation -= design.actions.first { $0.target == key && $0.motion == .chop }?.angle ?? 26
                item.pose.y -= 49
            }
            if item.pose.opacity <= 0 {
                layout.inactive.insert(key)
                layout.poses.removeValue(forKey:key)
            } else { layout.poses[key] = item }
        }
        return layout
    }
}
