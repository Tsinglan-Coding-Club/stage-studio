import SwiftUI
import AppKit

extension EditorStore {
    func openMasterStyles() {
        guard canOpenEditorTool, canStructure, !editingGame else { return }
        finishDirectEditing()
        stopSimulation()
        activeSheet = .masters
    }
}

/// 整个窗口共用一份草稿。取消不会更改文稿、选区或历史，完成只登记一次撤销。
struct MasterStyleDraft {
    let document: UUID
    let original: StageProject
    let sourceID: UUID
    let sourceSelection: Set<UUID>
    let playhead: Double
    var project: StageProject
    var masterID: UUID?
    var styleID: UUID?
    var slideIDs: Set<UUID>
    var textIDs: Set<UUID>
    var inheritance: MasterInheritance
    var capturedFrom: [UUID: UUID] = [:]

    init(model: EditorStore) {
        let page = model.currentCommandPage ?? model.page
        let selected = !model.showPageBrowser && page.id == model.pageID ? model.selectedLayerIDs : []
        let targets = model.browserSelection?.intersection(model.project.pages.map(\.id)) ?? []
        original = model.project
        document = model.documentID
        project = model.project
        sourceID = page.id
        sourceSelection = selected
        playhead = page.id == model.pageID ? model.playhead : 0
        masterID = page.masterID ?? model.project.design?.masters.first?.id
        styleID = page.layers.first { selected.contains($0.id) && $0.textStyleID != nil }?.textStyleID
            ?? model.project.design?.textStyles.first?.id
        inheritance = page.masterOptions ?? .init()
        slideIDs = targets.isEmpty ? [page.id] : targets
        textIDs = Set(page.layers.filter { selected.contains($0.id) && $0.kind == .text && !$0.locked }.map(\.id))
    }

    var source: StagePage {
        guard let location = project.locate(sourceID) else { return original.pages[0] }
        return project[location]
    }
    var master: SlideMaster? { project.design?.masters.first { $0.id == masterID } }
    var style: ShowTextStyle? { project.design?.textStyles.first { $0.id == styleID } }
    var sampleText: StageLayer? {
        guard !textIDs.isEmpty else { return nil }
        return source.layers.first { $0.kind == .text && textIDs.contains($0.id) } ??
            project.pages.lazy.flatMap(\.layers).first { $0.kind == .text && textIDs.contains($0.id) }
    }

    mutating func add(_ newMaster: SlideMaster) {
        project.showDesign.masters.append(newMaster)
        masterID = newMaster.id
        inheritance = .init()
    }
    mutating func capture(selectedOnly: Bool) {
        let page = project.resolvedPage(source)
        var newMaster = SlideMaster(capturing: page, at: playhead, only: selectedOnly ? sourceSelection : nil)
        if newMaster.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { newMaster.name = L("母版", "Master") }
        add(newMaster)
        if !newMaster.layers.isEmpty {
            // 提取的是副本。默认排除来源页，避免将原图和母版重叠。
            capturedFrom[newMaster.id] = sourceID
            slideIDs.remove(sourceID)
        }
    }
    mutating func add(_ newStyle: ShowTextStyle) {
        project.showDesign.textStyles.append(newStyle)
        styleID = newStyle.id
    }
    func commit(to model: EditorStore) throws {
        guard model.documentID == document, model.project == original, model.activeSheet == .masters,
              !model.editingGame, model.canStructure else {
            throw StudioError.invalid(L("文稿已变更，请取消并重新打开面板。", "The show changed. Cancel and reopen this panel."))
        }
        guard project != original else { return }
        try project.validateStructure()
        model.editDocument(L("修改母版与样式", "Edit Masters & Styles")) { $0 = project }
    }
}

