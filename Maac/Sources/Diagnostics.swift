import Foundation

enum Diagnostics {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Mend/mend.log")
    private static let lock = NSLock()
    private static let formatter = ISO8601DateFormatter()

    static func log(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        do {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            let line = "\(formatter.string(from: Date())) [\(ProcessInfo.processInfo.processIdentifier)] \(message)\n"
            try handle.write(contentsOf: Data(line.utf8))
        } catch {
            NSLog("Mend diagnostic log write failed: %@; message: %@", String(describing: error), message)
        }
    }
}
