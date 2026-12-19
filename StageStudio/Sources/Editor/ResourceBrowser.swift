import AppKit
import Accelerate
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// 在隔离的缓存中解码。只有通过验证的文件才会进入当前工程的不可变素材池。
struct ResourceImport {
    var records: [StudioAsset] = []
    var failures: [String] = []
    var reused = 0

    static func read(_ urls: [URL], into store: PackageStore, existing: [StudioAsset]) throws -> Self {
        var batch = Self()
        let scratch = try PackageStore()
        let decoder = StudioAssets(store: scratch)
        var known = Dictionary(existing.map { ($0.sha256, $0) }, uniquingKeysWith: { first, _ in first })
        for url in urls {
            try Task.checkCancellation()
            do {
                guard let kind = ResourceKind(filename: url.lastPathComponent) else {
                    throw StudioError.invalid(L("仅支持图片、视频和音频", "Only images, videos and audio files are supported."))
                }
                let candidate = try autoreleasepool { try decoder.importFile(url, as: kind.layer) }
                if let same = known[candidate.sha256], same.resourceKind == kind {
                    batch.reused += 1
                    if !batch.records.contains(where: { $0.id == same.id }) { batch.records.append(same) }
                } else {
                    let saved = try store.mergeAssets(from: scratch, assets: [candidate])[0]
                    batch.records.append(saved)
                    known[saved.sha256] = saved
                }
            } catch { batch.failures.append(url.lastPathComponent + " · " + error.localizedDescription) }
        }
        return batch
    }
}

extension EditorStore {
    func exportResource(_ asset: StudioAsset, to destination: URL) throws {
        guard project.assets.contains(asset), let source = assets.url(asset.id) else {
            throw StudioError.invalid(L("素材已移除，无法导出。", "This asset was removed and can’t be exported."))
        }
        guard destination.isFileURL, !destination.resolvingSymlinksInPath().pathComponents.dropLast().contains(where: {
            let ext = ($0 as NSString).pathExtension.lowercased()
            return ext == "stageshow" || ext == "stagegame"
        }) else { throw StudioError.invalid(L("请选择工程包之外的文件夹。", "Choose a folder outside the show or game package.")) }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw StudioError.invalid(L("该位置已有同名文件，请另选文件名。原文件未更改。", "A file with that name already exists. Choose a different name. The original file is unchanged."))
        }
        try FileManager.default.copyItem(at: source, to: destination)
    }

    func addLibraryResources(_ records: [StudioAsset]) {
        guard player == nil, !records.isEmpty else { return }
        editDocument(L("导入素材", "Import Assets"), media: records) { project in
            project.libraryAssetIDs = (project.libraryAssetIDs ?? []).union(records.map(\.id))
        }
    }

    var resourceObject: GameObject? {
        guard editingGame, let game = page.game, let module = gameModule, let key = gameObjectID,
              !page.layers.contains(where: { $0.kind == .game && $0.locked }),
              let object = game.resolvedVisuals(module).object(key), !object.locked else { return nil }
        return object
    }

    func applyResourceToObject(_ asset: StudioAsset, objectID: String) throws {
        guard player == nil, resourceObject?.id == objectID, project.assets.contains(asset), asset.resourceKind == .image,
              assets.image(asset.id) != nil, let location = project.locate(pageID) else {
            throw StudioError.invalid(L("无法替换，请检查图片和游戏图层的锁定状态。", "Can’t replace this image. Check the file and make sure the game layer is unlocked."))
        }
        editDocument(L("替换游戏图层图片", "Replace Game Layer Image")) { document in
            if let old = document[location].game?.images[objectID] {
                document.libraryAssetIDs = (document.libraryAssetIDs ?? []).union([old])
            }
            document[location].game?.images[objectID] = asset.id
            document[location].game?.hiddenSlots.remove(objectID)
        }
    }

    func insertResource(_ asset: StudioAsset, as kind: LayerKind) throws {
        guard player == nil, project.assets.contains(asset), let type = asset.resourceKind,
              kind == type.layer || (type == .audio && kind == .sound), assets.url(asset.id) != nil else {
            throw StudioError.invalid(L("素材无法插入当前页。", "Can’t insert this asset on the current slide."))
        }
        var transform = StageTransform.full
        if kind == .image {
            guard let image = assets.image(asset.id) else { throw StudioError.invalid(L("无法读取图片。", "Can’t read the image.")) }
            let scale = min(2180 / image.size.width, 650 / image.size.height)
            transform.width = max(1, image.size.width * scale); transform.height = max(1, image.size.height * scale)
        } else if assets.duration(asset.id) == nil || (kind == .video && assets.poster(asset.id) == nil) {
            throw StudioError.invalid(L("无法读取媒体。", "Can’t read the media file."))
        }
        leaveGame()
        showPageBrowser = false; libraryMode = nil; showInspector = true
        var layer = StageLayer(kind: kind, name: asset.name, assetID: asset.id, transform: transform)
        if kind == .image { layer.stretchImage = true }
        addLayer(layer)
    }

    func locateResource(_ ref: AssetReference, action: GameAction? = nil) {
        guard player == nil, let pageID = ref.id.page, project.locate(pageID) != nil else { return }
        showPageBrowser = false; libraryMode = nil; showInspector = true
        selectPage(pageID)
        switch ref.id.site {
        case .layer(let id): selectLayer(id)
        case .image, .frame, .sound:
            enterGame()
            guard editingGame, let game = page.game, let module = gameModule else { return }
            let visuals = game.resolvedVisuals(module)
            var target = action?.target
            if action == nil {
                switch ref.id.site {
                case .image(let key), .frame(let key, _): target = key
                case .sound: target = ref.actions.first?.target
                default: break
                }
            }
            if let target, let object = visuals.object(target) {
                selectGameObject(target); gamePlayer = object.player ?? gamePlayer
            }
            gameActionID = action?.id
            gameEventID = action?.event
            gameTab = action == nil ? 0 : 1
            if case .sound(let event) = ref.id.site {
                gameEventID = event
                gameActionID = action?.id ?? ref.actions.first?.id; gameTab = 1
            }
        case .policy(let key, _): resourceResult = GameResult(rawValue: key)
        default: break
        }
    }
}