struct MasterStyleSheet: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: MasterStyleDraft
    @State private var textMode: Bool
    @State private var message = ""
    @State private var error: String?
    @State private var confirmingDelete = false

    init(model: EditorStore) {
        self.model = model
        let initial = MasterStyleDraft(model: model)
        _draft = State(initialValue: initial)
        _textMode = State(initialValue: !initial.textIDs.isEmpty)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Text(L("母版与样式", "Masters & Styles")).font(.system(size: 17, weight: .semibold))
                Picker(L("编辑内容", "Edit"), selection: $textMode) {
                    Text(L("幻灯片母版", "Slide Masters")).tag(false)
                    Text(L("全局文字样式", "Text Styles")).tag(true)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 258)
                Spacer()
                Text(draft.source.name).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
                    .help(L("当前页", "Current slide") + " · " + draft.source.name)
            }.padding(.horizontal, 20).frame(height: 58).background(StudioStyle.panel)
            Line()
            HStack(spacing: 0) {
                library.frame(width: 192).background(StudioStyle.panel)
                Line(vertical: true)
                ScrollView {
                    editor.frame(maxWidth: .infinity, alignment: .topLeading).padding(16)
                }
                Line(vertical: true)
                MasterTargets(draft: $draft, textMode: textMode, message: $message)
                    .frame(width: 272).background(StudioStyle.panel)
            }.frame(maxHeight: .infinity)
            Line()
            HStack(spacing: 12) {
                Text(message.isEmpty ? L("点“完成”保存全部修改，可一次撤销。", "Click Done to save all changes as one undo step.") : message)
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted).lineLimit(2)
                Spacer()
                Button(L("取消", "Cancel")) { dismiss() }
                    .buttonStyle(StudioButtonStyle()).keyboardShortcut(.cancelAction)
                Button(L("完成", "Done")) {
                    do {
                        try draft.commit(to: model)
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(StudioButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).frame(height: 58).background(StudioStyle.panel)
        }.studioSheetSize(width: 932, height: 666)
            .onChange(of: textMode) { _, _ in message = "" }
            .alert(L("无法保存修改", "Can’t Save Changes"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("返回修改", "Back to Editing")) { error = nil }
            } message: { Text(error ?? "") }
            .alert(textMode ? L("删除文字样式？", "Delete this text style?") : L("删除幻灯片母版？", "Delete this slide master?"),
                   isPresented: $confirmingDelete) {
                Button(L("取消", "Cancel"), role: .cancel) {}
                Button(L("删除并保留外观", "Delete & Keep Appearance"), role: .destructive) {
                    if textMode, let id = draft.styleID {
                        draft.project.deleteTextStyle(id)
                        draft.styleID = draft.project.design?.textStyles.first?.id
                    } else if let id = draft.masterID {
                        draft.project.deleteMaster(id, keepAppearance: true)
                        draft.masterID = draft.project.design?.masters.first?.id
                    }
                    message = L("关联已解除，原有外观已保留。", "Links removed. The existing appearance is preserved.")
                }
            } message: {
                Text(textMode ? L("已绑定的文字会保留现有排版。", "Linked text will keep its current formatting.")
                     : L("使用这份母版的页面将保留背景，固定元素会转为各页的可编辑图层。", "Linked slides will keep their backgrounds. Fixed objects will become editable layers on each slide."))
            }
    }

    private var library: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                creationButtons
                Divider().padding(.vertical, 4)
                HStack {
                    Text(textMode ? L("样式", "Styles") : L("母版", "Masters")).font(.headline)
                    Spacer()
                    GlyphButton(icon: "plus.square.on.square", hint: L("制作副本", "Duplicate")) {
                        if textMode, let style = draft.style { draft.add(style.copied()) }
                        else if let master = draft.master { draft.add(master.copied()) }
                        message = ""
                    }.disabled(textMode ? draft.style == nil : draft.master == nil)
                    GlyphButton(icon: "trash", hint: L("删除并保留外观", "Delete & Keep Appearance")) {
                        confirmingDelete = true
                    }.disabled(textMode ? draft.style == nil : draft.master == nil)
                }
                if textMode {
                    ForEach(draft.project.showDesign.textStyles) { style in
                        libraryRow(style.name, color: style.format.color, selected: style.id == draft.styleID) {
                            draft.styleID = style.id
                        }
                    }
                } else {
                    ForEach(draft.project.showDesign.masters) { master in
                        libraryRow(master.name, color: master.background, selected: master.id == draft.masterID) {
                            draft.masterID = master.id
                        }
                    }
                }
            }.padding(13)
        }
    }

    @ViewBuilder private var creationButtons: some View {
        if textMode {
            Button {
                draft.add(ShowTextStyle(name: L("文字样式 ", "Text Style ") + String(draft.project.showDesign.textStyles.count + 1)))
            } label: { Label(L("新建样式", "New Style"), systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(StudioButtonStyle(compact: true))
            Button {
                guard let source = draft.sampleText else { return }
                let name = source.name.isEmpty ? L("文字样式", "Text Style") : source.name
                draft.add(ShowTextStyle(name: name, from: source))
            } label: { Label(L("从所选文字提取", "From Selected Text"), systemImage: "textformat").frame(maxWidth: .infinity, alignment: .leading) }
                .disabled(draft.sampleText == nil).buttonStyle(StudioButtonStyle(compact: true))
                .help(L("以右侧选中第一个文本框的默认格式创建样式。", "Create a style from the first checked text box."))
        } else {
            Button {
                draft.add(SlideMaster(name: L("母版 ", "Master ") + String(draft.project.showDesign.masters.count + 1)))
            } label: { Label(L("新建空白母版", "Blank Master"), systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(StudioButtonStyle(compact: true))
            Button {
                draft.capture(selectedOnly: false)
                message = L("已复制当前页的静态画面，来源页保持原样。", "Static artwork copied. The source slide is unchanged.")
            } label: { Label(L("从当前页提取", "From Current Slide"), systemImage: "rectangle.on.rectangle").frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(StudioButtonStyle(compact: true))
                .help(L("按当前播放头提取背景、可见文字、图片和图形。", "Copy the background and visible text, images and shapes at the playhead."))
            if draft.source.layers.contains(where: { draft.sourceSelection.contains($0.id) && !$0.hidden && [.image, .text].contains($0.kind) }) {
                Button {
                    draft.capture(selectedOnly: true)
                    message = L("已复制所选文字和图片。", "Selected text and images copied.")
                } label: { Label(L("仅提取所选对象", "From Selection"), systemImage: "rectangle.dashed").frame(maxWidth: .infinity, alignment: .leading) }
                    .buttonStyle(StudioButtonStyle(compact: true))
            }
        }
    }

    private func libraryRow(_ name: String, color: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button { action(); message = "" } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(Color(hex: color)).frame(width: 18, height: 15)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(StudioStyle.line))
                Text(name.isEmpty ? L("未命名", "Untitled") : name).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? StudioStyle.accent : Color.primary)
                .padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                .background(selected ? StudioStyle.accent.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 5))
        }.buttonStyle(.plain).studioRowHover().help(name).accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var editor: some View {
        if textMode, let style = draft.style {
            let binding = Binding<ShowTextStyle>(get: { draft.style?.id == style.id ? draft.style ?? style : style },
                                                 set: { draft.project.updateTextStyle($0) })
            MasterTextEditor(style: binding, sample: draft.sampleText, background: draft.project.resolvedPage(draft.source).background)
                .id(style.id)
        } else if !textMode, let master = draft.master {
            let binding = Binding<SlideMaster>(get: { draft.master?.id == master.id ? draft.master ?? master : master }, set: { update in
                guard let index = draft.project.design?.masters.firstIndex(where: { $0.id == update.id }) else { return }
                draft.project.design?.masters[index] = update
            })
            MasterDefinitionEditor(master: binding, source: draft.source, playhead: draft.playhead, assets: model.assets,
                                   images: draft.project.assets.filter { $0.resourceKind == .image },
                                   styles: draft.project.showDesign.textStyles).id(master.id)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Image(systemName: textMode ? "textformat" : "rectangle.on.rectangle")
                    .font(.system(size: 28, weight: .light)).foregroundStyle(StudioStyle.accent)
                Text(textMode ? L("统一全剧文字格式", "Style text across the show") : L("复用背景与固定元素", "Reuse backgrounds and artwork"))
                    .font(.title3.weight(.semibold))
                Text(textMode ? L("新建样式，或在右侧勾选文本框并提取格式。将样式绑定到文字后，修改会同步到所有关联对象。", "Create a style or select text boxes on the right to capture their formatting. Once linked, all instances follow your changes.")
                     : L("从左侧新建母版，或提取当前页的背景、可见文字、图片和图形。音视频、游戏和动画保留在原页。", "Create a blank master or copy the background, visible text and artwork from this slide. Media playback, games and animation stay on the original slide."))
                    .foregroundStyle(StudioStyle.muted).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            }.padding(12)
        }
    }
}

