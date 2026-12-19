import AppKit
import CryptoKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

extension EditorStore {
    /// 欢迎页只暂时遮住工作区。选中同一文稿时直接返回，尤其不能重读磁盘覆盖未保存的编辑。
    func resumeFromWelcome() {
        guard welcome == .returning, player == nil, activeSheet == nil, libraryMode == nil else { return }
        welcome = nil
        titleChanged?()
    }

    func openFromWelcome(_ url: URL, relocating previous: RecentProject? = nil) {
        guard welcome != nil, player == nil, activeSheet == nil, libraryMode == nil, issue == nil,
              let target = RecentProject(url) else { return }
        let recent = recentProjects
        if welcome == .returning, fileURL?.standardized.path == target.path {
            if let previous {
                let title = recent.entries.first { $0.id == target.id }?.title ?? target.title
                recent.record(url, title: title)
                recent.finishRelocation(previous, opened: url)
            }
            resumeFromWelcome()
            return
        }
        let before = documentID
        requestOpen(url)
        if let previous, (before != documentID && fileURL?.standardized.path == target.path) ||
            tabs?.document.fileURL?.standardized.path == target.path {
            recent.finishRelocation(previous, opened: url)
        }
    }
}

struct WelcomeView: View {
    @ObservedObject var model: EditorStore
    @ObservedObject private var recent: RecentProjects
    @State private var dragging = false
    @State private var query = ""