private let resourceTint = StudioStyle.accent.opacity(0.115)

private struct ResourceRemoval: Identifiable {
    let id = UUID()
    let assets: [StudioAsset]
}

struct ResourceBrowser: View {
    @ObservedObject var model: EditorStore
    @Environment(\.dismiss) private var dismiss
    @State private var filter: ResourceKind?
    @State private var query = ""
    @State private var chosen: UUID?
    @State private var checked: Set<AssetReference.ID> = []
    @State private var targeted = false
    private enum Notice {
        case idle, removed(Int), exported(String), imported(Int, Int), replaced(Int)

        var title: String {
            switch self {
            case .idle:
                return L("拖入文件即可入库，原始文件保留在原处。", "Drop files to import copies. Originals stay in place.")
            case .removed(let count):
                return L("已移除 \(count) 份素材。", count == 1 ? "Removed 1 asset." : "Removed \(count) assets.")
            case .exported(let name):
                return L("已导出 ", "Exported ") + name
            case .imported(let added, let reused):
                return L("已导入 \(added) 项，复用 \(reused) 项", "Imported \(added) · Reused \(reused)")
            case .replaced(let count):
                return L("已替换 \(count) 处，旧素材仍保留在库中。", "Replaced \(count). The original stays in the library.")
            }
        }
    }
    @State private var notice = Notice.idle
    @State private var issue: String?
    @State private var removal: ResourceRemoval?
    @State private var busy = false
    @State private var references: AssetReferences