private struct MasterTargets: View {
    @Binding var draft: MasterStyleDraft
    let textMode: Bool
    @Binding var message: String
    @State private var search = ""

    private struct Target: Identifiable {
        let id: UUID
        let page: UUID
        let label: String
        let detail: String
        let linked: UUID?
        let locked: Bool
    }
    private var rows: [Target] {
        let library = draft.project.showDesign
        let masters = Dictionary(uniqueKeysWithValues: library.masters.map { ($0.id, $0.name) })
        let styles = Dictionary(uniqueKeysWithValues: library.textStyles.map { ($0.id, $0.name) })
        var entries: [Target] = []
        for (i, page) in draft.project.pages.enumerated() {
            let label = String(format: "%02d", i + 1) + "  " + page.name
            if textMode {
                for layer in page.layers where layer.kind == .text {
                    let detail = [label, layer.textStyleID.flatMap { styles[$0] }].compactMap { $0 }.joined(separator: " · ")
                    entries.append(.init(id: layer.id, page: page.id, label: layer.text.isEmpty ? layer.name : layer.text,
                                         detail: detail, linked: layer.textStyleID, locked: layer.locked))
                }
            } else {
                var detail = page.masterID.flatMap { masters[$0] } ?? L("未使用母版", "No master")
                if let options = page.masterOptions {
                    if !options.layers { detail += L(" · 仅背景", " · Background only") }
                    if !options.background { detail += L(" · 仅元素", " · Artwork only") }
                }
                entries.append(.init(id: page.id, page: page.id, label: label, detail: detail, linked: page.masterID, locked: false))
            }
        }
        return entries
    }
    private var selection: Binding<Set<UUID>> { textMode ? $draft.textIDs : $draft.slideIDs }
    private func check(_ id: UUID) -> Binding<Bool> {
        let selected = selection
        return Binding(get: { selected.wrappedValue.contains(id) }, set: { checked in
            if checked { selected.wrappedValue.insert(id) }
            else { selected.wrappedValue.remove(id) }
        })
    }
    private func apply() {
        if textMode, let id = draft.styleID {
            let n = draft.project.bindTextStyle(id, to: draft.textIDs)
            message = L("已更新 \(n) 个文本框。点“完成”保存。", "Updated \(n) text boxes. Click Done to save.")
        } else if let id = draft.masterID {
            let n = draft.project.applyMaster(id, to: draft.slideIDs, inheriting: draft.inheritance)
            message = L("已更新 \(n) 页的母版。点“完成”保存。", "Updated masters on \(n) slides. Click Done to save.")
        }
    }
    private func detach(_ keep: Bool) {
        if textMode {
            let n = draft.project.bindTextStyle(nil, to: draft.textIDs)
            message = L("已解除 \(n) 个文本框的关联并保留格式。", "Unlinked \(n) text boxes, preserving their formatting.")
        } else {
            let n = draft.project.detachMasters(from: draft.slideIDs, keepAppearance: keep)
            message = L("已解除 \(n) 页的母版关联。", "Unlinked masters on \(n) slides.")
        }
    }