    init(model: EditorStore) {
        self.model = model
        self.recent = model.recentProjects
    }

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = geometry.size.height < 600 || geometry.size.width < 900 ? 10 : 28
            let width = max(1, min(1120, geometry.size.width - 2 * inset))
            let height = max(1, min(698, geometry.size.height - 2 * inset))
            VStack(spacing: 0) {
                header
                Line()
                if width >= 790 {
                    HStack(spacing: 0) {
                        GeometryReader { area in
                            ScrollView {
                                actions.frame(minHeight: area.size.height)
                            }.scrollBounceBehavior(.basedOnSize)
                        }.frame(width: min(430, max(306, width * 0.39)))
                            .background(StudioStyle.panel)
                        Line(vertical: true)
                        projects
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            actions.background(StudioStyle.panel)
                            Line()
                            projects.frame(height: 430)
                        }
                    }
                }
                Line()
                footer
            }
            .frame(width: width, height: height)
            .background(StudioStyle.surface)
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .strokeBorder(dragging ? StudioStyle.accent : StudioStyle.line, lineWidth: dragging ? 3 : 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.085), radius: 22, y: 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(StudioStyle.base)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, RecentProject(url) != nil else {
                model.issue = L("请一次拖入一份 .stageshow 或 .stagegame 工程。",
                                "Drop one .stageshow or .stagegame document at a time.")
                return false
            }
            // 先结束 Finder 的拖放会话，再显示保存确认或找回素材面板。
            DispatchQueue.main.async { model.openFromWelcome(url) }
            return true
        } isTargeted: { dragging = $0 }
        .onExitCommand {
            if !query.isEmpty { query = "" }
            else { model.resumeFromWelcome() }
        }
    }

    private var projects: some View {
        WelcomeRecents(model: model, recent: recent, query: $query, dragging: dragging)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                brand
                Spacer(minLength: 12)
                StudioLanguagePicker(model: model)
                StudioThemePicker(model: model)
            }
            VStack(alignment: .leading, spacing: 10) {
                brand
                HStack { StudioLanguagePicker(model: model); StudioThemePicker(model: model) }
            }
        }.padding(.horizontal, 26).padding(.vertical, 16)
    }

    private var brand: some View {
        HStack(spacing: 10) {
            WelcomeArtwork(name: "icon").frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(StudioProduct.name).font(.system(size: 23, weight: .bold))
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(verbatim: version).font(.callout.monospacedDigit()).foregroundStyle(StudioStyle.muted)
                    }
                }
                Text(L("互动舞台编辑器", "Interactive Show Editor"))
                    .font(.system(size: 12)).foregroundStyle(StudioStyle.muted)
            }
        }.fixedSize()
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 20) {
            if model.welcome == .returning {
                Button { model.resumeFromWelcome() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.backward").foregroundStyle(StudioStyle.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("返回编辑", "Back to Editor")).fontWeight(.semibold)
                            Text(verbatim: model.project.title + (model.dirty ? L(" · 未保存", " · Unsaved") : ""))
                                .font(.callout).foregroundStyle(StudioStyle.muted).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 4)
                        Text("Esc").font(.caption).foregroundStyle(StudioStyle.muted)
                    }.padding(8).contentShape(Rectangle()).studioRowHover()
                }.buttonStyle(.plain).studioPointer(.pointingHand)
                    .help(L("回到当前工程，保留编辑和撤销记录。", "Return to the current document with edits and undo history intact."))
            }
            VStack(spacing: 10) {
                launchAction(L("新建演出", "New Show"), icon: "plus", shortcut: "⌘N", primary: true) {
                    model.requestNew()
                }
                launchAction(L("打开工程…", "Open Document…"), icon: "folder", shortcut: "⌘O") {
                    model.requestOpen()
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text(L("打开两幕示例", "Open a Two-Act Sample"))
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(StudioStyle.muted)
                VStack(spacing: 0) {
                    sampleCover
                    HStack(spacing: 0) {
                        sampleButton(english: false)
                        Line(vertical: true).frame(height: 22)
                        sampleButton(english: true)
                    }.background(StudioStyle.surface)
                    Line()
                    Button {
                        model.requestSparksShow()
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "sparkles").foregroundStyle(StudioStyle.amber)
                            Text(L("星火合奏", "Sparks in Concert")).fontWeight(.semibold)
                            Spacer(minLength: 3)
                            Text(L("动画与舞台提示", "Motion & cues")).font(.caption).foregroundStyle(StudioStyle.muted)
                            Image(systemName: "arrow.up.right").font(.caption)
                        }.padding(.horizontal, 14).frame(height: 42).contentShape(Rectangle()).studioRowHover()
                    }.buttonStyle(.plain).studioPointer(.pointingHand)
                        .background(StudioStyle.surface)
                        .help(L("打开演示母版、动画、字幕、提示与游戏难度的副本", "Open the sample with masters, motion, captions, cues and game difficulties"))
                }.clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioStyle.line))
            }
        }.padding(.horizontal, 26).padding(.vertical, 20).frame(maxWidth: .infinity)
    }

    private var sampleCover: some View {
        Color(red: 0.034, green: 0.14, blue: 0.17)
            .aspectRatio(3.2, contentMode: .fit)
            .overlay { WelcomeArtwork(name: "overture") }
            .overlay {
                VStack(spacing: 4) {
                    Text(L("主音归来", "The Return of the Tonic"))
                        .font(StudioLanguage.isEnglish ? .system(size: 21, weight: .semibold, design: .serif)
                              : .custom("STSongti-SC-Black", size: 30))
                        .lineLimit(1).minimumScaleFactor(0.64)
                    Text(L("互动音乐剧", "Interactive Musical"))
                        .font(.system(size: 10, weight: .medium)).tracking(StudioLanguage.isEnglish ? 0.8 : 3)
                }.foregroundStyle(Color(red: 1, green: 0.92, blue: 0.76)).padding(.horizontal, 32)
            }
    }

    private func sampleButton(english: Bool) -> some View {
        let hint = english ? L("打开英文示例副本", "Open an editable English sample")
                           : L("打开中文示例副本", "Open an editable Chinese sample")
        return Button { model.requestNew(example: true, english: english) } label: {
            HStack(spacing: 8) {
                Text(verbatim: english ? "English" : "简体中文")
                Image(systemName: "arrow.up.right").font(.caption)
            }.font(.system(size: 13, weight: .medium)).foregroundStyle(StudioStyle.accent)
                .frame(maxWidth: .infinity).frame(height: 41).contentShape(Rectangle()).studioRowHover()
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint).studioPointer(.pointingHand)
    }

    private func launchAction(_ title: String, icon: String, shortcut: String, primary: Bool = false,
                              perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium)).frame(width: 20)
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(verbatim: shortcut).font(.system(size: 12, weight: .medium)).opacity(0.83)
            }.padding(.horizontal, 15).frame(height: 44)
                .foregroundStyle(primary ? Color.white : StudioStyle.white)
                .background(primary ? StudioStyle.actionFill : StudioStyle.surface, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(primary ? Color.clear : StudioStyle.line))
                .contentShape(Rectangle()).studioRowHover(radius: 8)
        }.buttonStyle(.plain).help(title + "  " + shortcut).studioPointer(.pointingHand)
    }

    private var footer: some View {
        HStack(spacing: 18) {
            Toggle(L("启动时显示欢迎页", "Show Welcome on launch"), isOn: $recent.showsOnLaunch)
                .toggleStyle(.checkbox)
                .help(L("取消勾选后，仍可从“文件”菜单回到欢迎页。",
                        "You can always return to Welcome from the File menu."))
            Spacer(minLength: 0)
            Button { model.presentWelcomeRecovery?() } label: {
                Label(L("恢复未保存的副本…", "Recover Unsaved Copies…"), systemImage: "clock.arrow.circlepath")
            }.disabled(model.presentWelcomeRecovery == nil)
                .help(L("查找本机保留的自动恢复副本", "Find recovery copies stored on this Mac"))
            Button { model.activeSheet = .help } label: {
                Label(L("操作指南", "User Guide"), systemImage: "questionmark.circle")
            }.help(L("查看 ", "Read the ") + StudioProduct.guideTitle)
        }.font(.system(size: 12.5)).lineLimit(1).buttonStyle(.link)
            .padding(.horizontal, 28).frame(height: 54)
    }
}

