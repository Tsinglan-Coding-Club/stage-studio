import Foundation

/// 仅以引用关联母版。两项都继承时，页面可以省略这个字段。
struct MasterInheritance: Codable, Equatable {
    var background = true
    var layers = true
    var enabled: Bool { background || layers }
}

struct SlideMaster: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var background = "#122235"
    var layers: [StageLayer] = []

    init(name: String, background: String = "#122235", layers: [StageLayer] = []) {
        self.name = name
        self.background = background
        self.layers = layers
    }

    /// 只取可见的静态画面。显式构造新图层，避免把事件、组关系或媒体控制带到其他页面。
    static func fixedLayer(_ source: StageLayer, at time: Double = 0) -> StageLayer? {
        guard !source.hidden, source.kind == .text || (source.kind == .image && source.assetID != nil) else { return nil }
        var layer = StageLayer(kind: source.kind, name: source.name)
        layer.locked = true
        layer.transform = source.pose(at: time, includeMotion: false)
        if source.kind == .image {
            layer.assetID = source.assetID
            layer.crop = source.crop
        } else {
            layer.text = source.text
            layer.characterFormat = source.characterFormat
            layer.alignment = source.alignment
            layer.textDetails = source.textDetails
            layer.textStyleID = source.textStyleID
        }
        return layer
    }

    init(capturing page: StagePage, at time: Double = 0, only ids: Set<UUID>? = nil) {
        self.init(name: page.name, background: page.background)
        layers = page.layers.compactMap { layer in
            guard ids?.contains(layer.id) ?? true else { return nil }
            return Self.fixedLayer(layer, at: time)
        }
    }

    func copied() -> Self {
        var copy = self
        copy.id = UUID()
        copy.name += L(" 副本", " Copy")
        copy.layers = layers.map { $0.copied() }
        return copy
    }

    var preview: StagePage { StagePage(id: id, name: name, background: background, layers: layers) }
}

/// 全局样式只描述文字的外观，不接管内容、位置、自动高度或动画。
struct ShowTextStyle: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var format = CharacterFormat()
    var alignment = StageAlignment.center
    var anchor = TextAnchor.middle
    var lineHeight = 1.0

    init(name: String, from layer: StageLayer? = nil) {
        self.name = name
        if let layer, layer.kind == .text {
            format = layer.characterFormat
            alignment = layer.alignment
            anchor = layer.textDetails?.anchor ?? .top
            lineHeight = layer.textDetails?.lineHeight ?? 1
        }
    }

    func sameFormat(as other: Self) -> Bool {
        format == other.format && alignment == other.alignment && anchor == other.anchor && lineHeight == other.lineHeight
    }

    func apply(to layer: inout StageLayer, linked: Bool = true) {
        guard layer.kind == .text else { return }
        let before = layer.characterFormat
        let previous = ShowTextStyle(name: "", from: layer)
        layer.textStyleID = linked ? id : nil
        guard !sameFormat(as: previous) else { return }
        layer.characterFormat = format
        layer.alignment = alignment
        var details = layer.textDetails ?? TextDetails()
        details.anchor = anchor
        details.lineHeight = lineHeight
        // 选区格式存储的是完整字形。只继承与原整框一致的属性，保留局部强调。
        details.spans = details.spans.compactMap { original in
            var span = original
            func update<T: Equatable>(_ key: WritableKeyPath<CharacterFormat, T>) {
                if span.format[keyPath: key] == before[keyPath: key] { span.format[keyPath: key] = format[keyPath: key] }
            }
            update(\.fontName)
            update(\.fontSize)
            update(\.color)
            update(\.bold)
            update(\.italic)
            update(\.underline)
            update(\.strikethrough)
            update(\.tracking)
            return span.format == format ? nil : span
        }
        layer.textDetails = details == TextDetails() ? nil : details
        StageTextLayout.fitHeight(&layer)
    }

    func copied() -> Self {
        var copy = self
        copy.id = UUID()
        copy.name += L(" 副本", " Copy")
        return copy
    }
}

struct ShowDesign: Codable, Equatable {
    var masters: [SlideMaster] = []
    var textStyles: [ShowTextStyle] = []
    var assetIDs: Set<UUID> { Set(masters.flatMap { $0.layers.compactMap(\.assetID) }) }
    var isEmpty: Bool { masters.isEmpty && textStyles.isEmpty }
}

extension StageLayer {
    /// 改文案和局部富文本时继续跟随样式。手动改整框格式时保留本次设置并解除关联。
    func afterLocalTextEdit(from original: StageLayer) -> StageLayer {
        guard kind == .text, textStyleID != nil, textStyleID == original.textStyleID,
              !ShowTextStyle(name: "", from: self).sameFormat(as: ShowTextStyle(name: "", from: original)) else {
            return self
        }
        var local = self
        local.textStyleID = nil
        return local
    }
}