    var body: some View {
        let all = rows
        let editable = all.filter { !$0.locked }
        let selected = selection.wrappedValue
        let count = selected.count
        let id = textMode ? draft.styleID : draft.masterID
        let attached = all.contains { $0.linked != nil && selected.contains($0.id) }
        let filtered = search.isEmpty ? all : all.filter { ($0.label + " " + $0.detail).localizedCaseInsensitiveContains(search) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(textMode ? L("目标文本框", "Text Boxes") : L("目标页面", "Apply to Slides")).font(.headline)
                    Spacer()
                    Text("\(count) / \(editable.count)").monospacedDigit().foregroundStyle(StudioStyle.muted)
                }
                if !textMode {
                    HStack(spacing: 12) {
                        Toggle(L("继承背景", "Background"), isOn: $draft.inheritance.background)
                        Toggle(L("固定元素", "Artwork"), isOn: $draft.inheritance.layers)
                    }.toggleStyle(.checkbox).controlSize(.small)
                    if let id, let source = draft.capturedFrom[id], selected.contains(source), draft.inheritance.layers {
                        Text(L("已选提取来源页，原图层会叠在母版上。", "The source slide is selected. Its original objects will overlap the master."))
                            .font(.caption).foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    Button(textMode ? L("绑定样式", "Link Style") : L("应用母版", "Apply Master")) { apply() }
                        .buttonStyle(StudioButtonStyle(primary: true, compact: true))
                        .disabled(id == nil || selected.isEmpty || (!textMode && !draft.inheritance.enabled))
                        .help(L("应用到所有已勾选的目标，包括搜索结果之外的选项。", "Apply to all checked items, including those hidden by search."))
                    if textMode {
                        Button(L("解除关联", "Unlink")) { detach(true) }.buttonStyle(StudioButtonStyle(compact: true))
                            .disabled(!attached).help(L("保留当前文字格式", "Keep the current formatting"))
                    } else {
                        Menu(L("解除关联", "Detach")) {
                            Button(L("保留外观，转为普通图层", "Keep Appearance as Local Layers")) { detach(true) }
                            Button(L("移除母版，恢复原页", "Remove Master & Restore Original")) { detach(false) }
                        }.menuStyle(.borderlessButton).fixedSize().disabled(!attached)
                    }
                }
                Divider().padding(.vertical, 2)
                HStack(spacing: 10) {
                    Button(L("当前页", "Current")) { selection.wrappedValue = Set(editable.filter { $0.page == draft.sourceID }.map(\.id)) }
                    Button(L("全剧", "All")) { selection.wrappedValue = Set(editable.map(\.id)) }
                    Button(L("已关联", "Linked")) {
                        selection.wrappedValue = Set(editable.filter { $0.linked == id }.map(\.id))
                    }.disabled(id == nil).help(L("选中所有使用此项的目标", "Select every item using this master or style"))
                    Spacer()
                    Button(L("清空", "Clear")) { selection.wrappedValue = [] }
                }.font(.system(size: 12)).buttonStyle(.link)
                TextField(L("查找页面或对象", "Find slides or objects"), text: $search).textFieldStyle(FieldStyle())
                if filtered.isEmpty {
                    Text(textMode && all.isEmpty ? L("请先在页面上添加文本框。", "Add a text box to a slide first.")
                         : L("没有匹配项。", "No matching items.")).studioText()
                }
                ForEach(filtered) { target in
                    Toggle(isOn: check(target.id)) {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(target.label).lineLimit(1).truncationMode(.tail)
                                Text(target.detail).font(.caption).lineLimit(1).truncationMode(.middle)
                                    .foregroundStyle(target.linked == id && id != nil ? StudioStyle.accent : StudioStyle.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if target.locked { Image(systemName: "lock").foregroundStyle(StudioStyle.muted).accessibilityLabel(L("已锁定", "Locked")) }
                        }
                    }.toggleStyle(.checkbox).disabled(target.locked).padding(.vertical, 2)
                        .contentShape(Rectangle()).studioRowHover().help(target.label + "\n" + target.detail)
                }
            }.padding(14)
        }.onChange(of: textMode) { _, _ in search = "" }
    }
}

