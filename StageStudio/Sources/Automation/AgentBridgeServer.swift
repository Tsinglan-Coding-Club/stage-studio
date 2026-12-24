import Darwin
import Foundation

/// Local-only AF_UNIX stream bridge for Stage Studio MCP collaboration.
/// Never binds TCP or network ports. Enforces same-UID peer credentials via `getpeereid`.
final class AgentBridgeServer: @unchecked Sendable {
    static let maxMessageBytes = 32 * 1024 * 1024

    static var defaultSocketURL: URL {
        URL(fileURLWithPath: "/tmp/stage-studio-\(getuid())/bridge.sock")
    }

    static var defaultDiscoveryURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(StudioProduct.name, isDirectory: true)
            .appendingPathComponent("Bridge", isDirectory: true)
            .appendingPathComponent("live.json")
    }

    private let lifecycleLock = NSRecursiveLock()
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var wakeReadFD: Int32 = -1
    private var wakeWriteFD: Int32 = -1
    private var running = false
    private var workerThread: Thread?
    private var workerDone: DispatchSemaphore?
    private var socketPath: String?
    private var discoveryURL: URL?
    private var socketIdentity: (dev_t, ino_t)?

    private var currentMode: AgentBridgeMode = .off
    private let version: String
    private let handler: (AgentBridgeRequest) -> AgentBridgeResponse

    init(version: String = AgentBridgeServer.appVersion,
         handler: @escaping (AgentBridgeRequest) -> AgentBridgeResponse) {
        self.version = version
        self.handler = handler
    }

    deinit { stop() }

    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.7"
    }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return running
    }

    var activeSocketPath: String? {
        lock.lock(); defer { lock.unlock() }
        return socketPath
    }

    func start(mode: AgentBridgeMode,
               socketURL: URL = AgentBridgeServer.defaultSocketURL,
               discoveryURL: URL = AgentBridgeServer.defaultDiscoveryURL) throws {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        stop()

        let path = socketURL.path
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw AgentError.invalid("Invalid bridge socket path.")
        }
        var addr = sockaddr_un()
        let utf8 = path.utf8CString
        guard utf8.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw AgentError.invalid("Bridge socket path exceeds macOS sun_path limit (103 bytes).")
        }

        let dir = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Darwin.chmod(dir.path, 0o700)

        // Safe stale cleanup: only remove if prior PID in discovery file is dead.
        var st = stat()
        if lstat(path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFSOCK else {
                throw AgentError.io("Bridge socket path exists and is not a socket.")
            }
            if let existing = Self.readDiscovery(from: discoveryURL),
               existing.socketPath == path,
               kill(existing.pid, 0) == 0 || errno == EPERM {
                throw AgentError.io(L("另一个 Stage Studio 窗口正在监听该桥接地址。",
                                      "Another Stage Studio window is already listening on this bridge socket."))
            }
            unlink(path)
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw AgentError.io("socket() failed: \(Self.errnoString())")
        }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            utf8.withUnsafeBytes { src in raw.copyBytes(from: src) }
        }
        let bound = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let detail = Self.errnoString()
            Darwin.close(fd)
            throw AgentError.io("bind() failed: \(detail)")
        }
        Darwin.chmod(path, 0o600)

        var boundStat = stat()
        let identity: (dev_t, ino_t)? = lstat(path, &boundStat) == 0 ? (boundStat.st_dev, boundStat.st_ino) : nil

        guard Darwin.listen(fd, 8) == 0 else {
            let detail = Self.errnoString()
            Darwin.close(fd)
            Self.unlinkIfOwned(path, identity: identity)
            throw AgentError.io("listen() failed: \(detail)")
        }

        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            let detail = Self.errnoString()
            Darwin.close(fd)
            Self.unlinkIfOwned(path, identity: identity)
            throw AgentError.io("pipe() failed: \(detail)")
        }
        _ = fcntl(pipeFDs[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(pipeFDs[1], F_SETFL, O_NONBLOCK)

        lock.lock()
        listenFD = fd
        wakeReadFD = pipeFDs[0]
        wakeWriteFD = pipeFDs[1]
        socketPath = path
        self.discoveryURL = discoveryURL
        socketIdentity = identity
        currentMode = mode
        running = true
        let done = DispatchSemaphore(value: 0)
        workerDone = done
        lock.unlock()

        do {
            try writeDiscovery(mode: mode, path: path, to: discoveryURL)
        } catch {
            stop()
            throw error
        }

        let thread = Thread { [weak self] in
            self?.acceptLoop(listenFD: fd, wakeReadFD: pipeFDs[0], done: done)
        }
        thread.name = "StageStudio.AgentBridge"
        thread.qualityOfService = .userInitiated
        workerThread = thread
        thread.start()
    }

    func updateMode(_ mode: AgentBridgeMode) {
        lock.lock()
        currentMode = mode
        let path = socketPath
        let disc = discoveryURL
        lock.unlock()
        if let path, let disc, isRunning {
            try? writeDiscovery(mode: mode, path: path, to: disc)
        }
    }

    func stop() {
        lifecycleLock.lock(); defer { lifecycleLock.unlock() }
        lock.lock()
        guard running || listenFD >= 0 else { lock.unlock(); return }
        running = false
        let wake = wakeWriteFD
        let lfd = listenFD
        let rfd = wakeReadFD
        let path = socketPath
        let disc = discoveryURL
        let identity = socketIdentity
        let done = workerDone
        listenFD = -1
        wakeReadFD = -1
        wakeWriteFD = -1
        socketPath = nil
        discoveryURL = nil
        socketIdentity = nil
        workerDone = nil
        workerThread = nil
        lock.unlock()

        if wake >= 0 {
            var byte: UInt8 = 1
            _ = Darwin.write(wake, &byte, 1)
            Darwin.close(wake)
        }
        if lfd >= 0 { Darwin.close(lfd) }
        done?.wait()
        if rfd >= 0 { Darwin.close(rfd) }
        if let path { Self.unlinkIfOwned(path, identity: identity) }
        if let disc, let existing = Self.readDiscovery(from: disc), existing.pid == getpid() {
            try? FileManager.default.removeItem(at: disc)
        }
    }

    private func acceptLoop(listenFD: Int32, wakeReadFD: Int32, done: DispatchSemaphore) {
        defer { done.signal() }
        while true {
            lock.lock()
            let alive = running
            lock.unlock()
            if !alive { break }

            var fds = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0)
            ]
            let ready = poll(&fds, nfds_t(fds.count), 250)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 { continue }
            if (fds[1].revents & Int16(POLLIN)) != 0 { break }
            guard (fds[0].revents & Int16(POLLIN)) != 0 else { continue }

            let clientFD = Darwin.accept(listenFD, nil, nil)
            guard clientFD >= 0 else {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                break
            }
            handleClient(fd: clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // Verify same local user UID.
        var euid: uid_t = 0
        var egid: gid_t = 0
        guard getpeereid(fd, &euid, &egid) == 0, euid == getuid() else {
            return
        }

        // Read single newline-delimited JSON request.
        guard let line = Self.readLine(fd: fd, maxBytes: Self.maxMessageBytes) else { return }
        let response: AgentBridgeResponse
        do {
            let request = try JSONDecoder().decode(AgentBridgeRequest.self, from: line)
            response = handler(request)
        } catch {
            response = AgentBridgeResponse(id: UUID(), ok: false, errorCode: AgentErrorCode.invalidArgument.rawValue,
                                           errorMessage: "Invalid bridge request: \(error.localizedDescription)")
        }
        guard var out = try? JSONEncoder().encode(response) else { return }
        out.append(0x0A)
        Self.writeAll(fd: fd, data: out)
    }

    private func writeDiscovery(mode: AgentBridgeMode, path: String, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let record = AgentBridgeDiscovery(socketPath: path, pid: getpid(), mode: mode, version: version, startedAt: Date())
        let data = try JSONEncoder().encode(record)
        try data.write(to: url, options: .atomic)
        Darwin.chmod(url.path, 0o600)
    }

    static func readDiscovery(from url: URL = defaultDiscoveryURL) -> AgentBridgeDiscovery? {
        guard let data = try? Data(contentsOf: url),
              let info = try? JSONDecoder().decode(AgentBridgeDiscovery.self, from: data) else { return nil }
        return info
    }

    fileprivate static func readLine(fd: Int32, maxBytes: Int) -> Data? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while buffer.count < maxBytes {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR { continue }
                return nil
            }
            if n == 0 { return buffer.isEmpty ? nil : buffer }
            if let nl = chunk[0..<n].firstIndex(of: 0x0A) {
                buffer.append(contentsOf: chunk[0..<nl])
                return buffer
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
        return nil
    }

    fileprivate static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    return
                }
                if n == 0 { return }
                written += n
            }
        }
    }

    private static func unlinkIfOwned(_ path: String, identity: (dev_t, ino_t)?) {
        guard let identity else { return }
        var st = stat()
        if lstat(path, &st) == 0, st.st_dev == identity.0, st.st_ino == identity.1 {
            unlink(path)
        }
    }

    private static func errnoString() -> String {
        String(cString: strerror(errno))
    }
}