private struct WelcomeRecents: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var recent: RecentProjects
    @Binding var query: String
    let dragging: Bool
    @FocusState private var searching: Bool
    @State private var refresh = 0
    @State private var confirmingClear = false

    private var matches: [RecentProject] { recent.entries.filter { $0.matches(query) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(L("最近工程", "Recent Projects")).font(.system(size: 21, weight: .semibold))
                if !recent.entries.isEmpty {
                    Text(String(matches.count)).monospacedDigit().foregroundStyle(StudioStyle.muted)
                }
                Spacer()
                if !recent.entries.isEmpty {
                    GlyphButton(icon: "arrow.clockwise", hint: L("重新检查文件位置", "Check File Locations Again")) {
                        refresh &+= 1
                    }
                    Menu {
                        Button(L("清除未置顶的记录…", "Clear Unpinned Recents…")) { confirmingClear = true }
                            .disabled(recent.entries.allSatisfy(\.isPinned))
                    } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(L("管理最近工程", "Manage Recent Projects"))
                        .help(L("管理最近工程", "Manage Recent Projects"))
                }
            }
            if !recent.entries.isEmpty {
                searchField
            }
            if recent.entries.isEmpty || matches.isEmpty || dragging {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(matches) { item in
                            WelcomeRecentRow(model: model, recent: recent, item: item, refresh: refresh)
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, 25).padding(.vertical, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: recent.entries.isEmpty) { _, empty in if empty { query = "" } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh &+= 1
        }
        .alert(L("清除未置顶的记录？", "Clear unpinned recents?"), isPresented: $confirmingClear) {
            Button(L("取消", "Cancel"), role: .cancel) {}
            Button(L("清除记录", "Clear Recents"), role: .destructive) { recent.clearUnpinned(); query = "" }
        } message: {
            Text(L("只清除这份列表中的记录，置顶工程和磁盘上的文件都会保留。",
                   "This only clears entries in this list. Pinned projects and files on disk are kept."))
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Button { searching = true } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(StudioStyle.muted)
            }.buttonStyle(.plain).keyboardShortcut("f", modifiers: .command)
                .accessibilityLabel(L("查找最近工程", "Search Recent Projects")).help(L("查找最近工程  ⌘F", "Search Recent Projects  ⌘F"))
            TextField(L("搜索名称或路径", "Search by name or path"), text: $query)
                .textFieldStyle(.plain).focused($searching)
                .onSubmit {
                    guard let first = matches.first, !query.isEmpty else { return }
                    model.openFromWelcome(first.url)
                }
            if !query.isEmpty {
                GlyphButton(icon: "xmark.circle.fill", hint: L("清空搜索", "Clear Search"), size: 20) {
                    query = ""; searching = true
                }
            }
        }.padding(.horizontal, 10).frame(height: 33)
            .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? StudioStyle.accent : StudioStyle.line))
    }

    private var emptyState: some View {
        let noMatch = !recent.entries.isEmpty && !dragging
        return VStack(spacing: 10) {
            Image(systemName: noMatch ? "magnifyingglass" : "folder.badge.plus")
                .font(.system(size: 36, weight: .light)).foregroundStyle(StudioStyle.accent)
                .padding(.bottom, 3).accessibilityHidden(true)
            Text(noMatch ? L("没有匹配的工程", "No Matching Projects")
                 : dragging ? L("松开即可打开工程", "Drop to Open")
                 : L("还没有最近工程", "No Recent Projects"))
                .font(.system(size: 15, weight: .semibold))
            if noMatch {
                Button(L("清空搜索", "Clear Search")) { query = ""; searching = true }
                    .buttonStyle(.link)
            } else {
                Text(L("将演出工程或独立游戏拖到这里即可打开。",
                       "Drop a show or standalone game here to open it."))
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(StudioStyle.muted)
                Text(verbatim: ".stageshow   ·   .stagegame").font(.caption.monospaced()).foregroundStyle(StudioStyle.muted)
            }
        }.padding(12).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioStyle.accent.opacity(dragging ? 0.09 : 0.025), in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(dragging ? StudioStyle.accent : StudioStyle.line, style: .init(lineWidth: 1.5, dash: [5, 4]))
            }
    }
}