private struct MasterTextEditor: View {
    @Binding var style: ShowTextStyle
    let sample: StageLayer?
    let background: String
    private var preview: NSImage {
        var text = StageLayer(kind: .text, name: style.name, transform: .init(width: 2370, height: 690))
        text.text = sample?.text.isEmpty == false ? String((sample?.text ?? "").prefix(180)) : L("主音归来  Aa  123", "The Return of the Tonic  Aa  123")
        text.textDetails = TextDetails(autoHeight: false)
        style.apply(to: &text)
        return StageRenderer.image(RenderFrame(page: StagePage(background: background, layers: [text]), editing: true), width: 832)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            TextField(L("样式名称", "Style name"), text: $style.name).textFieldStyle(FieldStyle())
            Image(nsImage: preview).resizable().aspectRatio(3.2, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityLabel(L("样式预览", "Style preview"))
            Text(L("预览采用当前页底色。样式会更新所有已关联的文本框和母版文字，局部强调保留。", "Previewed on the current background. Edits update all linked text boxes and masters, preserving local emphasis."))
                .studioText()
            Divider()
            MasterTypography(style: $style)
        }
    }
}

private struct MasterTypography: View {
    @Binding var style: ShowTextStyle
    private static let families = NSFontManager.shared.availableFontFamilies.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    private var family: Binding<String> {
        Binding(get: {
            guard !style.format.fontName.isEmpty else { return "" }
            return NSFont(name: style.format.fontName, size: 13)?.familyName ?? style.format.fontName
        }, set: { value in
            let members = NSFontManager.shared.availableMembers(ofFontFamily: value) ?? []
            let regular = members.first { ($0.dropFirst().first as? String)?.localizedCaseInsensitiveContains("regular") == true }
            style.format.fontName = (regular ?? members.first)?.first as? String ?? ""
        })
    }
    private func emphasis(_ key: WritableKeyPath<CharacterFormat, Bool>, icon: String, title: String) -> some View {
        GlyphButton(icon: icon, hint: title, active: style.format[keyPath: key]) { style.format[keyPath: key].toggle() }
            .accessibilityAddTraits(style.format[keyPath: key] ? .isSelected : [])
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Picker(L("字体", "Font"), selection: family) {
                    Text(L("系统字体", "System Font")).tag("")
                    ForEach(Self.families, id: \.self) { Text($0).tag($0) }
                    if !family.wrappedValue.isEmpty, !Self.families.contains(family.wrappedValue) {
                        Text(family.wrappedValue).tag(family.wrappedValue)
                    }
                }.labelsHidden().accessibilityLabel(L("字体", "Font"))
                NumericBox(label: L("字号", "Size"), value: $style.format.fontSize, range: 1...4096, digits: 1).frame(width: 112)
            }
            HStack(spacing: 5) {
                emphasis(\.bold, icon: "bold", title: L("粗体", "Bold"))
                emphasis(\.italic, icon: "italic", title: L("斜体", "Italic"))
                emphasis(\.underline, icon: "underline", title: L("下划线", "Underline"))
                emphasis(\.strikethrough, icon: "strikethrough", title: L("删除线", "Strikethrough"))
                Spacer()
                ColorPicker(L("文字颜色", "Text color"), selection: Binding(get: { Color(hex: style.format.color) },
                             set: { style.format.color = $0.studioHex }), supportsOpacity: false)
            }
            HStack {
                Picker(L("水平对齐", "Alignment"), selection: $style.alignment) {
                    Image(systemName: "text.alignleft").tag(StageAlignment.left).accessibilityLabel(L("居左", "Align left"))
                    Image(systemName: "text.aligncenter").tag(StageAlignment.center).accessibilityLabel(L("居中", "Center"))
                    Image(systemName: "text.alignright").tag(StageAlignment.right).accessibilityLabel(L("居右", "Align right"))
                }.pickerStyle(.segmented).labelsHidden().accessibilityLabel(L("水平对齐", "Alignment"))
                Picker(L("垂直对齐", "Vertical"), selection: $style.anchor) {
                    Text(L("顶部", "Top")).tag(TextAnchor.top)
                    Text(L("居中", "Center")).tag(TextAnchor.middle)
                    Text(L("底部", "Bottom")).tag(TextAnchor.bottom)
                }.frame(width: 166)
            }
            HStack {
                NumericBox(label: L("字距", "Tracking"), value: $style.format.tracking, range: -512...512, digits: 1)
                NumericBox(label: L("行距", "Leading"), value: $style.lineHeight, range: 0.5...5, suffix: "×")
            }
        }
    }
}

