import Foundation

/// 一次扫描既用于检测并发修改，也用于逐项定位素材，避免再次读取大文件。
struct PackageInventory: Equatable {
    var files: [String: String] = [:]
    var directories = Set<String>()

    func checkReplacement(of project: StageProject) throws {
        var expected: Set<String> = ["manifest.json"]
        for asset in project.assets {
            guard files[asset.path] == asset.sha256 else {
                throw StudioError.invalid(L("目标包的素材缺失或损坏，无法替换。请另存为新文件。\n\(asset.name) · \(asset.path)", "The destination contains a missing or damaged asset. Save as a new file.\n\(asset.name) · \(asset.path)"))
            }
            expected.insert(asset.path)
        }
        guard expected == Set(files.keys), directories.isSubset(of: ["Media"]) else {
            throw StudioError.invalid(L("目标包中有清单以外的文件或目录，无法安全替换。请另存为新文件。", "The destination contains files or folders outside the manifest. Save as a new file to keep them intact."))
        }
    }
}

struct PackageRepair: LocalizedError {
    struct Issue {
        let asset: StudioAsset
        let missing: Bool
        var summary: String { "\(missing ? L("缺失", "Missing") : L("校验不符", "Checksum mismatch")) · \(asset.name) · \(asset.path)" }
    }
    let url: URL
    let project: StageProject
    let inventory: PackageInventory
    let issues: [Issue]
    private(set) var matches: [String: URL] = [:]
    var remaining: [Issue] { issues.filter { matches[$0.asset.sha256] == nil } }
    var errorDescription: String? {
        L("工程有 \(issues.count) 项素材需要找回。\n", "Assets to locate in this document: \(issues.count)\n") + issues.map(\.summary).joined(separator: "\n")
    }

    init?(url: URL, project: StageProject, inventory: PackageInventory) {
        let issues = project.assets.compactMap { asset -> Issue? in
            let digest = inventory.files[asset.path]
            return digest == asset.sha256 ? nil : Issue(asset: asset, missing: digest == nil)
        }
        guard !issues.isEmpty else { return nil }
        self.url = url
        self.project = project
        self.inventory = inventory
        self.issues = issues
    }

    /// 不信任文件名、扩展名或所在目录。仅保存候选路径，提交时重读、复制、校验。
    func searching(_ selected: URL, progress: Progress? = nil) throws -> Self {
        let fm = FileManager.default
        guard selected.isFileURL else { throw StudioError.invalid(L("请选择本地文件或文件夹。", "Choose a local file or folder.")) }
        let source = selected.standardizedFileURL
        try PackageStore.safeComponents(source)
        var next = self
        var wanted = Set(remaining.map { $0.asset.sha256 })
        func match(_ file: URL) throws {
            try PackageStore.safeComponents(file)
            let hash = try PackageStore.digest(file, progress: progress)
            if wanted.remove(hash) != nil { next.matches[hash] = file }
        }
        let type = try fm.attributesOfItem(atPath: source.path)[.type] as? FileAttributeType
        if type == .typeDirectory {
            guard let iterator = fm.enumerator(at: source, includingPropertiesForKeys: [.isRegularFileKey]) else {
                throw StudioError.invalid(L("无法读取选定的文件夹。", "Can’t read the selected folder."))
            }
            for case let child as URL in iterator {
                if progress?.isCancelled == true { throw CancellationError() }
                guard (try? child.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                // 一个不可读或不安全的候选项不能阻止其余素材的查找。
                do { try match(child) } catch is CancellationError { throw CancellationError() } catch { continue }
                if wanted.isEmpty { break }
            }
        } else {
            try match(source)
        }
        return next
    }
}
