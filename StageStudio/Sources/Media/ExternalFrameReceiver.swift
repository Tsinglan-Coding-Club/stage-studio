import CoreGraphics
import Darwin
import Foundation

/// 外部可视化帧源的实时连接状态。
enum ExternalFrameStatus: Equatable, Sendable {
    case stopped
    case listening
    case connected
    case receiving
    case fallback
    case failed(String)

    var title: String {
        switch self {
        case .stopped: return L("未启动", "Stopped")
        case .listening: return L("等待连接", "Listening")
        case .connected: return L("已连接", "Connected")
        case .receiving: return L("接收中", "Receiving")
        case .fallback: return L("超时回退", "Fallback")
        case .failed(let reason): return L("错误：\(reason)", "Error: \(reason)")
        }
    }
}

enum ExternalFrameReceiverError: LocalizedError, Equatable {
    case invalidPath(String)
    case existingNonSocket(String)
    case socketFailed(String)
    case bindFailed(String)
    case listenFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath(let path):
            return L("无效的本地套接字路径：\(path)", "Invalid local socket path: \(path)")
        case .existingNonSocket(let path):
            return L("目标路径已存在且不是套接字文件：\(path)", "Path exists and is not a socket file: \(path)")
        case .socketFailed(let detail):
            return L("创建本地套接字失败：\(detail)", "Failed to create local socket: \(detail)")
        case .bindFailed(let detail):
            return L("绑定本地套接字失败：\(detail)", "Failed to bind local socket: \(detail)")
        case .listenFailed(let detail):
            return L("监听本地套接字失败：\(detail)", "Failed to listen on local socket: \(detail)")
        }
    }
}

/// 本地 Unix 域套接字（`AF_UNIX` / `SOCK_STREAM`）外部帧接收器。
/// 仅限本机进程间通信，绝不监听 TCP 或任何网络端口。
///
/// 帧协议（小端序 16 字节帧头 + BGRA 像素负载）：
/// - `magic`: UInt32 = `0x56495331` (`"VIS1"`)
/// - `width`: UInt32 (`1...3840`)
/// - `height`: UInt32 (`1...2160`)
/// - `byteLength`: UInt32（必须等于 `width * height * 4`）
/// - `payload`: `byteLength` 字节预乘 BGRA8888 像素数据
final class ExternalFrameReceiver: @unchecked Sendable {
    static let frameMagic: UInt32 = 0x56495331 // "VIS1"
    static let headerSize = 16
    static let maxWidth = 3840
    static let maxHeight = 2160
    static let maxFrameBytes = maxWidth * maxHeight * 4

    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var activeClientFD: Int32 = -1
    private var wakeReadFD: Int32 = -1
    private var wakeWriteFD: Int32 = -1
    private var activeSocketPath: String?
    private var ownsSocketFile = false
    private var socketIdentity: (dev_t, ino_t)?
    private let lifecycleLock = NSRecursiveLock()
    private var running = false
    private var workerThread: Thread?
    private var workerDone: DispatchSemaphore?

    private var latestImage: CGImage?
    private var lastFrameTime: TimeInterval = 0
    private var hasReceivedAnyFrame = false
    private var connectedClients = 0
    private var totalFrames: UInt64 = 0
    private var currentFailure: String?
    private var currentFrameSize: CGSize?

    var socketPath: String {
        lock.lock()
        defer { lock.unlock() }
        return activeSocketPath ?? ""
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return running
    }