private struct MasterDefinitionEditor: View {
    @Binding var master: SlideMaster
    let source: StagePage
    let playhead: Double
    let assets: StudioAssets
    let images: [StudioAsset]
    let styles: [ShowTextStyle]
    @State private var selectedID: UUID?

    private var active: StageLayer? { master.layers.first { $0.id == selectedID } ?? master.layers.last }
    private func add(_ layer: StageLayer) {
        master.layers.append(layer)
        selectedID = layer.id
    }
    private func addText() {
        let title = L("母版文字", "Master Text")
        var layer = StageLayer(kind: .text, name: title, locked: true, text: title)
        layer.textDetails = TextDetails(anchor: .middle)
        if let color = StageRenderer.color(master.background).usingColorSpace(.sRGB),
           color.redComponent * 0.21 + color.greenComponent * 0.72 + color.blueComponent * 0.07 > 0.62 {
            layer.color = "#18181A"
        }
        add(layer)
    }
    private func addImage(_ asset: StudioAsset) {
        let size = assets.image(asset.id)?.size ?? CGSize(width: 640, height: 360)
        let scale = min(1850 / max(1, size.width), 570 / max(1, size.height))
        let pose = StageTransform(width: max(1, size.width * scale), height: max(1, size.height * scale))
        add(StageLayer(kind: .image, name: asset.name, assetID: asset.id, transform: pose, locked: true))
    }
    private func edit(_ source: StageLayer) -> Binding<StageLayer> {
        Binding(get: { master.layers.first { $0.id == source.id } ?? source }, set: { change in
            guard let i = master.layers.firstIndex(where: { $0.id == source.id }) else { return }
            master.layers[i] = change
        })
    }
    private func move(_ id: UUID, by delta: Int) {
        guard let i = master.layers.firstIndex(where: { $0.id == id }), master.layers.indices.contains(i + delta) else { return }
        master.layers.swapAt(i, i + delta)
        selectedID = id
    }
    private var objectMenu: some View {
        Menu {
            Button(L("新建文字", "New Text"), action: addText)
            Menu(L("素材库中的图片与图形", "Images & Shapes in Library")) {
                ForEach(images) { asset in Button(asset.name) { addImage(asset) } }
            }.disabled(images.isEmpty)
            let candidates = source.layers.filter { !$0.hidden && [.image, .text].contains($0.kind) }
            Menu(L("从当前页复制", "Copy from Current Slide")) {
                ForEach(candidates) { layer in
                    Button(layer.name) { if let copy = SlideMaster.fixedLayer(layer, at: playhead) { add(copy) } }
                }
            }.disabled(candidates.isEmpty)
        } label: { Label(L("添加元素", "Add Object"), systemImage: "plus") }
            .menuStyle(.borderlessButton).fixedSize()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                TextField(L("母版名称", "Master name"), text: $master.name).textFieldStyle(FieldStyle())
                ColorPicker(L("背景", "Background"), selection: Binding(get: { Color(hex: master.background) },
                            set: { master.background = $0.studioHex }), supportsOpacity: false).fixedSize()
            }
            MasterArtwork(master: $master, selectedID: $selectedID, assets: assets)
            HStack {
                Text(L("固定元素", "Fixed Artwork")).font(.headline)
                Text("\(master.layers.count)").foregroundStyle(StudioStyle.muted).monospacedDigit()
                Spacer()
                objectMenu
            }
            if let layer = active {
                HStack(spacing: 3) {
                    Picker(L("当前元素", "Selected object"), selection: Binding(get: { active?.id ?? layer.id }, set: { selectedID = $0 })) {
                        ForEach(master.layers.reversed()) { item in
                            Text((item.hidden ? L("已隐藏 · ", "Hidden · ") : "") + item.name).tag(item.id)
                        }
                    }.labelsHidden().accessibilityLabel(L("当前元素", "Selected object"))
                    GlyphButton(icon: layer.hidden ? "eye.slash" : "eye", hint: layer.hidden ? L("显示", "Show") : L("隐藏", "Hide")) {
                        edit(layer).wrappedValue.hidden.toggle()
                    }
                    GlyphButton(icon: "arrow.up", hint: L("上移一层", "Bring Forward")) { move(layer.id, by: 1) }
                        .disabled(master.layers.last?.id == layer.id)
                    GlyphButton(icon: "arrow.down", hint: L("下移一层", "Send Backward")) { move(layer.id, by: -1) }
                        .disabled(master.layers.first?.id == layer.id)
                    GlyphButton(icon: "plus.square.on.square", hint: L("复制元素", "Duplicate Object")) {
                        var copy = layer.copied()
                        copy.transform.x = min(1_000_000, copy.transform.x + 34)
                        copy.transform.y = min(1_000_000, copy.transform.y + 34)
                        copy.name += L(" 副本", " Copy")
                        add(copy)
                    }
                    GlyphButton(icon: "trash", hint: L("删除元素", "Remove Object")) {
                        master.layers.removeAll { $0.id == layer.id }
                        selectedID = master.layers.last?.id
                    }
                }
                MasterObjectEditor(layer: edit(layer), styles: styles, images: images, assets: assets).id(layer.id)
            } else {
                Text(L("可单独使用背景。添加文字，或从素材库与当前页选取图片和图形。", "Use just the background, add text, or choose artwork from the library or this slide."))
                    .studioText()
            }
        }
    }
}

