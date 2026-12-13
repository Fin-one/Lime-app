import Darwin
import Foundation
import OSLog

enum FinderLaunchLog {
    private static let url = URL.applicationSupportDirectory.appendingPathComponent("Lime/Logs/finder-launch.log")
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Lime-App", category: "Finder")

    static func record(_ message: String) {
        do {
            let file = try open()
            defer { try? file.close() }
            let line = "\(Date().ISO8601Format()) \(message)\n"
            try file.write(contentsOf: Data(line.utf8))
        } catch {
            logger.error("Finder log unavailable: \(error.localizedDescription). \(message)")
        }
    }

    static func open() throws -> FileHandle {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let descriptor = try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw CocoaError(.fileWriteInvalidFileName) }
            let descriptor = Darwin.open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return descriptor
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}