    init(model: EditorStore) {
        self.model = model
        _references = State(initialValue: AssetReferences(model.project))
        _chosen = State(initialValue: model.gameObjectID.flatMap { model.page.game?.images[$0] } ?? model.layer?.assetID)
    }

    private var sheetWidth: CGFloat {
        let screen = NSApp?.mainWindow?.screen ?? NSScreen.main
        return min(958, max(840, (screen?.visibleFrame.width ?? 1100) - 80))
    }

    private var items: [StudioAsset] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.project.assets.filter { asset in
            guard filter == nil || filter == asset.resourceKind else { return false }
            if term.isEmpty || asset.name.localizedCaseInsensitiveContains(term) { return true }
            if let kind = asset.resourceKind {
                if kind.rawValue.localizedCaseInsensitiveContains(term) || kind.englishName.localizedCaseInsensitiveContains(term) { return true }
                if kind == .image, StudioShape.matchesFile(asset.name, term: term) { return true }
            }
            return references[asset.id].contains { $0.matches(term) }
        }
    }
    private var selected: StudioAsset? { items.first { $0.id == chosen } ?? items.first }
    private var uses: [AssetReference] { selected.map { references[$0.id] } ?? [] }
    private var writable: [AssetReference] { uses.filter(\.editable) }
    private var current: Set<AssetReference.ID> { Set(writable.filter { $0.id.page == model.pageID }.map(\.id)) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                catalog
                Divider()
                VStack(spacing: 0) {
                    if let asset = selected {
                        inspector(asset)
                        Divider()
                        links
                        Divider()
                        commands(asset)
                    } else {
                        ContentUnavailableView(L("未选择素材", "No Asset Selected"), systemImage: "photo.stack", description: Text(L("选择素材以查看使用位置。", "Select an asset to see where it’s used.")))
                    }
                }.frame(width: 350).background(StudioStyle.surface)
            }
            Divider()
            footer
        }
        .studioSheetSize(width: sheetWidth, height: 556)
        .studioPanel()
        .disabled(busy || model.player != nil)
        .interactiveDismissDisabled(busy)
        .onAppear { resetChecks() }
        .onChange(of: selected?.id) { resetChecks() }
        .onChange(of: model.project) { references = AssetReferences(model.project); resetChecks() }
        .onChange(of: StudioLanguage.isEnglish) { references = AssetReferences(model.project) }
        .alert(L("素材库", "Asset Library"), isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button(L("好", "OK"), role: .cancel) { issue = nil }
        } message: { Text(issue ?? "") }
        .sheet(item: $removal) { request in removePanel(request.assets) }
    }
    private var header: some View {
        HStack(spacing: 13) {
            Label(L("素材库", "Asset Library"), systemImage: "photo.stack").font(.system(size: 18, weight: .semibold))
            Text(model.project.title).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model.project.title).layoutPriority(-1)
            Spacer()
            Button(L("清理未使用…", "Clean Up Unused…")) {
                removal = ResourceRemoval(assets: model.project.unusedResources)
            }.disabled(model.project.unusedResources.isEmpty).help(L("查看全工程中未使用的素材，再决定是否清理", "Review unused assets before removing them from the show."))
            Button { choose() } label: { Label(L("导入素材…", "Import Assets…"), systemImage: "plus") }
            Button(L("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(StudioButtonStyle(primary: true, compact: true))
        }.controlSize(.large).padding(.horizontal, 20).frame(height: 60)
    }
    private var catalog: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Picker(L("媒体类型", "Media Type"), selection: $filter) {
                    Text(L("全部", "All")).tag(ResourceKind?.none)
                    ForEach(ResourceKind.allCases, id: \.self) { type in Text(type.title).tag(Optional(type)) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: sheetWidth < 920 ? 216 : 248)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    let prompt = L("搜索文件、页面或动作", "Search files, slides or actions")
                    TextField(sheetWidth < 920 ? L("搜索素材", "Search assets") : prompt, text: $query)
                        .textFieldStyle(.plain).help(prompt).accessibilityLabel(prompt)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).help(L("清除搜索", "Clear Search")).accessibilityLabel(L("清除搜索", "Clear Search")).studioPointer(.pointingHand)
                    }
                }.padding(.horizontal, 9).frame(height: 28).background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(StudioStyle.line))
            }.padding(.horizontal, 18).frame(height: 55)
            if items.isEmpty {
                if model.project.assets.isEmpty {
                    ContentUnavailableView(L("拖入素材", "Drop Files Here"), systemImage: "square.and.arrow.down",
                        description: Text(L("可一次导入多张图片、视频或音频，随工程一起保存。", "Import images, videos and audio together. Files are saved with your show.")))
                        .frame(maxHeight: .infinity)
                } else {
                    ContentUnavailableView(L("没有匹配的素材", "No Matching Assets"), systemImage: "magnifyingglass", description: Text(L("换个关键词或媒体类型试试。", "Try another keyword or media type.")))
                        .frame(maxHeight: .infinity)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        let selectedID = selected?.id
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                            ForEach(items) { asset in
                                ResourceTile(asset: asset, assets: model.assets, count: references[asset.id].count,
                                             selected: selectedID == asset.id) {
                                    chosen = asset.id
                                }.id(asset.id)
                            }
                        }.padding(.horizontal, 18).padding(.bottom, 16)
                    }
                    .onAppear { if let chosen { proxy.scrollTo(chosen) } }
                    .onChange(of: chosen) { if let chosen { proxy.scrollTo(chosen) } }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(StudioStyle.panel).contentShape(Rectangle())
        .overlay { if targeted { RoundedRectangle(cornerRadius: 9).strokeBorder(StudioStyle.accent, lineWidth: 3).padding(6).allowsHitTesting(false) } }
        .dropDestination(for: URL.self) { urls, _ in
            guard !busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            load(urls); return true
        } isTargeted: { targeted = $0 }
    }

    private var footer: some View {
        HStack(spacing: 11) {
            if busy { ProgressView().controlSize(.small); Text(L("正在检查并复制素材…", "Checking and copying assets…")) }
            else {
                Text(L("\(items.count) / \(model.project.assets.count) 项", "\(items.count) of \(model.project.assets.count)")).monospacedDigit()
                Divider().frame(height: 14)
                Text(notice.title).lineLimit(1).truncationMode(.middle).help(notice.title).layoutPriority(-1)
            }
            Spacer()
            Button { notice = .idle; model.undo() } label: { Label(L("撤销", "Undo"), systemImage: "arrow.uturn.backward") }
                .help(model.undoTitle ?? L("撤销", "Undo")).disabled(model.undoTitle == nil)
            Button { notice = .idle; model.redo() } label: { Label(L("重做", "Redo"), systemImage: "arrow.uturn.forward") }
                .help(model.redoTitle ?? L("重做", "Redo")).disabled(model.redoTitle == nil)
        }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 19).frame(height: 43)
    }

    private func inspector(_ asset: StudioAsset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(asset.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle).help(asset.name)
            Text(metadata(asset)).foregroundStyle(.secondary).font(.system(size: 12))
            HStack(spacing: 8) {
                if let kind = asset.resourceKind {
                    Button(kind == .audio ? L("插入为音乐", "Add as Music") : L("插入当前页", "Add to Slide")) { insert(asset, kind.layer) }
                        .buttonStyle(StudioButtonStyle(primary: true, compact: true)).help(L("插入到「\(model.page.name)」的最上方", "Add as the top layer on “\(model.page.name)”"))
                    if kind == .audio { Button(L("插入为音效", "Add as Sound")) { insert(asset, .sound) } }
                    if kind == .image && model.project.kind == .show {
                        Button(L("设为备用画面", "Set as Backup")) { model.editDocument(L("设置备用画面", "Set Backup Image")) { $0.backupAssetID = asset.id } }
                            .disabled(model.project.backupAssetID == asset.id)
                    }
                }
            }.padding(.top, 2)
            if asset.resourceKind == .image, let object = model.resourceObject, model.page.game?.images[object.id] != asset.id {
                Button {
                    do { try model.applyResourceToObject(asset, objectID: object.id); dismiss() }
                    catch { issue = error.localizedDescription }
                } label: {
                    Label(L("替换「\(object.name)」的图片", "Replace image for “\(object.name)”"), systemImage: "arrow.triangle.2.circlepath").lineLimit(1).truncationMode(.middle).help(object.name)
                }.buttonStyle(.link)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(17)
    }

    private var links: some View {
        VStack(spacing: 0) {
            HStack {
                Text(L("使用位置  \(uses.count)", "References  \(uses.count)")).fontWeight(.semibold)
                Spacer()
                Button(L("仅当前页", "This Slide")) { checked = current }.disabled(current.isEmpty).help(L("仅勾选本页可替换的位置", "Select editable references on this slide only"))
                Button(checked.count == writable.count ? L("清除", "Clear") : L("全选", "Select All")) {
                    checked = checked.count == writable.count ? [] : Set(writable.map(\.id))
                }.disabled(writable.isEmpty)
            }.buttonStyle(.link).font(.system(size: 12.5)).padding(.horizontal, 17).frame(height: 42)
            if uses.isEmpty {
                ContentUnavailableView(L("暂未使用", "Unused"), systemImage: "link", description: Text(L("已入库，可随工程保存。", "Stored in the library and saved with your document.")))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(uses) { ref in referenceRow(ref) }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                }.id(selected?.id)
            }
        }.frame(maxHeight: .infinity, alignment: .top)
    }

    private func referenceRow(_ ref: AssetReference) -> some View {
        let active = checked.contains(ref.id)
        return HStack(alignment: .top, spacing: 8) {
            if ref.editable {
                Toggle(ref.title, isOn: Binding(get: { checked.contains(ref.id) }, set: { value in
                    if value { checked.insert(ref.id) } else { checked.remove(ref.id) }
                })).labelsHidden().toggleStyle(.checkbox).help(L("勾选要替换的位置", "Select this reference for replacement"))
            } else { Image(systemName: "lock.fill").foregroundStyle(.secondary).frame(width: 14) }
            VStack(alignment: .leading, spacing: 4) {
                Text(ref.title).fontWeight(.medium)
                Text(ref.location).foregroundStyle(.secondary)
                if let reason = ref.readOnly { Text(reason).foregroundStyle(.secondary).font(.caption) }
                ForEach(ref.effects.indices, id: \.self) { index in
                    if ref.actions.indices.contains(index) {
                        Button { reveal(ref, action: ref.actions[index]) } label: { Text(ref.effects[index]) }.buttonStyle(.link)
                    } else { Text(ref.effects[index]).foregroundStyle(.secondary) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if ref.id.page != nil {
                Button { reveal(ref) } label: { Image(systemName: "scope").font(.system(size: 15)) }
                    .buttonStyle(.plain).foregroundStyle(StudioStyle.accent).help(L("定位到 ", "Show ") + ref.title)
                    .accessibilityLabel(L("定位到 ", "Show ") + ref.title)
            } else if ref.id.site == .backup {
                Button(L("解除", "Unlink")) { model.editDocument(L("解除备用画面", "Unlink Backup Image")) { $0.backupAssetID = nil } }.buttonStyle(.link)
            }
        }.font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        .padding(10).background(active ? resourceTint : StudioStyle.panel, in: RoundedRectangle(cornerRadius: 7))
    }

    private func commands(_ asset: StudioAsset) -> some View {
        HStack {
            Button { removal = ResourceRemoval(assets: [asset]) } label: { Label(L("删除…", "Delete…"), systemImage: "trash") }
                .buttonStyle(.borderless).foregroundStyle(StudioStyle.danger)
            Button { export(asset) } label: { Label(L("导出…", "Export…"), systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderless).help(L("按原文件格式导出，保留 SVG 源码和媒体编码", "Export the original file, preserving SVG source and media encoding."))
            Spacer()
            Menu(L("替换所选 \(checked.count) 处", "Replace (\(checked.count))")) {
                Button(L("从文件替换…", "Replace from File…")) { choose(replacing: asset) }
                let alternatives = model.project.assets.filter { $0.id != asset.id && $0.resourceKind == asset.resourceKind }
                if !alternatives.isEmpty {
                    Section(L("从素材库选择", "Choose from Library")) {
                        ForEach(alternatives) { target in Button(target.name) { replace(asset, with: target, at: checked) } }
                    }
                }
            }.fixedSize().disabled(checked.isEmpty)
                .help(L("仅替换勾选的引用", "Replace checked references only"))
        }.padding(.horizontal, 18).frame(height: 55)
    }

    private func removePanel(_ assets: [StudioAsset]) -> some View {
        let refs = assets.flatMap { references[$0.id] }
        return VStack(alignment: .leading, spacing: 16) {
            Text(refs.isEmpty
                 ? L("从工程删除 \(assets.count) 份素材？", assets.count == 1 ? "Remove this asset?" : "Remove \(assets.count) assets?")
                 : L("仍有 \(refs.count) 处引用，无法删除", "Can’t delete assets in use (\(refs.count))")).font(.title3.bold())
            if assets.count == 1 { Text(assets[0].name).lineLimit(1).truncationMode(.middle).help(assets[0].name) }
            else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(assets) { asset in
                            Label(asset.name, systemImage: asset.resourceKind?.layer.icon ?? "doc")
                                .frame(maxWidth: .infinity, alignment: .leading).lineLimit(1).truncationMode(.middle).help(asset.name)
                        }
                    }
                }.frame(maxHeight: 205)
            }
            if refs.isEmpty {
                Text(L("这些素材没有页面、备用画面或历史引用。删除后可以撤销，磁盘上的原始文件会保留。", "No slides, backup images or history entries use these assets. You can undo this action. Original files stay on disk.")).foregroundStyle(.secondary)
            } else {
                Text(L("请先替换或解除下列引用。换曲历史中的素材必须保留。", "Replace or unlink these references first. Assets in track history must be kept.")).foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(refs) { ref in
                            Text(ref.summary).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                            Divider()
                        }
                    }
                }.frame(maxHeight: 235)
            }
            HStack {
                Spacer()
                Button(refs.isEmpty ? L("取消", "Cancel") : L("返回素材库", "Back to Library")) { removal = nil }.keyboardShortcut(.cancelAction)
                if refs.isEmpty {
                    Button(L("删除", "Delete"), role: .destructive) {
                        removal = nil
                        do {
                            let next = try model.project.removingResources(Set(assets.map(\.id)))
                            model.editDocument(L("删除素材", "Delete Assets")) { $0 = next }
                            notice = .removed(assets.count)
                        } catch { issue = error.localizedDescription }
                    }
                }
            }
        }.padding(23).frame(width: 436).studioPanel()
    }

    private func export(_ asset: StudioAsset) {
        let panel = NSSavePanel()
        panel.title = L("导出原始素材", "Export Original Asset")
        panel.prompt = L("导出", "Export")
        panel.nameFieldStringValue = (asset.name as NSString).lastPathComponent
        panel.isExtensionHidden = false
        panel.message = L("将保留文件的原始内容和格式，请使用新的文件名或位置。", "Choose a new name or location. The original contents and format will be preserved.")
        if let type = UTType(filenameExtension: (asset.path as NSString).pathExtension), !type.isDynamic {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try model.exportResource(asset, to: destination)
            notice = .exported(destination.lastPathComponent)
        } catch { issue = error.localizedDescription }
    }

    private func resetChecks() {
        checked = []
        if current.count == 1 { checked = current }
        else if let layer = model.layerID, let match = current.first(where: { $0.site == .layer(layer) }) {
            checked = [match]
        } else if let slot = model.gameObjectID, let match = current.first(where: { $0.site == .image(slot) }) {
            checked = [match]
        }
    }

    private func metadata(_ asset: StudioAsset) -> String {
        var pieces = [asset.resourceKind?.title ?? L("未知类型", "Unknown type"), (asset.name as NSString).pathExtension.uppercased()]
        if let url = model.assets.url(asset.id), let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
            pieces.append(ByteCountFormatStyle(spellsOutZero: false, locale: StudioLanguage.current.locale).format(Int64(bytes)))
        }
        if asset.resourceKind == .image, let size = model.assets.image(asset.id)?.size {
            pieces.append(String(format: "%.0f × %.0f", size.width, size.height))
        } else if let duration = model.assets.duration(asset.id) { pieces.append(studioTime(duration)) }
        return pieces.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private func choose(replacing asset: StudioAsset? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = asset == nil
        panel.title = asset == nil ? L("导入素材", "Import Assets") : L("仅替换勾选的 \(checked.count) 处引用", "Replace Selected References (\(checked.count))")
        panel.prompt = asset == nil ? L("导入", "Import") : L("替换", "Replace")
        switch asset?.resourceKind {
        case .image: panel.allowedContentTypes = [.image, .svg]
        case .video: panel.allowedContentTypes = [.movie, .video]
        case .audio: panel.allowedContentTypes = [.audio]
        case nil: panel.allowedContentTypes = [.image, .svg, .movie, .video, .audio]
        }
        if panel.runModal() == .OK { load(panel.urls, replacing: asset) }
    }

    private func load(_ urls: [URL], replacing asset: StudioAsset? = nil) {
        guard model.player == nil, !busy else { return }
        let document = model.documentID, existing = model.project.assets, pool = model.assets.store, scope = checked
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let batch = try await Task.detached(priority: .userInitiated) {
                    try ResourceImport.read(urls, into: pool, existing: existing)
                }.value
                guard model.documentID == document, model.player == nil else { return }
                if let asset, let target = batch.records.first { replace(asset, with: target, at: scope) }
                else if asset == nil {
                    model.addLibraryResources(batch.records)
                    if let first = batch.records.first { query = ""; filter = nil; chosen = first.id }
                    notice = .imported(urls.count - batch.failures.count - batch.reused, batch.reused)
                }
                if !batch.failures.isEmpty {
                    issue = L("有 \(batch.failures.count) 项无法导入。\n", "Failed to import \(batch.failures.count) of \(urls.count) files.\n") + batch.failures.prefix(6).joined(separator: "\n")
                }
            } catch { issue = error.localizedDescription }
        }
    }

    private func replace(_ asset: StudioAsset, with target: StudioAsset, at scope: Set<AssetReference.ID>) {
        guard model.player == nil else { return }
        do {
            guard target.id != asset.id else { throw StudioError.invalid(L("文件内容相同，无需替换。", "The files are identical. No replacement is needed.")) }
            var draft = model.project
            if !draft.assets.contains(target) { draft.assets.append(target) }
            guard model.assets.url(target.id) != nil else { throw StudioError.invalid(L("替换文件不可用。", "The replacement file is unavailable.")) }
            let duration = target.resourceKind == .image ? nil : model.assets.duration(target.id)
            let next = try draft.replacingResource(asset.id, with: target.id, at: scope, duration: duration)
            model.editDocument(L("替换素材引用", "Replace Asset References")) { $0 = next }
            notice = .replaced(scope.count)
        } catch { issue = error.localizedDescription }
    }

    private func insert(_ asset: StudioAsset, _ kind: LayerKind) {
        do { try model.insertResource(asset, as: kind); dismiss() }
        catch { issue = error.localizedDescription }
    }

    private func reveal(_ ref: AssetReference, action: GameAction? = nil) {
        model.locateResource(ref, action: action)
        dismiss()
        if case .policy = ref.id.site, model.resourceResult != nil {
            DispatchQueue.main.async { model.activeSheet = .settlement }
        }
    }
}