private struct WelcomeRecentRow: View {
    @ObservedObject var model: EditorStore
    @ObservedObject var recent: RecentProjects
    let item: RecentProject
    let refresh: Int
    @State private var preview: WelcomePreview?

    private var current: Bool { model.welcome == .returning && model.fileURL?.standardized.path == item.path }
    private var unavailable: Bool { preview?.unavailable == true }
    private var pinTitle: String { item.isPinned ? L("取消置顶", "Unpin") : L("置顶", "Pin") }
    private var locateTitle: String { L("重新定位…", "Locate…") }
    private var openTitle: String {
        if current { return L("返回编辑", "Back to Editor") }
        return unavailable ? locateTitle : L("打开", "Open")
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: open) {
                HStack(spacing: 12) {
                    thumbnail
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).font(.system(size: 14, weight: .semibold)).truncationMode(.middle)
                        Text(verbatim: item.displayPath).font(.system(size: 11.5)).truncationMode(.middle)
                            .foregroundStyle(StudioStyle.muted)
                        details
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).studioPointer(.pointingHand)
            .accessibilityHint(openTitle).help(openTitle + "  " + item.path)
            if unavailable && !current {
                Button(locateTitle, action: locate).buttonStyle(.link).fixedSize()
            }
            GlyphButton(icon: item.isPinned ? "pin.fill" : "pin", hint: pinTitle, active: item.isPinned) {
                recent.togglePin(item)
            }
            Menu { moreActions } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 22, height: 24)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("更多操作", "More Actions") + " · " + item.title)
                .help(L("更多操作", "More Actions"))
        }
        .lineLimit(1).padding(.vertical, 9).padding(.horizontal, 7)
        .background(current ? StudioStyle.accent.opacity(0.07) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle()).studioRowHover(radius: 8)
        .contextMenu { moreActions }
        .task(id: refresh) {
            let value = await WelcomePreviewReader.shared.inspect(item)
            if !Task.isCancelled { preview = value }
        }
    }

    @ViewBuilder private var moreActions: some View {
        Button(openTitle, action: open)
        if !unavailable || current { Button(locateTitle, action: locate) }
        Button(L("在访达中显示", "Show in Finder")) {
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        }.disabled(unavailable)
        Divider()
        Button(pinTitle) { recent.togglePin(item) }
        Button(L("从最近工程中移除", "Remove from Recent Projects")) { recent.remove(item) }
    }

    private var thumbnail: some View {
        ZStack {
            if let image = preview?.art {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                StudioStyle.accent.opacity(0.085)
                Image(systemName: unavailable ? "folder.badge.questionmark" : item.isGame ? "gamecontroller" : "rectangle.on.rectangle")
                    .font(.system(size: 19)).foregroundStyle(unavailable ? StudioStyle.amber : StudioStyle.accent)
            }
        }.frame(width: 80, height: 36).clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioStyle.line))
            .accessibilityHidden(true)
    }

    private var details: some View {
        HStack(spacing: 7) {
            if current {
                Text(L("当前工程", "Current")).foregroundStyle(StudioStyle.accent)
            }
            if unavailable {
                Label(L("找不到文件或无法访问", "Missing or unavailable"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(StudioStyle.amber)
            } else {
                Text(item.isGame ? L("独立游戏", "Game") : L("演出", "Show"))
                if let last = item.lastOpened {
                    Text("·")
                    Text(last, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .help(last.formatted(.dateTime.locale(StudioLanguage.current.locale)
                            .year().month().day().hour().minute()))
                }
            }
        }.font(.system(size: 11.5)).foregroundStyle(StudioStyle.muted)
    }

    private func open() {
        if unavailable && !current { locate() }
        else { model.openFromWelcome(item.url) }
    }

    private func locate() {
        let panel = NSOpenPanel()
        panel.title = L("重新定位“\(item.title)”", "Locate “\(item.title)”")
        panel.prompt = L("打开", "Open")
        panel.message = L("选择移动或改名后的工程。打开成功后才会更新这条记录。",
                          "Choose the moved or renamed document. Its entry changes only after it opens.")
        panel.allowedContentTypes = item.isGame ? [.stageGame] : [.stageShow]
        panel.treatsFilePackagesAsDirectories = false
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let target = panel.url else { return }
        model.openFromWelcome(target, relocating: item)
    }
}

private struct WelcomeArtwork: View {
    let name: String
    @State private var image: CGImage?
    var body: some View {
        Color.clear.overlay {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }.accessibilityHidden(true).task(id: name) {
            let result = await WelcomePreviewReader.shared.artwork(name)
            if !Task.isCancelled { image = result }
        }
    }
}

struct WelcomePreview {
    var unavailable: Bool
    var art: CGImage?
}

/// 欢迎页只预读封面静图，不打开文稿、不创建工作副本、不解析游戏或启动音视频。
/// 限制磁盘读取和光栅化尺寸。缺少封面、清单太大或校验失败时保留类型图标。
actor WelcomePreviewReader {
    static let shared = WelcomePreviewReader()
    private var builtIn: [String: CGImage] = [:]
    private let cache = NSCache<NSString, CGImage>()

    func artwork(_ name: String) -> CGImage? {
        if let image = builtIn[name] { return image }
        guard let data = try? Data(contentsOf: StudioResources.artwork(name)) else { return nil }
        let image = rasterize(data, width: name == "icon" ? 144 : 900, svg: true)
        builtIn[name] = image
        return image
    }

    private struct Manifest: Decodable {
        struct Act: Decodable { let scenes: [Scene] }
        struct Scene: Decodable { let pages: [Page] }
        struct Page: Decodable { let layers: [Layer] }
        struct Layer: Decodable {
            let kind: String
            let assetID: UUID?
            let hidden: Bool?
        }
        let acts: [Act]
        let assets: [StudioAsset]
        var cover: StudioAsset? {
            for act in acts {
                for scene in act.scenes {
                    guard let page = scene.pages.first else { continue }
                    guard let id = page.layers.first(where: { $0.kind == "image" && $0.hidden != true })?.assetID else { return nil }
                    return assets.first { $0.id == id }
                }
            }
            return nil
        }
    }

    func inspect(_ item: RecentProject) -> WelcomePreview {
        let manifest = item.url.appendingPathComponent("manifest.json", isDirectory: false)
        var result = WelcomePreview(unavailable: true)
        guard !Task.isCancelled, (try? PackageStore.safeComponents(manifest)) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: manifest.path),
              attributes[.type] as? FileAttributeType == .typeRegular else { return result }
        result.unavailable = false
        guard !item.isGame, let data = read(manifest, limit: 2_000_000),
              !Task.isCancelled, let cover = (try? JSONDecoder().decode(Manifest.self, from: data))?.cover else { return result }
        let parts = cover.path.components(separatedBy: "/")
        guard parts.count == 2, parts[0] == "Media", !parts[1].isEmpty, parts[1] != ".", parts[1] != "..",
              !parts[1].contains("\\"), !parts[1].contains("\0") else { return result }
        let url = item.url.appendingPathComponent(cover.path, isDirectory: false)
        guard !Task.isCancelled, (try? PackageStore.safeComponents(url)) != nil,
              let imageData = read(url, limit: 6_000_000),
              SHA256.hash(data: imageData).map({ String(format: "%02x", $0) }).joined() == cover.sha256,
              !Task.isCancelled else { return result }
        if let image = cache.object(forKey: cover.sha256 as NSString) {
            result.art = image
            return result
        }
        guard let image = rasterize(imageData, width: 240, svg: url.pathExtension.lowercased() == "svg") else { return result }
        cache.countLimit = 32
        cache.setObject(image, forKey: cover.sha256 as NSString)
        result.art = image
        return result
    }

    private func read(_ url: URL, limit: Int) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size > 0, info.st_size <= limit,
              let bytes = try? file.read(upToCount: limit + 1), bytes.count == info.st_size else { return nil }
        return bytes
    }

    private func rasterize(_ data: Data, width: Int, svg: Bool) -> CGImage? {
        if !svg {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: width
            ] as CFDictionary)
        }
        guard let image = NSImage(data: data), image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else { return nil }
        let ratio = image.size.height / image.size.width
        let height = Int((Double(width) * min(1, ratio)).rounded())
        let w = Int((Double(width) / max(1, ratio)).rounded())
        guard w > 0, height > 0,
              let context = CGContext(data: nil, width: w, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(x: 0, y: 0, width: w, height: height), from: .zero, operation: .copy, fraction: 1)
        return context.makeImage()
    }
}