private struct MasterArtwork: View {
    @Binding var master: SlideMaster
    @Binding var selectedID: UUID?
    let assets: StudioAssets
    @State private var origin: StageTransform?

    private func drag(_ layer: StageLayer, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("masterArtwork"))
            .onChanged { value in
                guard let i = master.layers.firstIndex(where: { $0.id == layer.id }), scale > 0 else { return }
                let initial = origin ?? layer.transform
                origin = initial
                selectedID = layer.id
                var pose = initial
                pose.x = min(1_000_000, max(-1_000_000, initial.x + value.translation.width / scale))
                pose.y = min(1_000_000, max(-1_000_000, initial.y + value.translation.height / scale))
                master.layers[i].transform = pose
            }
            .onEnded { _ in origin = nil }
    }

    var body: some View {
        let frame = RenderFrame(page: master.preview, editing: true, image: assets.image)
        let selected = selectedID ?? master.layers.last?.id
        GeometryReader { box in
            let scale = box.size.width / StageRenderer.nativeSize.width
            ZStack(alignment: .topLeading) {
                Image(nsImage: StageRenderer.image(frame, width: 832)).resizable().frame(width: box.size.width, height: box.size.height)
                    .accessibilityLabel(L("母版预览", "Master preview"))
                ForEach(master.layers) { layer in
                    if !layer.hidden {
                        let t = layer.transform
                        Rectangle().fill(Color.clear)
                            .overlay(Rectangle().strokeBorder(.white, lineWidth: layer.id == selected ? 2 : 0))
                            .overlay(Rectangle().strokeBorder(StudioStyle.accent, lineWidth: layer.id == selected ? 1 : 0))
                            .frame(width: max(4, t.width * scale), height: max(4, t.height * scale))
                            .contentShape(Rectangle()).rotationEffect(.degrees(t.rotation))
                            .position(x: t.x * scale, y: t.y * scale)
                            .gesture(drag(layer, scale: scale)).studioPointer(.move)
                            .help(L("拖移元素 · ", "Drag object · ") + layer.name).accessibilityHidden(true)
                    }
                }
            }.coordinateSpace(name: "masterArtwork")
        }.aspectRatio(3.2, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(StudioStyle.line))
    }
}

private struct MasterObjectEditor: View {
    @Binding var layer: StageLayer
    let styles: [ShowTextStyle]
    let images: [StudioAsset]
    let assets: StudioAssets