/// Client used by `StageStudio --mcp` to forward requests to a running GUI window.
final class AgentBridgeClient {
    let discoveryURL: URL
    let timeoutSeconds: Double

    init(discoveryURL: URL = AgentBridgeServer.defaultDiscoveryURL, timeoutSeconds: Double = 30.0) {
        self.discoveryURL = discoveryURL
        self.timeoutSeconds = timeoutSeconds
    }

    var activeDiscovery: AgentBridgeDiscovery? {
        guard let info = AgentBridgeServer.readDiscovery(from: discoveryURL),
              info.mode != .off else { return nil }
        guard kill(info.pid, 0) == 0 || errno == EPERM else { return nil }
        var st = stat()
        guard lstat(info.socketPath, &st) == 0, (st.st_mode & S_IFMT) == S_IFSOCK else { return nil }
        return info
    }

    func send(_ request: AgentBridgeRequest) throws -> AgentBridgeResponse {
        guard let info = activeDiscovery else {
            throw AgentError.bridge(L("当前没有开启 AI 协作的 Stage Studio 窗口。", "No Stage Studio window has AI collaboration enabled."))
        }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentError.bridge("socket() failed") }
        defer { Darwin.close(fd) }

        var tv = timeval(tv_sec: Int(timeoutSeconds), tv_usec: 0)
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_un()
        let utf8 = info.socketPath.utf8CString
        guard utf8.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw AgentError.bridge("Invalid discovery socket path length.")
        }
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            utf8.withUnsafeBytes { src in raw.copyBytes(from: src) }
        }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            throw AgentError.bridge(L("无法连接到运行中的 Stage Studio 桥接套接字。", "Could not connect to the running Stage Studio bridge socket."))
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        AgentBridgeServer.writeAll(fd: fd, data: payload)

        guard let responseLine = AgentBridgeServer.readLine(fd: fd, maxBytes: AgentBridgeServer.maxMessageBytes) else {
            throw AgentError.bridge(L("桥接连接提前关闭。", "Bridge connection closed before returning a response."))
        }
        return try JSONDecoder().decode(AgentBridgeResponse.self, from: responseLine)
    }
}