    var frameCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return totalFrames
    }

    var lastFrameSize: CGSize? {
        lock.lock()
        defer { lock.unlock() }
        return currentFrameSize
    }

    deinit {
        stop()
    }

    /// 启动本地 Unix 域套接字监听。如正在监听其他路径，会先安全停止并清理旧套接字文件。
    func start(socketPath rawPath: String) throws {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        stop()

        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw ExternalFrameReceiverError.invalidPath(rawPath)
        }
        var addr = sockaddr_un()
        let utf8 = path.utf8CString
        guard utf8.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
            throw ExternalFrameReceiverError.invalidPath(path)
        }

        // Never unlink an existing endpoint: it may belong to another live process.
        var st = stat()
        if lstat(path, &st) == 0 {
            if (st.st_mode & S_IFMT) != S_IFSOCK {
                throw ExternalFrameReceiverError.existingNonSocket(path)
            }
            throw ExternalFrameReceiverError.bindFailed(L("套接字路径已被占用", "Socket path is already occupied"))
        }

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw ExternalFrameReceiverError.socketFailed(Self.errnoString())
        }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            utf8.withUnsafeBytes { src in
                raw.copyBytes(from: src)
            }
        }

        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let reason = Self.errnoString()
            Darwin.close(fd)
            throw ExternalFrameReceiverError.bindFailed(reason)
        }

        var boundStat = stat()
        let identity: (dev_t, ino_t)? = lstat(path, &boundStat) == 0 ? (boundStat.st_dev, boundStat.st_ino) : nil

        // 仅允许当前用户连接此本机套接字。
        Darwin.chmod(path, 0o600)

        guard Darwin.listen(fd, 4) == 0 else {
            let reason = Self.errnoString()
            Darwin.close(fd)
            Self.removeOwnedPath(path, identity: identity)
            throw ExternalFrameReceiverError.listenFailed(reason)
        }

        var pipeFDs: [Int32] = [-1, -1]
        guard Darwin.pipe(&pipeFDs) == 0 else {
            let reason = Self.errnoString()
            Darwin.close(fd)
            Self.removeOwnedPath(path, identity: identity)
            throw ExternalFrameReceiverError.socketFailed(reason)
        }
        // 将唤醒管道设为非阻塞，避免多次写入阻塞 stop()。
        _ = fcntl(pipeFDs[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(pipeFDs[1], F_SETFL, O_NONBLOCK)

        lock.lock()
        listenFD = fd
        wakeReadFD = pipeFDs[0]
        wakeWriteFD = pipeFDs[1]
        activeSocketPath = path
        ownsSocketFile = true
        socketIdentity = identity
        running = true
        currentFailure = nil
        latestImage = nil
        lastFrameTime = 0
        hasReceivedAnyFrame = false
        connectedClients = 0
        currentFrameSize = nil
        totalFrames = 0
        lock.unlock()

        let done = DispatchSemaphore(value: 0)
        let thread = Thread { [weak self] in
            defer { done.signal() }
            self?.acceptLoop(listenFD: fd, wakeFD: pipeFDs[0])
        }
        thread.name = "StageStudio.ExternalFrameReceiver"
        thread.qualityOfService = .userInteractive
        lock.lock()
        workerThread = thread
        workerDone = done
        lock.unlock()
        thread.start()
    }

    /// 停止监听、关闭所有连接并清理本实例创建的套接字文件。
    func stop() {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lock.lock()
        let wasRunning = running
        running = false
        let lfd = listenFD
        listenFD = -1
        let cfd = activeClientFD
        activeClientFD = -1
        let wWrite = wakeWriteFD
        wakeWriteFD = -1
        let wRead = wakeReadFD
        wakeReadFD = -1
        let pathToRemove = ownsSocketFile ? activeSocketPath : nil
        let identity = socketIdentity
        socketIdentity = nil
        ownsSocketFile = false
        latestImage = nil
        hasReceivedAnyFrame = false
        currentFrameSize = nil
        activeSocketPath = nil
        connectedClients = 0
        let thread = workerThread
        workerThread = nil
        let done = workerDone
        workerDone = nil
        lock.unlock()

        if wWrite >= 0 {
            var byte: UInt8 = 1
            _ = Darwin.write(wWrite, &byte, 1)
            Darwin.close(wWrite)
        }
        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
        }
        if lfd >= 0 {
            Darwin.close(lfd)
        }
        if let path = pathToRemove {
            Self.removeOwnedPath(path, identity: identity)
        }

        // 确保后台线程不再引用 wakeReadFD 后再关闭该描述符。
        if wasRunning, let done, thread != Thread.current {
            _ = done.wait(timeout: .now() + 2.0)
        }
        if wRead >= 0 {
            Darwin.close(wRead)
        }
    }

    private static func removeOwnedPath(_ path: String, identity: (dev_t, ino_t)?) {
        guard let identity else { return }
        var current = stat()
        if lstat(path, &current) == 0, current.st_dev == identity.0,
           current.st_ino == identity.1, (current.st_mode & S_IFMT) == S_IFSOCK {
            Darwin.unlink(path)
        }
    }

    /// 清空当前缓存的外部帧。
    func clearFrame() {
        lock.lock()
        latestImage = nil
        lastFrameTime = 0
        currentFrameSize = nil
        lock.unlock()
    }

    /// 获取最新一帧 `CGImage`；若超出 `idleTimeout`（秒）未收到新帧则返回 `nil` 以触发回退。
    func latestFrame(idleTimeout: TimeInterval = 2.0) -> CGImage? {
        let now = ProcessInfo.processInfo.systemUptime
        let timeout = idleTimeout.isFinite ? max(0.05, idleTimeout) : 2.0
        lock.lock()
        defer { lock.unlock() }
        guard let image = latestImage, now - lastFrameTime <= timeout else {
            return nil
        }
        return image
    }

    /// 返回当前连接/接收/回退状态。
    func status(idleTimeout: TimeInterval = 2.0) -> ExternalFrameStatus {
        let now = ProcessInfo.processInfo.systemUptime
        let timeout = idleTimeout.isFinite ? max(0.05, idleTimeout) : 2.0
        lock.lock()
        defer { lock.unlock() }
        if let failure = currentFailure {
            return .failed(failure)
        }
        guard running else {
            return .stopped
        }
        if latestImage != nil && (now - lastFrameTime) <= timeout {
            return .receiving
        }
        if hasReceivedAnyFrame {
            return .fallback
        }
        if connectedClients > 0 {
            return .connected
        }
        return .listening
    }

    /// 供测试与外部发送端复用的帧封包辅助函数。
    static func encodeFrame(width: Int, height: Int, bgraData: Data) -> Data? {
        guard (1...maxWidth).contains(width), (1...maxHeight).contains(height) else { return nil }
        let expectedBytes = width * height * 4
        guard expectedBytes <= maxFrameBytes, bgraData.count == expectedBytes else { return nil }
        var packet = Data(capacity: headerSize + expectedBytes)
        var magicLE = frameMagic.littleEndian
        var widthLE = UInt32(width).littleEndian
        var heightLE = UInt32(height).littleEndian
        var lengthLE = UInt32(expectedBytes).littleEndian
        withUnsafeBytes(of: &magicLE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &widthLE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &heightLE) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: &lengthLE) { packet.append(contentsOf: $0) }
        packet.append(bgraData)
        return packet
    }

    /// 将 BGRA8888 字节缓冲包装为 `CGImage`。
    static func makeCGImage(width: Int, height: Int, bgraBytes: Data) -> CGImage? {
        guard (1...maxWidth).contains(width), (1...maxHeight).contains(height) else { return nil }
        let expected = width * height * 4
        guard expected <= maxFrameBytes, bgraBytes.count == expected else { return nil }
        guard let provider = CGDataProvider(data: bgraBytes as CFData) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    // MARK: - Background IPC Loop

    private func acceptLoop(listenFD: Int32, wakeFD: Int32) {
        while isRunning {
            var fds = [
                pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeFD, events: Int16(POLLIN), revents: 0)
            ]
            let ready = Darwin.poll(&fds, 2, 200)
            if ready < 0 {
                if errno == EINTR { continue }
                lock.lock()
                if running { currentFailure = Self.errnoString() }
                lock.unlock()
                break
            }
            if ready == 0 { continue }
            if (fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 { break }
            if (fds[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 { break }
            guard (fds[0].revents & Int16(POLLIN)) != 0 else { continue }

            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK { continue }
                if !isRunning { break }
                continue
            }

            var noSigPipe: Int32 = 1
            _ = setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            lock.lock()
            if !running {
                lock.unlock()
                Darwin.close(clientFD)
                break
            }
            activeClientFD = clientFD
            connectedClients += 1
            lock.unlock()

            handleClient(clientFD: clientFD, wakeFD: wakeFD)

            lock.lock()
            if activeClientFD == clientFD {
                activeClientFD = -1
            }
            connectedClients = max(0, connectedClients - 1)
            lock.unlock()
            Darwin.close(clientFD)
        }
    }

    private func handleClient(clientFD: Int32, wakeFD: Int32) {
        var headerBytes = [UInt8](repeating: 0, count: Self.headerSize)
        while isRunning {
            guard readExactly(fd: clientFD, wakeFD: wakeFD, into: &headerBytes, count: Self.headerSize) else {
                break
            }
            let magic = Self.readUInt32LE(headerBytes, offset: 0)
            let width = Int(Self.readUInt32LE(headerBytes, offset: 4))
            let height = Int(Self.readUInt32LE(headerBytes, offset: 8))
            let byteLength = Int(Self.readUInt32LE(headerBytes, offset: 12))

            guard magic == Self.frameMagic,
                  (1...Self.maxWidth).contains(width),
                  (1...Self.maxHeight).contains(height),
                  byteLength == width * height * 4,
                  byteLength <= Self.maxFrameBytes else {
                break
            }

            var payload = [UInt8](repeating: 0, count: byteLength)
            guard readExactly(fd: clientFD, wakeFD: wakeFD, into: &payload, count: byteLength) else {
                break
            }

            let data = Data(payload)
            if let image = Self.makeCGImage(width: width, height: height, bgraBytes: data) {
                let now = ProcessInfo.processInfo.systemUptime
                lock.lock()
                guard running else { lock.unlock(); break }
                latestImage = image
                lastFrameTime = now
                hasReceivedAnyFrame = true
                totalFrames += 1
                currentFrameSize = CGSize(width: width, height: height)
                lock.unlock()
            }
        }
    }

    private func readExactly(fd: Int32, wakeFD: Int32, into buffer: inout [UInt8], count: Int) -> Bool {
        var offset = 0
        while offset < count && isRunning {
            var fds = [
                pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                pollfd(fd: wakeFD, events: Int16(POLLIN), revents: 0)
            ]
            let ready = Darwin.poll(&fds, 2, 200)
            if ready < 0 {
                if errno == EINTR { continue }
                return false
            }
            if ready == 0 { continue }
            if (fds[1].revents & Int16(POLLIN | POLLHUP | POLLERR)) != 0 { return false }
            if (fds[0].revents & Int16(POLLERR | POLLNVAL)) != 0 { return false }
            if (fds[0].revents & Int16(POLLIN | POLLHUP)) == 0 { continue }

            let n: Int = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base.advanced(by: offset), count - offset)
            }
            if n > 0 {
                offset += n
            } else if n == 0 {
                return false
            } else if errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK {
                return false
            }
        }
        return offset == count
    }

    private static func readUInt32LE(_ bytes: [UInt8], offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func errnoString() -> String {
        String(cString: strerror(errno))
    }
}
