import Darwin
import Foundation

/// 版本名仅用于显示。磁盘上的目录名和包名只由程序生成。
struct ProjectVersion: Codable, Identifiable, Equatable {
    fileprivate let format: Int
    let id: UUID
    let projectID: UUID
    let kind: ProjectKind
    let projectTitle: String?
    fileprivate(set) var name: String
    let created: Date
    let pageCount: Int
    let byteCount: Int64
    let isSafetyCopy: Bool
    fileprivate let manifestHash: String
}

struct ProjectVersionCatalog {
    var versions: [ProjectVersion] = []
    var unreadable = 0

    fileprivate mutating func sortByDate() {
        versions.sort { $0.created == $1.created ? $0.id.uuidString < $1.id.uuidString : $0.created > $1.created }
    }
}

/// 打开与校验只使用新的工作池，不能改变编辑器上次正常保存的路径或冲突检查基准。
struct ProjectVersionContents {
    let project: StageProject
    let store: PackageStore
}

struct PreparedVersionRestore {
    let current: StageProject
    let currentStore: PackageStore
    let replacement: StageProject
    let safetyCopy: ProjectVersion
    let version: ProjectVersion
}

/// 以当前草稿为起点，列出恢复到所选版本后的变化。
struct ProjectVersionChanges {
    let added: [StagePage]
    let removed: [StagePage]
    let edited: [StagePage]
    let reordered: Bool
    let changedSettings: Bool
    let addedAssets: Int
    let removedAssets: Int
    let editedAssets: Int

    init(current: StageProject, version: StageProject) {
        let before = current.pages, after = version.pages
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        let new = Dictionary(uniqueKeysWithValues: after.map { ($0.id, $0) })
        added = after.filter { old[$0.id] == nil }
        removed = before.filter { new[$0.id] == nil }
        edited = after.filter { old[$0.id] != nil && old[$0.id] != $0 }
        // 只比较共有页的相对次序与所在场景，避免插一页后把所有后续页算作移动。
        func layout(_ project: StageProject, retaining other: [UUID: StagePage]) -> [[UUID]] {
            project.acts.flatMap { act in
                act.scenes.map { scene in [act.id, scene.id] + scene.pages.compactMap { other[$0.id] == nil ? nil : $0.id } }
            }
        }
        reordered = layout(current, retaining: new) != layout(version, retaining: old)
        let assets = Dictionary(uniqueKeysWithValues: current.assets.map { ($0.id, $0) })
        let ids = Set(version.assets.map(\.id))
        addedAssets = version.assets.filter { assets[$0.id] == nil }.count
        removedAssets = current.assets.filter { !ids.contains($0.id) }.count
        editedAssets = version.assets.filter { assets[$0.id] != nil && assets[$0.id] != $0 }.count
        func settings(_ project: StageProject) -> StageProject {
            var value = project
            value.assets = []
            for a in value.acts.indices {
                for s in value.acts[a].scenes.indices { value.acts[a].scenes[s].pages = [] }
            }
            return value
        }
        let assetsReordered = addedAssets == 0 && removedAssets == 0 && current.assets.map(\.id) != version.assets.map(\.id)
        changedSettings = assetsReordered || settings(current) != settings(version)
    }
}

/// 存点与自动恢复分离。每个目录包含索引和一个独立原生文稿包，只有完整写入后才发布。
struct ProjectVersions {
    let projectID: UUID
    let kind: ProjectKind
    let directory: URL
    private let root: URL
    private let fm = FileManager.default

