import Foundation
import CryptoKit
import Darwin

struct RecoveryCandidate: Identifiable {
    let id: UUID
    let title: String
    let originalURL: URL?
    let date: Date
    let packageURL: URL
    fileprivate let sessionURL: URL
}

private struct RecoveryFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// 恢复副本仅写入应用自己的恢复目录；绝不自动写回用户工程。
/// 每个会话持有独立文件锁。进程退出后锁由系统释放，不用超时猜测存活状态。
final class RecoveryStore {
    private struct Head: Codable {
        let format: Int
        let sessionID: UUID
        let title: String
        let originalURL: URL?
        let date: Date
        let current: String
        let previous: String?
    }
    private struct Request {
        let generation: UInt64
        let project: StageProject
        let assets: PackageStore
        let originalURL: URL?
    }
    private let queue = DispatchQueue(label: "studio.recovery", qos: .utility)
    private let state = NSLock()
    private let sessionURL: URL
    private let sessionID = UUID()
    private let debounceInterval: TimeInterval
    private var generation: UInt64 = 0
    private var processed: UInt64 = 0
    private var pending: Request?
    private var closed = false
    private var activeFD: Int32 = -1
    private var head: Head?
    /// Invoked on the main queue. Recovery failures never turn into document saves.
    var onError: ((String) -> Void)?

