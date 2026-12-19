import Foundation
import CryptoKit
import Darwin

private struct PackageFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Each store owns an immutable working media pool. Opening another document does
/// not remove prior assets: undo records and imported game copies remain usable.
final class PackageStore {
    private let fm = FileManager.default
    private let root: URL
    private var files: [UUID: URL] = [:]
    private var records: [UUID: StudioAsset] = [:]
    private var savedURL: URL?
    private var savedStamp: PackageInventory?
    private let lock = NSRecursiveLock()

    init() throws {
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("StageStudio-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }
    deinit { try? fm.removeItem(at: root) }

    func url(for assetID: UUID) -> URL? {
        lock.lock(); defer { lock.unlock() }
        return files[assetID]
    }

    func ingest(_ source: URL) throws -> StudioAsset {
        lock.lock(); defer { lock.unlock() }
        let source = source.standardizedFileURL
        try Self.safeComponents(source)
        try Self.regular(source)
        let id = UUID()
        let ext = source.pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let path = "Media/" + id.uuidString + (ext.isEmpty ? "" : "." + ext)
        let local = workingURL(extension: source.pathExtension)
        do {
            try fm.copyItem(at: source, to: local)
            let asset = StudioAsset(id: id, name: source.lastPathComponent, path: path, sha256: try Self.digest(local))
            files[id] = local; records[id] = asset
            return asset
        } catch { try? fm.removeItem(at: local); throw failure(L("导入素材失败", "Couldn’t import the asset"), error) }
    }

    func mergeAssets(from other: PackageStore, assets: [StudioAsset]) throws -> [StudioAsset] {
        // Snapshot the source first; never hold two stores' locks simultaneously.
        let snapshots: [(StudioAsset, URL)] = try assets.map { asset in
            guard let url = other.url(for: asset.id) else { throw PackageFailure(message: L("导入游戏缺少素材：\(asset.name)", "The imported game is missing an asset: \(asset.name)")) }
            return (asset, url)
        }
        lock.lock(); defer { lock.unlock() }
        var result: [StudioAsset] = []
        for (asset, source) in snapshots {
            guard try Self.digest(source) == asset.sha256 else { throw PackageFailure(message: L("导入素材校验失败：\(asset.name)", "Couldn’t verify the imported asset: \(asset.name)")) }
            if records[asset.id] == asset { result.append(asset); continue }
            var copied = try ingest(source)
            copied.name = asset.name
            if files[asset.id] == nil {
                let oldID = copied.id
                copied.id = asset.id
                files[copied.id] = files.removeValue(forKey: oldID)
                records.removeValue(forKey: oldID)
            }
            records[copied.id] = copied
            result.append(copied)
        }
        return result
    }

    func open(_ url: URL, repairing repair: PackageRepair? = nil) throws -> StageProject {
        lock.lock(); defer { lock.unlock() }
        do {
            let url = url.standardizedFileURL
            try packageExtension(url)
            try Self.safeComponents(url)
            let before = try stamp(url)
            let project = try readManifest(url)
            if let repair {
                guard repair.url.path == url.path, before == repair.inventory, project == repair.project else {
                    throw PackageFailure(message: L("找回素材期间原工程已改变，请重新打开。", "The original document changed while locating assets. Reopen it to continue."))
                }
                guard repair.remaining.isEmpty else { throw repair }
            } else if let problem = PackageRepair(url: url, project: project, inventory: before) {
                throw problem
            }
            var pending: [(StudioAsset, URL)] = []
            do {
                for asset in project.assets {
                    let original = url.appendingPathComponent(asset.path)
                    let source = before.files[asset.path] == asset.sha256 ? original : repair?.matches[asset.sha256] ?? original
                    try Self.safeComponents(source); try Self.regular(source)
                    let local = workingURL(extension: original.pathExtension)
                    pending.append((asset, local))
                    try fm.copyItem(at: source, to: local)
                    guard try Self.digest(local) == asset.sha256 else { throw PackageFailure(message: L("素材损坏或校验不符：\(asset.name)", "The asset is damaged or has a different checksum: \(asset.name)")) }
                }
                guard try stamp(url) == before else { throw PackageFailure(message: L("读取期间工程已被其他程序修改，请重新打开。", "Another app changed this document while it was opening. Reopen it to continue.")) }
            } catch {
                for (_, local) in pending { try? fm.removeItem(at: local) }
                throw error
            }
            for (asset, local) in pending { files[asset.id] = local; records[asset.id] = asset }
            // 修复结果仅进入临时工作池；原文件不成为自动保存目标。
            savedURL = repair == nil ? url : nil
            savedStamp = repair == nil ? before : nil
            return project
        } catch let repair as PackageRepair { throw repair }
        catch { throw failure(L("打开工程失败", "Couldn’t open the document"), error) }
    }

    /// Export a copy while retaining the current document's conflict baseline.
    func export(_ project: StageProject, to url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        guard !isCurrentPackage(url.standardizedFileURL) else {
            throw PackageFailure(message: L("导出副本请选择当前工程以外的位置；更新当前工程请使用保存。", "Choose a different location for the exported copy. To update the current document, use Save."))
        }
        let originalURL = savedURL, originalStamp = savedStamp
        defer { savedURL = originalURL; savedStamp = originalStamp }
        try save(project, to: url)
    }

    func save(_ project: StageProject, to url: URL) throws {
        lock.lock(); defer { lock.unlock() }
        do {
            let url = url.standardizedFileURL
            try packageExtension(url)
            try validate(project)
            guard (url.pathExtension.lowercased() == "stagegame") == (project.kind == .game) else { throw PackageFailure(message: L("工程类型与文件扩展名不一致。", "The file extension doesn’t match the document type.")) }
            try Self.safeComponents(url)
            let parent = url.deletingLastPathComponent()
            // Advisory lock serializes saves by this application without creating
            // lock files beside users' documents.
            let fd = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
            guard fd >= 0 else { throw PackageFailure(message: L("无法访问保存目录。", "Can’t access the destination folder.")) }
            defer { Darwin.close(fd) }
            guard flock(fd, LOCK_EX) == 0 else { throw PackageFailure(message: L("无法锁定保存目录。", "Can’t lock the destination folder for saving.")) }
            defer { flock(fd, LOCK_UN) }
            let exists = fm.fileExists(atPath: url.path)
            var prior: PackageInventory?
            if exists {
                let previous = try readManifest(url)
                let inventory = try stamp(url)
                try inventory.checkReplacement(of: previous)
                prior = inventory
            }
            if isCurrentPackage(url), savedStamp != prior {
                throw PackageFailure(message: L("工程已被其他程序修改或删除；请重新打开，或另存为新文件。", "Another app changed or deleted the document. Reopen it or save as a new file."))
            }
            let staging = parent.appendingPathComponent(".StageStudio-" + UUID().uuidString + "." + project.kind.fileExtension)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            var removeStaging = true
            defer { if removeStaging { try? fm.removeItem(at: staging) } }
            try fm.createDirectory(at: staging.appendingPathComponent("Media"), withIntermediateDirectories: false)
            var stored: [String: URL] = [:]
            for asset in project.assets {
                guard let source = files[asset.id], records[asset.id]?.sha256 == asset.sha256 else {
                    throw PackageFailure(message: L("找不到工程素材：\(asset.name)", "Can’t find this document’s asset: \(asset.name)"))
                }
                guard try Self.digest(source) == asset.sha256 else { throw PackageFailure(message: L("工作副本素材已损坏：\(asset.name)", "The working copy contains a damaged asset: \(asset.name)")) }
                let target = staging.appendingPathComponent(asset.path)
                if let same = stored[asset.sha256], (try? fm.linkItem(at: same, to: target)) != nil { continue }
                try fm.copyItem(at: source, to: target)
                try synchronize(target)
                stored[asset.sha256] = target
            }
            let manifest = staging.appendingPathComponent("manifest.json")
            try OpaqueGameJSON.encode(project, formatting: [.prettyPrinted, .sortedKeys]).write(to: manifest)
            try synchronize(manifest)
            try synchronize(staging.appendingPathComponent("Media"))
            try synchronize(staging)
            guard try readManifest(staging) == project else {
                throw PackageFailure(message: L("新工程清单回读不一致，已取消保存。", "The new manifest didn’t match when read back. Save canceled."))
            }
            let verified = try stamp(staging)
            try verified.checkReplacement(of: project)
            try Self.safeComponents(url)
            let current = fm.fileExists(atPath: url.path) ? try stamp(url) : nil
            guard current == prior else { throw PackageFailure(message: L("保存期间目标已改变，原文件未覆盖。", "The destination changed during the save. The original file was preserved.")) }
            let status: Int32
            if exists {
                // Atomic directory exchange: a crash leaves either complete version.
                status = renameatx_np(fd, staging.lastPathComponent, fd, url.lastPathComponent, UInt32(RENAME_SWAP))
            } else {
                status = renameatx_np(fd, staging.lastPathComponent, fd, url.lastPathComponent, UInt32(RENAME_EXCL))
            }
            guard status == 0 else {
                let code = errno
                throw PackageFailure(message: L("无法原子保存工程（错误 \(code)）；原工程保留。",
                                                "Couldn’t save the document atomically (error \(code)). The original was preserved."))
            }
            do { try synchronize(parent) }
            catch {
                // 交换成功后暂存位置已是原版。目录同步失败时保留它供人工恢复。
                removeStaging = false
                let backup = exists ? L("原版保留在 \(staging.path)", "The original is at \(staging.path)") : ""
                throw PackageFailure(message: L("新版本已写入，但无法确认目录同步完成。请检查保存结果。\n", "The new version was written, but the folder sync couldn’t be confirmed. Check the saved file.\n") + backup)
            }
            savedURL = url; savedStamp = verified
        } catch { throw failure(L("保存工程失败", "Couldn’t save the document"), error) }
    }

    private func isCurrentPackage(_ url: URL) -> Bool {
        guard let savedURL else { return false }
        if savedURL.path == url.path { return true }
        // 大小写不敏感的卷和系统路径别名可能指向同一个现有包。
        var a = stat(), b = stat()
        return lstat(savedURL.path, &a) == 0 && lstat(url.path, &b) == 0 &&
            a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }
    private func workingURL(extension ext: String) -> URL {
        let safe = ext.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return root.appendingPathComponent(UUID().uuidString + (safe.isEmpty ? "" : "." + safe))
    }
    private func packageExtension(_ url: URL) throws {
        guard url.isFileURL, ["stageshow", "stagegame"].contains(url.pathExtension.lowercased()) else {
            throw PackageFailure(message: L("请选择 .stageshow 或 .stagegame 工程。", "Choose a .stageshow or .stagegame document."))
        }
    }
    private func validate(_ project: StageProject) throws {
        try project.validateStructure()
        guard project.referencedAssets.isSubset(of: Set(project.assets.map(\.id))) else {
            throw PackageFailure(message: L("清单缺少工程或换曲历史引用的素材记录。", "The manifest is missing assets referenced by the document or its track history."))
        }
        guard project.version == 1 else { throw PackageFailure(message: L("不支持此工程格式版本。", "This document format version isn’t supported.")) }
        var ids = Set<UUID>(); var paths = Set<String>()
        for asset in project.assets {
            let parts = asset.path.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0] == "Media", !parts[1].isEmpty,
                  parts[1] != ".", parts[1] != "..", parts[1].lowercased() != ".ds_store", !asset.path.contains("\\"), !asset.path.contains("\0"),
                  ids.insert(asset.id).inserted, paths.insert(asset.path.lowercased()).inserted,
                  asset.sha256.count == 64, asset.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw PackageFailure(message: L("工程素材编号、相对路径或校验码无效／重复。", "An asset ID, relative path, or checksum is invalid or duplicated."))
            }
        }
    }
    private func readManifest(_ url: URL) throws -> StageProject {
        let manifest = url.appendingPathComponent("manifest.json")
        try Self.safeComponents(manifest); try Self.regular(manifest)
        let project = try OpaqueGameJSON.decode(StageProject.self, from: Data(contentsOf: manifest))
        try validate(project)
        guard (url.pathExtension.lowercased() == "stagegame") == (project.kind == .game) else {
            throw PackageFailure(message: L("工程类型与文件扩展名不一致。", "The file extension doesn’t match the document type."))
        }
        return project
    }
    static func safeComponents(_ url: URL) throws {
        // 仅核验文件类型。读取所有上级目录的扩展属性会在启动时请求与应用资源无关的目录权限。
        guard url.isFileURL else { throw PackageFailure(message: L("工程或素材必须是本地文件。", "Documents and assets must be local files.")) }
        let path = url.standardizedFileURL.path
        let bundle = Bundle.main.bundleURL
        let ownResource = bundle.pathExtension == "app" && path.hasPrefix(bundle.path + "/Contents/Resources/")
        var current = ownResource ? bundle.path : ""
        let tail = path.dropFirst(current.count)
        for component in tail.split(separator: "/") {
            current += "/" + component
            var info = stat()
            guard Darwin.lstat(current, &info) == 0 else {
                if errno == ENOENT { return } // 另存为的目标可能尚未创建。
                throw PackageFailure(message: L("无法核验工程或素材的路径：\(current)", "Can’t verify the document or asset path: \(current)"))
            }
            guard (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFLNK) else { continue }
            if current == "/var" || current == "/tmp" { continue }
            throw PackageFailure(message: L("不允许通过符号链接访问工程或素材：\(current)", "Documents and assets can’t be accessed through symbolic links: \(current)"))
        }
    }
    private static func regular(_ url: URL) throws {
        var info = stat()
        guard Darwin.lstat(url.path, &info) == 0, (info.st_mode & mode_t(S_IFMT)) == mode_t(S_IFREG) else {
            throw PackageFailure(message: L("素材或清单不是普通文件：\(url.lastPathComponent)", "The asset or manifest isn’t a regular file: \(url.lastPathComponent)"))
        }
    }
    static func digest(_ url: URL, progress: Progress? = nil) throws -> String {
        try Self.regular(url)
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw PackageFailure(message: L("无法读取文件：\(url.lastPathComponent)", "Can’t read the file: \(url.lastPathComponent)")) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            if progress?.isCancelled == true { throw CancellationError() }
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
    private func stamp(_ url: URL) throws -> PackageInventory {
        var failure: Error?
        try Self.safeComponents(url)
        guard try fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory,
              let iterator = fm.enumerator(at: url, includingPropertiesForKeys: nil, errorHandler: { _, error in
                  failure = error
                  return false
              }) else {
            throw PackageFailure(message: L("工程包不是可读取的目录。", "The document package isn’t a readable folder."))
        }
        var entries = PackageInventory()
        for case let child as URL in iterator {
            let type = try fm.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
            guard type == .typeDirectory || type == .typeRegular else { throw PackageFailure(message: L("工程包含符号链接或特殊文件。", "The document contains a symbolic link or a special file.")) }
            if child.lastPathComponent == ".DS_Store", type == .typeRegular { continue }
            let relative = child.pathComponents.suffix(iterator.level).joined(separator: "/")
            if type == .typeRegular { entries.files[relative] = try Self.digest(child) }
            else { entries.directories.insert(relative) }
        }
        if let failure { throw failure }
        return entries
    }
    private func synchronize(_ url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw PackageFailure(message: L("无法同步工程到磁盘。", "Can’t sync the document to disk.")) }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw PackageFailure(message: L("同步工程到磁盘失败。", "Couldn’t sync the document to disk.")) }
    }
    private func failure(_ prefix: String, _ error: Error) -> Error {
        if error is PackageFailure { return error }
        return PackageFailure(message: prefix + L("：", ": ") + error.localizedDescription)
    }
}
