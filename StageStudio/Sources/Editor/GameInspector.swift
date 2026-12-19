import SwiftUI
import AppKit

/// 幻灯片检查器只保留该实例的入口；图层、状态与事件都在当前页的游戏工作区修改。
struct GameInspector: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        if let module = model.gameModule, let game = model.page.game, game.dataVersion <= module.version {
            InspectorBlock(module.name) {
                Text(model.page.name).font(.system(size:17,weight:.medium))
                Text(module.describe(game)).studioText()
                Button { model.enterGame() } label: {
                    Label(L("编辑本页游戏", "Edit Game"), systemImage:"square.3.layers.3d").frame(maxWidth:.infinity)
                }.buttonStyle(StudioButtonStyle(primary:true))
                HStack(spacing:9) {
                    if module.requiresMusic {
                        Button(L("局部试玩", "Playtest Excerpt")) { model.startPlayback(.local) }.buttonStyle(StudioButtonStyle(compact:true))
                    }
                    Button(L("整页试玩", "Playtest Slide")) { model.startPlayback(.page) }.buttonStyle(StudioButtonStyle(compact:true))
                }
            }
            GamePlayInspector(model:model)
        } else if let game = model.page.game {
            InspectorBlock(L("无法载入此类型", "Game Type Unavailable")) {
                Text(game.typeID+" · v\(game.dataVersion)").textSelection(.enabled)
                Text(L("配置和素材均已保留。安装可读取此版本的类型后可继续编辑。", "Settings and assets are intact. Install a compatible game type to continue editing.")).studioText()
                Button(L("导出游戏副本…", "Export Game Copy…")) { model.requestSave(gameOnly:true) }
            }
        }
    }
}

struct GamePlayInspector: View {
    @ObservedObject var model: EditorStore
    var body: some View {
        if let module = model.gameModule, let game = model.page.game {
            if module.requiresMusic {
                InspectorBlock(L("音乐", "Music")) {
                    if let track = model.page.musicLayer {
                        HStack(spacing:6) {
                            Image(systemName:"music.note").foregroundStyle(StudioStyle.accent)
                            Text(track.name).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:4)
                            Button(L("更换…", "Replace…")) { model.presentMusicReplacement(track.id) }.disabled(track.locked)
                        }
                        if let length = model.assets.musicDuration(on:model.page) {
                            Text(studioTime(length) + L("    首拍 ", "    First Beat ") + String(format:"%.3f s",module.musicFirstBeat(game))).monospacedDigit().studioText()
                        }
                    } else { Button(L("选择伴奏…", "Choose Backing Track…")) { model.insertMedia(.music) } }
                }
            }
            if model.page.supportsDifficulties {
                InspectorBlock(L("游戏难度", "Game Difficulty")) {
                    HStack {
                        Text(model.page.difficultyName).fontWeight(.medium).lineLimit(1).help(model.page.difficultyName)
                        Spacer()
                        Text(String(model.page.difficultyCount) + L(" 个版本", " versions")).studioText()
                    }
                    ProductionToolButton(model: model, tool: .difficulties).buttonStyle(.link)
                    ProductionToolButton(model: model, tool: .beatAnalysis).buttonStyle(.link)
                }
            }
            module.authorPanel(model:model)
            InspectorBlock(L("编辑与结算", "Editing & Outcomes")) {
                Button { model.openGameTool() } label: { Label(module.editorTitle,systemImage:module.icon).frame(maxWidth:.infinity) }
                    .buttonStyle(StudioButtonStyle())
                Button { model.activeSheet = .settlement } label: { Label(L("游戏结束后…", "After the Game…"),systemImage:"arrow.triangle.branch").frame(maxWidth:.infinity) }
                    .buttonStyle(StudioButtonStyle())
                ForEach(GameResult.allCases,id:\.self) { outcome in
                    let rule = game.policy(for:outcome,independent:model.project.kind == .game)
                    Button {
                        model.resourceResult = outcome; model.activeSheet = .settlement
                    } label: {
                        HStack {
                            Text(outcome.title)
                            Spacer(minLength:4)
                            Text(rule.action.title).foregroundStyle(StudioStyle.muted).multilineTextAlignment(.trailing)
                            Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).studioRowHover().studioPointer(.pointingHand)
                }
            }
            InspectorBlock(L("复用", "Reuse")) {
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:8) { reuseButtons }.fixedSize()
                    VStack(alignment:.leading,spacing:8) { reuseButtons }
                }
                let ids = game.referencedAssets.union(model.page.musicLayer?.assetID.map { [$0] } ?? [])
                let assets = ids.count == 1 ? "1 asset" : "\(ids.count) assets"
                Text(L("带走玩法和 \(ids.count) 份项目素材。剧情文字、页面备注和跳转目标留在原演出。", "Includes the game and \(assets). Story text, slide notes and jump targets stay in the original show.")).studioText()
            }
        }
    }
    @ViewBuilder private var reuseButtons: some View {
        Button(L("存为模板…", "Save as Template…")) { model.saveAsTemplate() }
        Button(L("导出游戏…", "Export Game…")) { model.requestSave(gameOnly:true) }
    }
}

