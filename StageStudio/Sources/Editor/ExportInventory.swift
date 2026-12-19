import AppKit

/// 保存面板与实际导出共用 standalone，避免预览清单与最终文件不一致。
struct ExportInventory {
    struct Item {
        let asset: StudioAsset
        let uses: [String]
        let bytes: Int64
    }
    let items: [Item]
    var total: Int64 {
        var digests = Set<String>()
        return items.reduce(0) { sum, row in
            digests.insert(row.asset.sha256).inserted ? sum + row.bytes : sum
        }
    }
    var title: String {
        let length = ByteCountFormatStyle(spellsOutZero: false, locale: StudioLanguage.current.locale).format(total)
        return L("游戏依赖  ·  \(items.count) 份  ·  \(length)", "Game Assets  ·  \(items.count)  ·  \(length)")
    }
    init(model: EditorStore) throws {
        let game = try model.project.standalone(page:model.page)
        let references = AssetReferences(game)
        items = try game.assets.map { asset in
            guard let url = model.assets.url(asset.id), let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize else {
                throw StudioError.invalid(L("无法读取“\(asset.name)”，请先查找原文件。", "Can’t read “\(asset.name)”. Locate the original file first."))
            }
            return Item(asset:asset,uses:references[asset.id].map(\.title),bytes:Int64(size))
        }.sorted { $0.asset.name.localizedStandardCompare($1.asset.name) == .orderedAscending }
    }
    func accessory(nameField: NSTextField? = nil) -> NSView {
        let width = 406.0
        let height = CGFloat(min(5,max(1,items.count)))*24+6
        let list = NSScrollView(frame:.init(x:0,y:0,width:width,height:height))
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        list.drawsBackground = true
        list.backgroundColor = .controlBackgroundColor
        list.borderType = .bezelBorder
        let lines = items.map { item -> String in
            let use = item.uses.joined(separator:L("、", ", "))
            return item.asset.name + (use.isEmpty ? "" : "    ·    " + use)
        }
        let detail = NSTextView(frame:.init(x:0,y:0,width:width-22,height:height-4))
        detail.setAccessibilityLabel(L("随游戏导出的素材与引用", "Game assets and references to export"))
        detail.isEditable = false
        detail.isSelectable = true
        detail.isRichText = false
        detail.drawsBackground = false
        detail.isVerticallyResizable = true
        detail.isHorizontallyResizable = false
        detail.autoresizingMask = [.width]
        detail.textContainer?.widthTracksTextView = true
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = 24; style.lineBreakMode = .byWordWrapping
        detail.textStorage?.setAttributedString(NSAttributedString(string:lines.isEmpty ? L("无需外部媒体", "No external media required") : lines.joined(separator:"\n"),
                      attributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.labelColor,.paragraphStyle:style]))
        list.documentView = detail
        let header = NSTextField(labelWithString:title)
        header.font = .systemFont(ofSize:12,weight:.semibold)
        let footer = NSTextField(wrappingLabelWithString:L("保留游戏、主伴奏、事件与结算设置。页面字幕、备注和剧情跳转留在演出工程。", "Includes the game, backing track, events and outcomes. Captions, notes and slide links stay in the show."))
        footer.font = .systemFont(ofSize:11.5); footer.textColor = .secondaryLabelColor
        let footerHeight = max(35, ceil(footer.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 500)).height ?? 45))
        let top = footerHeight + height + 14
        let container = NSView(frame:.init(x:0,y:0,width:width,height:top+(nameField == nil ? 21:57)))
        footer.frame = .init(x:0,y:1,width:width,height:footerHeight)
        list.frame.origin.y = footerHeight + 7
        header.frame = .init(x:0,y:top,width:width,height:20)
        container.addSubview(header); container.addSubview(list); container.addSubview(footer)
        if let nameField {
            nameField.frame = .init(x:0,y:top+29,width:width,height:24)
            container.addSubview(nameField)
        }
        return container
    }
}