    init(for project: StageProject, root override: URL? = nil) throws {
        let base: URL
        if let override { base = override }
        else {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: false)
            base = StudioProduct.Folder.versions.url(in: support)
        }
        try self.init(id: project.id, kind: project.kind, root: base)
    }

    private init(id: UUID, kind: ProjectKind, root base: URL) throws {
        projectID = id
        self.kind = kind
        root = base.standardizedFileURL
        directory = root.appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent(kind.rawValue, isDirectory: true)
        try PackageStore.safeComponents(directory)
    }

    static func checkedName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 100, trimmed.utf8.count <= 1_024,
              trimmed.rangeOfCharacter(from: .newlines) == nil,
              !trimmed.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) else {
            throw StudioError.invalid(L("请输入 1 至 100 个字符的单行版本名。", "Enter a single-line version name of 1 to 100 characters."))
        }
        return trimmed
    }

    private func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
    private var packageName: String { "Document." + kind.fileExtension }
    func packageURL(for version: ProjectVersion) -> URL { folder(version.id).appendingPathComponent(packageName) }

    private var stale: StudioError {
        .invalid(L("此版本已变更或不属于当前文稿。请刷新后重试。", "This version changed or belongs to another document. Refresh and try again."))
    }

    private func record(_ id: UUID) throws -> ProjectVersion {
        let path = folder(id).appendingPathComponent("version.json")
        try PackageStore.safeComponents(path)
        let info = try fm.attributesOfItem(atPath: path.path)
        guard info[.type] as? FileAttributeType == .typeRegular,
              let size = info[.size] as? NSNumber, (1...32_768).contains(size.intValue) else { throw stale }
        let item = try JSONDecoder().decode(ProjectVersion.self, from: Data(contentsOf: path))
        guard item.format == 1, item.id == id, item.projectID == projectID, item.kind == kind,
              item.created.timeIntervalSince1970.isFinite, item.byteCount > 0,
              (1...10_000).contains(item.pageCount), item.manifestHash.count == 64,
              try Self.checkedName(item.name) == item.name else { throw stale }
        return item
    }

    private func check(_ version: ProjectVersion) throws {
        guard version.projectID == projectID, version.kind == kind, try record(version.id) == version else { throw stale }
    }

    func catalog() throws -> ProjectVersionCatalog {
        try PackageStore.safeComponents(directory)
        var result = ProjectVersionCatalog()
        guard fm.fileExists(atPath: directory.path) else { return result }
        for child in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            guard let id = UUID(uuidString: child.lastPathComponent), id.uuidString == child.lastPathComponent else { continue }
            do { result.versions.append(try record(id)) }
            catch { result.unreadable += 1 } // 损坏的单项不能遮蔽其余可用版本，也不自行清理。
        }
        result.sortByDate()
        return result
    }

    /// 即使未命名文稿已经关闭，仍能从其他文稿查到其版本。跨文稿只提供读取与另存副本。
    func otherDocuments() throws -> ProjectVersionCatalog {
        try PackageStore.safeComponents(root)
        var result = ProjectVersionCatalog()
        guard fm.fileExists(atPath: root.path) else { return result }
        var seen = Set<UUID>()
        for child in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) {
            guard let id = UUID(uuidString: child.lastPathComponent), id.uuidString == child.lastPathComponent else { continue }
            for type in [ProjectKind.show, .game] where id != projectID || type != kind {
                do {
                    let records = try Self(id: id, kind: type, root: root).catalog()
                    result.unreadable += records.unreadable
                    for version in records.versions {
                        if seen.insert(version.id).inserted { result.versions.append(version) }
                        else { result.unreadable += 1 }
                    }
                } catch { result.unreadable += 1 }
            }
        }
        result.sortByDate()
        return result
    }

    @discardableResult
    func create(_ project: StageProject, assets: PackageStore, named name: String,
                isSafetyCopy: Bool = false, now: Date = Date()) throws -> ProjectVersion {
        guard project.id == projectID, project.kind == kind else { throw stale }
        let name = try Self.checkedName(name)
        try PackageStore.safeComponents(directory)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try PackageStore.safeComponents(directory)
        let id = UUID()
        let staging = directory.appendingPathComponent("." + id.uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var committed = false
        defer { if !committed { try? fm.removeItem(at: staging) } }
        let package = staging.appendingPathComponent(packageName)
        // export 已核对清单回读、所有素材校验码，且不会改动编辑器工作池的保存基准。
        try assets.export(project, to: package)
        var bytes: Int64 = 0
        for path in ["manifest.json"] + project.assets.map(\.path) {
            let info = try fm.attributesOfItem(atPath: package.appendingPathComponent(path).path)
            guard let size = info[.size] as? NSNumber else { throw stale }
            bytes += size.int64Value
        }
        let title = String(project.title.unicodeScalars.prefix(256))
        let item = ProjectVersion(format: 1, id: id, projectID: projectID, kind: kind, projectTitle: title,
                                  name: name, created: now,
                                  pageCount: project.pages.count, byteCount: bytes, isSafetyCopy: isSafetyCopy,
                                  manifestHash: try PackageStore.digest(package.appendingPathComponent("manifest.json")))
        try write(item, in: staging)
        try fm.moveItem(at: staging, to: folder(id))
        committed = true
        try sync(directory)
        return item
    }

    private func write(_ item: ProjectVersion, in folder: URL) throws {
        let path = folder.appendingPathComponent("version.json")
        try PackageStore.safeComponents(path)
        try JSONEncoder().encode(item).write(to: path, options: .atomic)
        try sync(path)
        try sync(folder)
    }

    private func sync(_ url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw StudioError.invalid(L("无法访问版本目录。", "Can’t access the version folder.")) }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else {
            throw StudioError.invalid(L("无法确认版本已写入磁盘，请刷新后检查。", "Couldn’t confirm the version was written to disk. Refresh to check it."))
        }
    }

    func rename(_ version: ProjectVersion, to name: String) throws -> ProjectVersion {
        var updated = version
        updated.name = try Self.checkedName(name)
        try check(version)
        try write(updated, in: folder(version.id))
        return updated
    }

    func open(_ version: ProjectVersion, fromOtherDocument: Bool = false) throws -> ProjectVersionContents {
        if fromOtherDocument {
            guard version.projectID != projectID || version.kind != kind else { throw stale }
            return try Self(id: version.projectID, kind: version.kind, root: root).open(version)
        }
        try check(version)
        let package = packageURL(for: version)
        let manifest = package.appendingPathComponent("manifest.json")
        try PackageStore.safeComponents(manifest)
        guard try PackageStore.digest(manifest) == version.manifestHash else {
            throw StudioError.invalid(L("这个版本的文稿清单已改变，无法安全恢复。", "The version’s manifest has changed. It can’t be restored safely."))
        }
        let store = try PackageStore()
        let project = try store.open(package)
        guard project.id == projectID, project.kind == kind, project.pages.count == version.pageCount,
              try PackageStore.digest(manifest) == version.manifestHash else { throw stale }
        try check(version)
        return ProjectVersionContents(project: project, store: store)
    }

    /// 另存的副本使用新的工程编号，编辑或保存副本不会向原文稿的版本库添加存点。
    func export(_ version: ProjectVersion, to destination: URL, protecting original: URL?,
                fromOtherDocument: Bool = false) throws {
        try PackageStore.safeComponents(destination)
        let target = destination.standardizedFileURL
        guard !overlaps(target, root), original.map({ !overlaps(target, $0) }) ?? true else {
            throw StudioError.invalid(L("请选择当前文稿和版本库以外的位置。", "Choose a location outside the current document and the version library."))
        }
        if fm.fileExists(atPath: target.path) {
            let existing = try PackageStore().open(target)
            guard existing.id != version.projectID, existing.id != projectID else {
                throw StudioError.invalid(L("此位置已有同一工程的文稿。请为副本选择新名称。",
                                            "A document from this project already exists here. Choose a new name for the copy."))
            }
        }
        let loaded = try open(version, fromOtherDocument: fromOtherDocument)
        var copy = loaded.project
        copy.id = UUID()
        try loaded.store.export(copy, to: target)
    }

    private func overlaps(_ lhs: URL, _ rhs: URL) -> Bool {
        let a = lhs.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        let b = rhs.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        return a.starts(with: b) || b.starts(with: a)
    }

    /// 只有索引与当前选项匹配时才移动整项目录。废纸篓不可用时保留原件，绝不回退为永久删除。
    func trash(_ version: ProjectVersion, protecting original: URL?,
               move: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        try check(version)
        let path = folder(version.id)
        guard original.map({ !overlaps(path, $0) }) ?? true else {
            throw StudioError.invalid(L("当前正在编辑此版本包，无法移至废纸篓。", "The open document is inside this version. It can’t be moved to the Trash."))
        }
        let children = try fm.contentsOfDirectory(atPath: path.path)
        guard Set(children).isSubset(of: ["version.json", packageName, ".DS_Store"]) else {
            throw StudioError.invalid(L("版本目录中还有其他文件，已保留整个目录。", "This version folder contains other files. The folder has been kept."))
        }
        try move(path)
    }

    /// 所有可失败的素材操作在修改编辑器状态之前完成。新素材只追加到工作池，撤销仍能读取原有字节。
    func prepareRestore(_ version: ProjectVersion, current: StageProject, assets: PackageStore) throws -> PreparedVersionRestore {
        guard current.id == projectID, current.kind == kind else { throw stale }
        let loaded = try open(version)
        var missing: [StudioAsset] = []
        for asset in loaded.project.assets {
            guard let existing = assets.url(for: asset.id) else { missing.append(asset); continue }
            guard try PackageStore.digest(existing) == asset.sha256 else {
                throw StudioError.invalid(L("“\(asset.name)”与工作副本的同编号素材冲突。请另存此版本为副本。",
                                            "“\(asset.name)” conflicts with a working asset with the same ID. Save this version as a copy instead."))
            }
        }
        let target = String(version.name.prefix(60).unicodeScalars.prefix(90))
        let safety = try create(current, assets: assets, named: L("恢复“\(target)”前的草稿", "Before Restoring “\(target)”"),
                                isSafetyCopy: true)
        let merged = try assets.mergeAssets(from: loaded.store, assets: missing)
        guard merged.map(\.id) == missing.map(\.id) else { throw stale }
        return PreparedVersionRestore(current: current, currentStore: assets, replacement: loaded.project,
                                      safetyCopy: safety, version: version)
    }
}
