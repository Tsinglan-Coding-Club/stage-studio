import CoreGraphics
import Foundation

/// Preview and playback share one listener; each owner releases only its own lease.
final class ExternalFrameLease {
    private static let lock = NSLock()
    private static var entries: [String: (receiver: ExternalFrameReceiver, users: Int)] = [:]
    let socketPath: String
    private var receiver: ExternalFrameReceiver?

    init(socketPath rawPath: String) throws {
        socketPath = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if var entry = Self.entries[socketPath] {
            entry.users += 1
            Self.entries[socketPath] = entry
            receiver = entry.receiver
        } else {
            let fresh = ExternalFrameReceiver()
            try fresh.start(socketPath: socketPath)
            Self.entries[socketPath] = (fresh, 1)
            receiver = fresh
        }
    }
    deinit { stop() }
    func stop() {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        guard receiver != nil else { return }
        receiver = nil
        guard var entry = Self.entries[socketPath] else { return }
        entry.users -= 1
        if entry.users == 0 {
            entry.receiver.stop()
            Self.entries.removeValue(forKey: socketPath)
        } else {
            Self.entries[socketPath] = entry
        }
    }
    func status(idleTimeout: TimeInterval) -> ExternalFrameStatus {
        receiver?.status(idleTimeout: idleTimeout) ?? .stopped
    }
    func latestFrame(idleTimeout: TimeInterval) -> CGImage? {
        receiver?.latestFrame(idleTimeout: idleTimeout)
    }
}
