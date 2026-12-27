import Foundation

/// Diagnostics must never delay an event tap or the UI. A bounded queue
/// drops excess messages during bursts, retains recent context, and rotates
/// a capped log. No persistent timer or subprocess.
enum Diagnostics {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Mend/mend.log")
    private static let queue = DispatchQueue(label: "mend.diagnostics.writer", qos: .utility)
    private static let lock = NSLock()
    private static let formatter = ISO8601DateFormatter()
    private static var pending = 0
    private static let limit = 128
    private static let maxBytes = 2 * 1024 * 1024

    static func log(_ message: String) {
        lock.lock()
        guard pending < limit else { lock.unlock(); return }
        pending += 1
        lock.unlock()
        let timestamp = Date()
        let safe = String(message.prefix(4096))
        queue.async {
            defer {
                lock.lock()
                pending -= 1
                lock.unlock()
            }
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if let size = (try? fm.attributesOfItem(atPath: url.path)[.size]) as? NSNumber,
                   size.intValue > maxBytes {
                    let old = url.appendingPathExtension("previous")
                    if fm.fileExists(atPath: old.path) { try fm.removeItem(at: old) }
                    try fm.moveItem(at: url, to: old)
                }
                if !fm.fileExists(atPath: url.path) { _ = fm.createFile(atPath: url.path, contents: nil) }
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                let line = "\(formatter.string(from: timestamp)) [\(ProcessInfo.processInfo.processIdentifier)] \(safe)\n"
                try handle.write(contentsOf: Data(line.utf8))
            } catch {
                // A failed diagnostic write must not become a retry loop.
            }
        }
    }
}