    init(root: URL? = nil, debounceInterval: TimeInterval = 0.8) throws {
        self.debounceInterval = max(0, debounceInterval)
        let base = try Self.baseURL(root)
        sessionURL = base.appendingPathComponent(sessionID.uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sessionURL, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let marker = sessionURL.appendingPathComponent("session.json")
        try Self.write(Data(sessionID.uuidString.utf8), to: marker)
        activeFD = Darwin.open(sessionURL.appendingPathComponent("active.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard activeFD >= 0, flock(activeFD, LOCK_EX | LOCK_NB) == 0 else {
            if activeFD >= 0 { Darwin.close(activeFD); activeFD = -1 }
            throw RecoveryFailure(message: L("无法锁定本次编辑的恢复副本。", "Can’t lock the recovery copy for this editing session."))
        }
        do {
            try FileManager.default.createDirectory(at: sessionURL.appendingPathComponent("Assets"), withIntermediateDirectories: false)
        } catch {
            flock(activeFD, LOCK_UN); Darwin.close(activeFD); activeFD = -1
            throw error
        }
    }
    deinit { if activeFD >= 0 { Darwin.close(activeFD) } }

    /// Captures a value snapshot and retains its asset store. Large media copying,
    /// hashing and disk synchronization take place only on the utility queue.
    func schedule(_ project: StageProject, assets: PackageStore, originalURL: URL?) {
        state.lock()
        guard !closed else { state.unlock(); return }
        generation &+= 1
        let request = Request(generation: generation, project: project, assets: assets, originalURL: originalURL)
        pending = request
        state.unlock()
        queue.asyncAfter(deadline: .now() + debounceInterval) { [self] in
            do { try perform(request) } catch { report(error) }
        }
    }

    /// Call only AFTER an explicit save succeeds or the user explicitly discards
    /// changes. Invalidating generations immediately prevents late queued writes.
    func acknowledgeSaved() {
        state.lock()
        guard !closed else { state.unlock(); return }
        generation &+= 1; pending = nil
        let cutoff = generation
        state.unlock()
        queue.async { [self] in
            do {
                // A change scheduled after acknowledgment owns any newer head.
                if processed < cutoff { try removeOwnSnapshots() }
            } catch { report(error) }
        }
    }

    /// Intended for controlled shutdown/tests. Normal editing never calls sync I/O.
    func flush() throws {
        try queue.sync {
            state.lock(); let request = pending; state.unlock()
            if let request { try perform(request) }
        }
    }

    /// keepBackup=false requires an explicit user decision or successful save.
    /// Stops accepting changes before draining, so late callbacks cannot revive it.
    func close(keepBackup: Bool = true) throws {
        state.lock()
        guard !closed else { state.unlock(); return }
        closed = true
        if !keepBackup { generation &+= 1; pending = nil }
        let request = pending
        state.unlock()
        defer {
            if activeFD >= 0 { flock(activeFD, LOCK_UN); Darwin.close(activeFD); activeFD = -1 }
        }
        try queue.sync {
            if keepBackup, let request { try perform(request, allowClosed: true) }
            if !keepBackup { try removeOwnSnapshots() }
        }
    }

    /// Includes only complete validated snapshots from unlocked sessions. Corrupt
    /// or interrupted new snapshots cannot hide the previous committed version.
    static func available(root: URL? = nil) throws -> [RecoveryCandidate] {
        let base = try baseURL(root)
        var result: [RecoveryCandidate] = []
        for directory in try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            guard UUID(uuidString: directory.lastPathComponent) != nil else { continue }
            do {
                try safe(directory)
                guard let fd = try acquireInactive(directory) else { continue }
                defer { flock(fd, LOCK_UN); Darwin.close(fd) }
                let head = try readHead(directory)
                for name in [head.current, head.previous].compactMap({ $0 }) {
                    guard safeSnapshotName(name) else { continue }
                    let url = directory.appendingPathComponent(name)
                    if let project = try? PackageStore().open(url) {
                        result.append(RecoveryCandidate(id: head.sessionID, title: project.title,
                            originalURL: head.originalURL, date: head.date, packageURL: url, sessionURL: directory))
                        break
                    }
                }
            } catch { continue } // leave damaged sessions untouched for inspection
        }
        return result.sorted { $0.date > $1.date }
    }

    /// Explicit discard of ONE selected recovery session; never scans/removes
    /// other sessions, and refuses sessions currently owned by any process.
    static func discard(_ candidate: RecoveryCandidate) throws {
        let directory = candidate.sessionURL
        try safe(directory)
        guard directory.lastPathComponent == candidate.id.uuidString,
              let fd = try acquireInactive(directory) else {
            throw RecoveryFailure(message: L("此恢复副本仍在其他编辑窗口使用，未删除。", "Another window is using this recovery copy. It was kept."))
        }
        defer { flock(fd, LOCK_UN); Darwin.close(fd) }
        let head = try readHead(directory)
        guard head.sessionID == candidate.id else { throw RecoveryFailure(message: L("恢复会话不匹配，未删除。", "The recovery session doesn’t match. The copy was kept.")) }
        try FileManager.default.removeItem(at: directory)
    }

    private func perform(_ request: Request, allowClosed: Bool = false) throws {
        state.lock()
        let valid = (!closed || allowClosed) && request.generation == generation && request.generation > processed
        state.unlock()
        guard valid else { return }
        try request.project.validateStructure()
        // A new immutable snapshot uses hard links to private immutable cache
        // objects. Existing large media are neither recopied nor rehashed per edit.
        let ext = request.project.kind == .game ? "stagegame" : "stageshow"
        let name = UUID().uuidString + "." + ext
        let staging = sessionURL.appendingPathComponent(name)
        let fm = FileManager.default
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        var committed = false
        defer { if !committed { try? fm.removeItem(at: staging) } }
        let media = staging.appendingPathComponent("Media")
        try fm.createDirectory(at: media, withIntermediateDirectories: false)
        var paths = Set<String>()
        for asset in request.project.assets {
            let components = asset.path.split(separator: "/", omittingEmptySubsequences: false)
            guard components.count == 2, components[0] == "Media", !components[1].isEmpty,
                  components[1] != ".", components[1] != "..", !asset.path.contains("\\"), !asset.path.contains("\0"),
                  paths.insert(asset.path.lowercased()).inserted,
                  asset.sha256.count == 64, asset.sha256.allSatisfy({ "0123456789abcdef".contains($0) }) else {
                throw RecoveryFailure(message: L("恢复素材路径或校验码无效。", "The recovery asset path or checksum is invalid."))
            }
            let cached = sessionURL.appendingPathComponent("Assets/" + asset.sha256)
            if !fm.fileExists(atPath: cached.path) {
                guard let source = request.assets.url(for: asset.id) else { throw RecoveryFailure(message: L("恢复副本缺少素材：\(asset.name)", "The recovery copy is missing an asset: \(asset.name)")) }
                try Self.safe(source)
                let partial = sessionURL.appendingPathComponent("Assets/partial-" + UUID().uuidString)
                defer { try? fm.removeItem(at: partial) }
                try fm.copyItem(at: source, to: partial)
                guard try Self.digest(partial) == asset.sha256 else { throw RecoveryFailure(message: L("恢复素材校验失败：\(asset.name)", "Couldn’t verify the recovery asset: \(asset.name)")) }
                try Self.sync(partial)
                try fm.moveItem(at: partial, to: cached)
                try Self.sync(cached.deletingLastPathComponent())
            }
            try Self.safe(cached)
            try fm.linkItem(at: cached, to: staging.appendingPathComponent(asset.path))
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try Self.write(OpaqueGameJSON.encode(request.project), to: staging.appendingPathComponent("manifest.json"))
        try Self.sync(media); try Self.sync(staging)
        // Hold the state lock only for the small final commit, never media I/O.
        state.lock(); defer { state.unlock() }
        guard (!closed || allowClosed), request.generation == generation else { return }
        let next = Head(format: 1, sessionID: sessionID, title: request.project.title,
                        originalURL: request.originalURL, date: Date(), current: name, previous: head?.current)
        try Self.write(encoder.encode(next), to: sessionURL.appendingPathComponent("head.json"))
        try Self.sync(sessionURL)
        let obsolete = head?.previous
        head = next; processed = request.generation; pending = nil; committed = true
        if let obsolete, Self.safeSnapshotName(obsolete) { try? fm.removeItem(at: sessionURL.appendingPathComponent(obsolete)) }
    }

    private func removeOwnSnapshots() throws {
        // Session UUID and held lock establish ownership. Never remove the lock
        // or session marker while the window can schedule another recovery.
        for item in try FileManager.default.contentsOfDirectory(at: sessionURL, includingPropertiesForKeys: nil) {
            if item.lastPathComponent == "head.json" || Self.safeSnapshotName(item.lastPathComponent) {
                try FileManager.default.removeItem(at: item)
            }
        }
        head = nil
        try Self.sync(sessionURL)
    }
    private func report(_ error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onError?(L("自动恢复副本未能更新：\(error.localizedDescription)", "Couldn’t update the automatic recovery copy: \(error.localizedDescription)")) }
    }
    private static func baseURL(_ override: URL?) throws -> URL {
        let url: URL
        if let override { url = override }
        else {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                       appropriateFor: nil, create: true)
            url = StudioProduct.Folder.recovery.url(in: support)
        }
        guard url.isFileURL else { throw RecoveryFailure(message: L("恢复目录必须是本机目录。", "Choose a local recovery folder.")) }
        try safe(url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try safe(url)
        return url
    }
    private static func safe(_ url: URL) throws {
        var current = URL(fileURLWithPath: "/")
        for component in url.pathComponents.dropFirst() {
            current.appendPathComponent(component)
            if let type = try? FileManager.default.attributesOfItem(atPath: current.path)[.type] as? FileAttributeType,
               type == .typeSymbolicLink, current.path != "/var", current.path != "/tmp" {
                throw RecoveryFailure(message: L("恢复路径包含符号链接，操作已停止。", "The recovery path contains a symbolic link. The operation was stopped."))
            }
        }
    }
    private static func acquireInactive(_ directory: URL) throws -> Int32? {
        let marker = directory.appendingPathComponent("session.json")
        try safe(marker)
        guard let id = UUID(uuidString: String(decoding: try Data(contentsOf: marker), as: UTF8.self)),
              id.uuidString == directory.lastPathComponent else { throw RecoveryFailure(message: L("恢复会话标记无效。", "The recovery session marker is invalid.")) }
        let path = directory.appendingPathComponent("active.lock")
        try safe(path)
        let fd = Darwin.open(path.path, O_RDWR | O_NOFOLLOW)
        guard fd >= 0 else { return nil }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(fd); return nil }
        return fd
    }
    private static func readHead(_ directory: URL) throws -> Head {
        let url = directory.appendingPathComponent("head.json")
        try safe(url)
        let head = try JSONDecoder().decode(Head.self, from: Data(contentsOf: url))
        guard head.format == 1, head.sessionID.uuidString == directory.lastPathComponent,
              safeSnapshotName(head.current), head.previous.map(safeSnapshotName) ?? true else {
            throw RecoveryFailure(message: L("恢复索引无效。", "The recovery index is invalid."))
        }
        return head
    }
    private static func safeSnapshotName(_ name: String) -> Bool {
        let url = URL(fileURLWithPath: name)
        return ["stageshow", "stagegame"].contains(url.pathExtension)
            && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
            && name == url.lastPathComponent
    }
    private static func write(_ data: Data, to url: URL) throws {
        try safe(url)
        try data.write(to: url, options: .atomic)
        try sync(url)
        try sync(url.deletingLastPathComponent())
    }
    private static func sync(_ url: URL) throws {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { throw RecoveryFailure(message: L("无法同步恢复副本。", "Can’t sync the recovery copy.")) }
        defer { Darwin.close(fd) }
        guard fsync(fd) == 0 else { throw RecoveryFailure(message: L("恢复副本写入磁盘失败。", "Couldn’t write the recovery copy to disk.")) }
    }
    private static func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url); defer { try? handle.close() }
        var hash = SHA256()
        while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty { hash.update(data: bytes) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