private struct ResourceTile: View {
    let asset: StudioAsset
    let assets: StudioAssets
    let count: Int
    let selected: Bool
    let select: () -> Void
    @State private var hover = false
    @State private var peaks: [Float] = []
    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                preview.frame(maxWidth: .infinity).frame(height: 88)
                    .background(asset.resourceKind == .audio ? StudioStyle.teal.opacity(0.10) : StudioStyle.base)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                Text(asset.name).font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1).truncationMode(.middle).padding(.top, 8)
                HStack {
                    Label(asset.resourceKind?.title ?? L("未知", "Unknown"), systemImage: asset.resourceKind?.layer.icon ?? "doc")
                    Spacer()
                    Text(count == 0 ? L("未使用", "Unused") : L("\(count) 处引用", count == 1 ? "1 use" : "\(count) uses"))
                }.font(.system(size: 11)).foregroundStyle(selected ? StudioStyle.accent : .secondary).padding(.top, 4)
            }
            .padding(8).contentShape(Rectangle())
            .background(selected ? resourceTint : StudioStyle.surface, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected || hover ? StudioStyle.accent : StudioStyle.line,
                                                                    lineWidth: selected ? 2 : 1))
        }.buttonStyle(.plain).help(asset.name).onHover { hover = $0 }.studioPointer(.pointingHand)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: asset.id) {
            guard asset.resourceKind == .audio, let url = assets.url(asset.id), peaks.isEmpty else { return }
            let task = Task.detached(priority: .utility) { try? Self.waveform(url) }
            let samples = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
            if !Task.isCancelled { peaks = samples ?? [] }
        }
    }

    /// 分块读取所有声道，每块只保留峰值，避免为缩略图分配整曲 PCM。
    private nonisolated static func waveform(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192) else { return [] }
        var levels = [Float](repeating: 0, count: 128)
        while file.framePosition < file.length {
            try Task.checkCancellation()
            let start = file.framePosition
            try file.read(into: buffer, frameCount: 8192)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            var offset = 0
            while offset < Int(buffer.frameLength) {
                let frame = start + Int64(offset)
                let bucket = min(127, Int(128 * frame / file.length))
                let next = (Int64(bucket + 1) * file.length + 127) / 128
                let count = min(Int(buffer.frameLength) - offset, max(1, Int(next - frame)))
                for channel in 0..<Int(file.processingFormat.channelCount) {
                    var peak: Float = 0
                    vDSP_maxmgv(channels[channel] + offset, 1, &peak, vDSP_Length(count))
                    if peak.isFinite { levels[bucket] = max(peak, levels[bucket]) }
                }
                offset += count
            }
        }
        return levels
    }

    @ViewBuilder private var preview: some View {
        if asset.resourceKind == .image, let image = assets.image(asset.id) {
            Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
        } else if asset.resourceKind == .video, let image = assets.poster(asset.id) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
        } else if asset.resourceKind == .audio {
            if peaks.isEmpty { Image(systemName: "waveform").font(.title).foregroundStyle(.secondary) }
            else {
                Canvas { context, size in
                    let count = max(1, min(peaks.count, Int(size.width / 2.5)))
                    var path = Path()
                    for i in 0..<count {
                        let range = (i * peaks.count / count)..<((i + 1) * peaks.count / count)
                        let peak = CGFloat(peaks[range].max() ?? 0)
                        let h = max(1, min(1, peak) * size.height)
                        path.addRect(CGRect(x: CGFloat(i) * size.width / CGFloat(count), y: (size.height - h) / 2, width: 1.6, height: h))
                    }
                    context.fill(path, with: .color(StudioStyle.teal))
                }.padding(9)
            }
        } else { Label(L("无法预览", "Preview unavailable"), systemImage: "exclamationmark.triangle").foregroundStyle(.secondary) }
    }
}