    private var text: Binding<String> {
        Binding(get: { layer.text }, set: { value in
            var copy = layer
            if !(copy.textDetails?.spans.isEmpty ?? true) {
                // 用实际变动范围替换文字，保留改动范围外的富文本。
                let original = copy.text
                let start = zip(original, value).prefix { $0 == $1 }.count
                let oldTail = original.dropFirst(start)
                let newTail = value.dropFirst(start)
                let end = zip(oldTail.reversed(), newTail.reversed()).prefix { $0 == $1 }.count
                let range = NSRange(location: original.prefix(start).utf16.count, length: oldTail.dropLast(end).utf16.count)
                let attributed = NSMutableAttributedString(attributedString: StageTextLayout.attributed(copy))
                attributed.replaceCharacters(in: range, with: String(newTail.dropLast(end)))
                StageTextLayout.store(attributed, in: &copy)
            } else { copy.text = value }
            StageTextLayout.fitHeight(&copy)
            layer = copy.afterLocalTextEdit(from: layer)
        })
    }
    private var styleLink: Binding<UUID?> {
        Binding(get: { layer.textStyleID }, set: { id in
            if let style = styles.first(where: { $0.id == id }) { style.apply(to: &layer) }
            else { layer.textStyleID = nil }
        })
    }
    private var localFormat: Binding<ShowTextStyle> {
        Binding(get: { ShowTextStyle(name: "", from: layer) }, set: { style in style.apply(to: &layer, linked: false) })
    }
    private var opacity: Binding<Double> {
        Binding(get: { layer.transform.opacity * 100 }, set: { layer.transform.opacity = $0 / 100 })
    }
    private func fitImage(fill: Bool) {
        var object = layer
        object.transform = .full
        object.transform.opacity = layer.transform.opacity
        object.crop = .init()
        if fill, let id = object.assetID, let size = assets.image(id)?.size, size.height > 0, size.width > 0 {
            let ratio = (size.width / size.height) / (object.transform.width / object.transform.height)
            if ratio > 1 {
                let x = min(0.4999, (1 - 1 / ratio) / 2)
                object.crop.left = x
                object.crop.right = x
            } else {
                let y = min(0.4999, (1 - ratio) / 2)
                object.crop.top = y
                object.crop.bottom = y
            }
        }
        layer = object
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField(L("元素名称", "Object name"), text: $layer.name).textFieldStyle(FieldStyle())
            HStack {
                NumericBox(label: "X", value: $layer.transform.x)
                NumericBox(label: "Y", value: $layer.transform.y)
                NumericBox(label: L("角度", "Angle"), value: $layer.transform.rotation, suffix: "°")
            }
            HStack {
                NumericBox(label: L("宽", "Width"), value: $layer.transform.width, range: 1...51200)
                NumericBox(label: L("高", "Height"), value: $layer.transform.height, range: 1...51200)
                NumericBox(label: L("不透明", "Opacity"), value: opacity, range: 0...100, suffix: "%", digits: 1)
            }
            if layer.kind == .text {
                TextField(L("母版文字", "Master text"), text: text, axis: .vertical)
                    .lineLimit(1...6).textFieldStyle(.roundedBorder)
                Picker(L("文字样式", "Text style"), selection: styleLink) {
                    Text(L("独立格式", "Custom")).tag(UUID?.none)
                    ForEach(styles) { item in Text(item.name).tag(Optional(item.id)) }
                }
                if layer.textStyleID == nil { MasterTypography(style: localFormat) }
                else { Text(L("在“全局文字样式”中修改格式，或选择“独立格式”解除关联。", "Edit in Text Styles, or choose Custom to unlink this object.")).studioText() }
            } else {
                Picker(L("替换图片", "Image"), selection: Binding(get: { layer.assetID }, set: { id in
                    guard let asset = images.first(where: { $0.id == id }) else { return }
                    layer.assetID = asset.id
                    layer.crop = .init()
                })) {
                    ForEach(images) { item in Text(item.name).tag(Optional(item.id)) }
                }.disabled(images.isEmpty)
                HStack {
                    Button(L("适应舞台", "Fit to Stage")) { fitImage(fill: false) }
                        .help(L("显示完整图片，保持原比例。", "Show the full image at its original aspect ratio."))
                    Button(L("铺满舞台", "Fill Stage")) { fitImage(fill: true) }
                        .help(L("居中裁切边缘，铺满整个舞台。", "Crop the edges evenly to cover the entire stage."))
                    Button(L("还原裁切", "Reset Crop")) { layer.crop = .init() }
                        .disabled(layer.crop == StageCrop())
                }.buttonStyle(StudioButtonStyle(compact: true))
            }
        }
    }
}