extension StageProject {
    var showDesign: ShowDesign {
        get { design ?? ShowDesign() }
        set { design = newValue.isEmpty ? nil : newValue }
    }

    func master(for page: StagePage) -> SlideMaster? {
        guard let id = page.masterID else { return nil }
        return design?.masters.first { $0.id == id }
    }

    /// 从剪贴板插回时，源样式可能已修订或删除。跨文稿时调用者先解除源文稿的引用。
    func reconcileTextStyle(_ layer: inout StageLayer) {
        guard let id = layer.textStyleID else { return }
        guard layer.kind == .text, let style = design?.textStyles.first(where: { $0.id == id }) else {
            layer.textStyleID = nil
            return
        }
        style.apply(to: &layer)
    }

    /// 渲染值没有母版引用，重复解析安全，不写回文稿。固定层不参与普通图层的选择、时间轴和命中测试。
    func resolvedPage(_ page: StagePage) -> StagePage {
        guard let master = master(for: page) else { return page }
        let options = page.masterOptions ?? MasterInheritance()
        var result = page
        result.masterID = nil
        result.masterOptions = nil
        if options.background { result.background = master.background }
        if options.layers {
            result.layers = master.layers.map { original in
                var layer = original
                layer.locked = true
                return layer
            } + page.layers
        }
        return result
    }

    /// 剪贴板离开源文稿时摊平继承关系。原有页面图层 ID 由 StagePage.copied 统一重映射。
    func portablePage(_ page: StagePage) -> StagePage {
        var result = detachedPage(page, keepAppearance: true)
        for i in result.layers.indices { result.layers[i].textStyleID = nil }
        return result
    }

    private func detachedPage(_ page: StagePage, keepAppearance: Bool) -> StagePage {
        var result = keepAppearance ? resolvedPage(page) : page
        result.masterID = nil
        result.masterOptions = nil
        let inherited = result.layers.count - page.layers.count
        for i in 0..<inherited {
            result.layers[i] = result.layers[i].copied()
            result.layers[i].locked = false
        }
        return result
    }

    /// 素材库展示母版中的唯一写入位置，避免同一张底图在每个应用页上重复计数。
    var masterAssetReferences: [(UUID, AssetReference)] {
        var list: [(UUID, AssetReference)] = []
        for master in design?.masters ?? [] {
            for layer in master.layers {
                guard let id = layer.assetID else { continue }
                let reference = AssetReference(id: .init(page: nil, site: .layer(layer.id)),
                    location: L("母版 · ", "Master · ") + master.name, title: layer.name, kind: .image,
                    readOnly: L("在“母版与样式”中替换图片", "Replace this image in Masters & Styles."),
                    keywords: "母版 图片 图形 slide master image shape")
                list.append((id, reference))
            }
        }
        return list
    }

    /// 仅写变更页，避免一次批量操作重复扫描整份演出或改动历史快照。
    private mutating func editDesignPages(_ body: (inout StagePage) -> Void) {
        for a in acts.indices {
            for s in acts[a].scenes.indices {
                for p in acts[a].scenes[s].pages.indices {
                    body(&acts[a].scenes[s].pages[p])
                }
            }
        }
    }

    @discardableResult
    mutating func applyMaster(_ id: UUID, to pages: Set<UUID>, inheriting options: MasterInheritance = .init()) -> Int {
        guard options.enabled, design?.masters.contains(where: { $0.id == id }) == true else { return 0 }
        var changes = 0
        editDesignPages { page in
            guard pages.contains(page.id), page.masterID != id || (page.masterOptions ?? .init()) != options else { return }
            page.masterID = id
            page.masterOptions = options == MasterInheritance() ? nil : options
            changes += 1
        }
        return changes
    }

    @discardableResult
    mutating func detachMasters(from pages: Set<UUID>, keepAppearance: Bool) -> Int {
        let source = self
        var changes = 0
        editDesignPages { page in
            guard pages.contains(page.id), page.masterID != nil else { return }
            page = source.detachedPage(page, keepAppearance: keepAppearance)
            changes += 1
        }
        return changes
    }

    mutating func deleteMaster(_ id: UUID, keepAppearance: Bool) {
        guard design?.masters.contains(where: { $0.id == id }) == true else { return }
        let targets = Set(pages.filter { $0.masterID == id }.map(\.id))
        detachMasters(from: targets, keepAppearance: keepAppearance)
        showDesign.masters.removeAll { $0.id == id }
    }