struct ObjectInspector: View {
    @ObservedObject var model: EditorStore
    @State private var replacing = false
    private func binding<T>(_ item: GameObject, _ path: WritableKeyPath<GameObject,T>) -> Binding<T> {
        Binding(get:{ (model.design.object(item.id) ?? item)[keyPath:path] },set:{ value in
            model.modifyObject(item.id,key:item.id + String(describing:path)) { $0[keyPath:path] = value }
        })
    }
    var body: some View {
        if let item = model.gameSelection, let game = model.page.game {
            let layout = model.gameLayout
            InspectorBlock(L("外观", "Appearance")) {
                HStack(spacing:9) {
                    if let image = game.imageID(item.id).flatMap(model.assets.image) ?? model.gameModule?.builtInImage(item.id) {
                        Image(nsImage:image).resizable().scaledToFit().padding(5).frame(width:58,height:48)
                            .background(StudioStyle.field,in:RoundedRectangle(cornerRadius:5))
                    }
                    TextField(L("图层名称", "Layer Name"),text:binding(item,\.name)).textFieldStyle(FieldStyle()).disabled(item.locked)
                    GlyphButton(icon:item.locked ? "lock.fill" : "lock.open",hint:item.locked ? L("解锁", "Unlock") : L("锁定", "Lock")) { model.modifyObject(item.id) { $0.locked.toggle() } }
                }
                HStack {
                    Button(L("替换图片…", "Replace…")) { model.assignGameAsset(slot:item.id,kind:.image) }.disabled(item.locked)
                        .help(L("替换图片…", "Replace Image…"))
                    if game.images[item.id] != nil && !item.custom {
                        Button(L("恢复内置", "Restore")) { var g = game; g.images.removeValue(forKey:item.id); model.updateGame(g) }.disabled(item.locked)
                    }
                    Spacer()
                    Button(game.hiddenSlots.contains(item.id) ? L("显示", "Show") : L("隐藏", "Hide")) { model.setVisibility(item.id) }
                }.controlSize(.small)
                if let id = layout.related[item.id], let other = model.design.object(id) {
                    Button {
                        model.selectGameObject(id)
                        model.gameTab = model.selectedAction?.motion == .flight ? 1 : 0
                    } label: {
                        Label(layout.effects.contains(id) ? L("编辑“\(other.name)”轨迹", "Edit Path for “\(other.name)”") : L("定位起点“\(other.name)”", "Go to Origin “\(other.name)”"),systemImage:"arrow.turn.down.right")
                            .lineLimit(1)
                    }.buttonStyle(.link)
                }
            }.overlay(RoundedRectangle(cornerRadius:6).strokeBorder(replacing ? StudioStyle.accent : .clear,lineWidth:2))
                .dropDestination(for:URL.self) { urls,_ in
                    guard let url = urls.first, urls.count == 1, url.isFileURL,
                          model.gameSelection?.id == item.id, !item.locked, model.player == nil else { return false }
                    model.assignGameAsset(slot:item.id,kind:.image,source:url)
                    return true
                } isTargeted: { replacing = $0 && !item.locked }
                .help(L("将图片拖到这里可替换当前图层", "Drop an image here to replace the selected layer"))
            arrangement(item,linked:layout.effects.contains(item.id) && layout.related[item.id] != nil).disabled(item.locked)
            if !model.design.actions.filter({ $0.target == item.id }).isEmpty {
                InspectorBlock(L("事件来源", "Event Triggers")) {
                    ForEach(model.design.actions.filter { $0.target == item.id }) { action in
                        Button {
                            model.stopSimulation()
                            model.gameActionID = action.id
                            model.gameEventID = action.event
                            if let player = action.player { model.gamePlayer = player }
                            model.gameTab = 1
                        } label: {
                            HStack {
                                Text(model.gameModule?.events.first(where: { $0.id == action.event })?.name ?? action.event)
                                Image(systemName:"arrow.right").font(.caption).foregroundStyle(.secondary)
                                Text(action.motion.title).foregroundStyle(StudioStyle.accent)
                                Spacer(); Image(systemName:"chevron.right").font(.caption)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).studioRowHover().studioPointer(.pointingHand)
                    }
                    if let action = model.selectedAction {
                        Button { model.simulate(action.event) } label: { Label(L("模拟动作", "Preview Action"),systemImage:"play.fill").frame(maxWidth:.infinity) }
                            .buttonStyle(StudioButtonStyle(primary:true))
                    }
                }
            }
            InspectorBlock(L("状态与帧序列", "States & Frames")) {
                let states = model.gameModule?.states ?? []
                if !states.isEmpty {
                    let all = Set(states.map(\.id))
                    let active = item.states.isEmpty ? all : item.states
                    Menu(active == all ? L("全部状态可见", "Visible in All States") : L("在 \(active.count) 个状态可见", "Visible States (\(active.count))")) {
                        Button(L("全部状态", "All States")) { model.modifyObject(item.id) { $0.states = [] } }
                        if let current = states.first(where: { $0.id == model.gameState }) {
                            Button(L("仅在“\(current.name)”可见", "Only in “\(current.name)”")) { model.modifyObject(item.id) { $0.states = [current.id] } }
                        }
                        Divider()
                        ForEach(states) { state in
                            Button {
                                var selection = active
                                if !selection.insert(state.id).inserted { selection.remove(state.id) }
                                model.modifyObject(item.id) { $0.states = selection == all ? [] : selection }
                            } label: {
                                if active.contains(state.id) { Label(state.name,systemImage:"checkmark") }
                                else { Text(state.name) }
                            }.disabled(active == [state.id])
                        }
                    }
                }
                Button(item.frames.isEmpty ? L("导入帧序列…", "Import Frames…") : L("替换 \(item.frames.count) 帧…", "Replace Frames (\(item.frames.count))…")) { model.chooseFrames(item) }
                if !item.frames.isEmpty {
                    HStack {
                        NumericBox(label:L("帧率", "FPS"),value:binding(item,\.fps),range:1...120,digits:1)
                        Button(L("清除帧序列", "Clear Frames")) { model.modifyObject(item.id) { $0.frames.removeAll() } }
                    }
                }
            }.disabled(item.locked)
            InspectorBlock(L("图层顺序", "Layer Order")) {
                HStack {
                    Button(L("移到最上层", "Bring to Front")) { model.gameObjectOrder(item,delta:512) }
                    Button(L("移到底层", "Send to Back")) { model.gameObjectOrder(item,delta:-512) }
                    Spacer()
                    GlyphButton(icon:"trash",hint:L("删除图层", "Delete Layer")) { model.removeGameObject(item) }
                }.controlSize(.small)
            }.disabled(item.locked)
        } else {
            InspectorBlock(L("游戏图层", "Game Layers")) {
                Text(L("单击画布中的对象或左侧图层。按住 Option 逐层选择重叠对象。", "Select an object on the canvas or in Layers. Option-click to cycle through overlapping objects.")).studioText()
                Button(L("添加图层…", "Add Layer…")) { model.addObject() }.buttonStyle(StudioButtonStyle())
            }
        }
    }
    private func arrangement(_ item: GameObject, linked: Bool) -> some View {
        InspectorBlock(L("排列", "Arrange")) {
            if !linked {
                HStack {
                    NumericBox(label:"X",value:binding(item,\.pose.x),digits:1)
                    NumericBox(label:"Y",value:binding(item,\.pose.y),digits:1)
                }
            }
            HStack {
                NumericBox(label:L("宽", "Width"),value:binding(item,\.pose.width),range:1...51200,digits:1)
                NumericBox(label:L("高", "Height"),value:binding(item,\.pose.height),range:1...51200,digits:1)
            }
            HStack {
                NumericBox(label:L("旋转", "Rotation"),value:binding(item,\.pose.rotation),range:-3600...3600,suffix:"°",digits:1)
                GlyphButton(icon:"arrow.left.and.right.righttriangle.left.righttriangle.right",hint:L("水平翻转", "Flip Horizontally"),active:item.flipX) { model.modifyObject(item.id) { $0.flipX.toggle() } }
                GlyphButton(icon:"arrow.up.and.down.righttriangle.up.righttriangle.down",hint:L("垂直翻转", "Flip Vertically"),active:item.flipY) { model.modifyObject(item.id) { $0.flipY.toggle() } }
            }
            HStack {
                NumericBox(label:L("锚点 X", "Anchor X"),value:binding(item,\.anchorX),range:0...1,digits:3)
                NumericBox(label:"Y",value:binding(item,\.anchorY),range:0...1,digits:3)
            }
            PropertyRow(L("不透明度", "Opacity")) {
                Slider(value:binding(item,\.pose.opacity),in:0...1).accessibilityLabel(L("不透明度", "Opacity"))
                Text("\(Int((item.pose.opacity*100).rounded()))%").monospacedDigit().frame(width:39)
            }
        }
    }
}