    /// 可选择的目标只含页面中的未锁定文字。已绑定对象后续继续跟随全局样式，包括锁定层和母版。
    @discardableResult
    mutating func bindTextStyle(_ id: UUID?, to layers: Set<UUID>) -> Int {
        let style = design?.textStyles.first { $0.id == id }
        guard id == nil || style != nil else { return 0 }
        var changes = 0
        editDesignPages { page in
            for i in page.layers.indices where layers.contains(page.layers[i].id) {
                let before = page.layers[i]
                guard before.kind == .text, !before.locked else { continue }
                if let style { style.apply(to: &page.layers[i]) }
                else { page.layers[i].textStyleID = nil }
                if before != page.layers[i] { changes += 1 }
            }
        }
        return changes
    }

    private mutating func editLinkedText(_ id: UUID, _ body: (inout StageLayer) -> Void) {
        editDesignPages { page in
            for i in page.layers.indices where page.layers[i].textStyleID == id {
                body(&page.layers[i])
            }
        }
        guard var design else { return }
        for m in design.masters.indices {
            for i in design.masters[m].layers.indices where design.masters[m].layers[i].textStyleID == id {
                body(&design.masters[m].layers[i])
            }
        }
        self.design = design
    }

    mutating func updateTextStyle(_ style: ShowTextStyle) {
        guard let i = design?.textStyles.firstIndex(where: { $0.id == style.id }) else { return }
        let previous = showDesign.textStyles[i]
        design?.textStyles[i] = style
        if !previous.sameFormat(as: style) {
            editLinkedText(style.id) { style.apply(to: &$0) }
        }
    }

    mutating func deleteTextStyle(_ id: UUID) {
        guard design?.textStyles.contains(where: { $0.id == id }) == true else { return }
        editLinkedText(id) { $0.textStyleID = nil }
        showDesign.textStyles.removeAll { $0.id == id }
    }

    /// 在常规工程校验的同一个编号空间内检查母版、固定层和文字样式。
    func validateDesign(reserving reserve: (UUID) throws -> Void) throws {
        let catalog = showDesign
        let masters = Set(catalog.masters.map(\.id))
        let styles = Set(catalog.textStyles.map(\.id))
        let imageIDs = catalog.assetIDs
        let images = Set(assets.lazy.filter { imageIDs.contains($0.id) && ($0.resourceKind == .image || $0.resourceKind == nil) }.map(\.id))
        func color(_ string: String) -> Bool {
            let text = string.hasPrefix("#") ? string.dropFirst() : string[...]
            return (text.count == 6 || text.count == 8) && text.utf8.allSatisfy {
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }
        }
        func validName(_ name: String) -> Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        func checkLink(_ layer: StageLayer) throws {
            guard let id = layer.textStyleID else { return }
            guard layer.kind == .text, styles.contains(id) else {
                throw StudioError.invalid(L("“\(layer.name)”的文字样式引用无效。", "Invalid text style link on “\(layer.name)”."))
            }
        }
        for style in catalog.textStyles {
            try reserve(style.id)
            guard validName(style.name), style.format.valid, color(style.format.color), (0.5...5).contains(style.lineHeight) else {
                throw StudioError.invalid(L("请检查文字样式“\(style.name)”的名称、颜色和排版。", "Check the name, color and formatting of text style “\(style.name)”."))
            }
        }
        for master in catalog.masters {
            try reserve(master.id)
            guard validName(master.name), color(master.background) else {
                throw StudioError.invalid(L("请检查母版“\(master.name)”的名称和背景。", "Check the name and background of master “\(master.name)”."))
            }
            for layer in master.layers {
                try reserve(layer.id)
                try checkLink(layer)
                let image = layer.kind == .image && layer.assetID.map(images.contains) == true
                let text = layer.kind == .text && layer.assetID == nil && layer.characterFormat.valid &&
                    color(layer.color) && (layer.textDetails?.valid(for: layer.text) ?? true)
                guard image || text, layer.transform.valid, layer.crop.valid, layer.keyframes.isEmpty,
                      layer.animationTrigger == nil, layer.beatMotion == nil, layer.mix == nil,
                      layer.magicOriginID == nil, layer.magicKey == nil,
                      layer.entrance == .none, layer.exit == .none, layer.start == 0, layer.duration == 0 else {
                    throw StudioError.invalid(L("母版“\(master.name)”中的“\(layer.name)”须为有效的静态文字或图片。", "“\(layer.name)” in “\(master.name)” must be valid static text or an image."))
                }
            }
        }
        for page in pages {
            if let id = page.masterID {
                guard masters.contains(id), page.masterOptions?.enabled ?? true else {
                    throw StudioError.invalid(L("“\(page.name)”的母版引用无效。", "Invalid master link on “\(page.name)”."))
                }
            } else if page.masterOptions != nil {
                throw StudioError.invalid(L("“\(page.name)”缺少母版。", "“\(page.name)” has no master."))
            }
            for layer in page.layers { try checkLink(layer) }
        }
    }
}
