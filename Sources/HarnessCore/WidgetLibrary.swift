import CoreServices
import Foundation

public final class WidgetLibrary {
    public static let maxBundleBytes = 4 * 1024 * 1024

    private let directory: URL?
    private let lock = NSLock()

    public init(directory: URL?) {
        self.directory = directory
    }

    public var names: [String] {
        lock.lock()
        defer { lock.unlock() }
        guard let directory, let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }
        return files.filter { $0.hasSuffix(".tar.gz") }.map { String($0.dropLast(".tar.gz".count)) }.filter(GuestWidgets.isValidName).sorted()
    }

    public func bundle(_ name: String) -> Data? {
        guard GuestWidgets.isValidName(name), let directory else {
            return nil
        }
        lock.lock()
        defer { lock.unlock() }
        do {
            let file = try FileHandle(forReadingFrom: directory.appendingPathComponent("\(name).tar.gz"))
            defer { try? file.close() }
            let size = try file.seekToEnd()
            guard size <= WidgetLibrary.maxBundleBytes else { return nil }
            try file.seek(toOffset: 0)
            let data = try file.read(upToCount: Int(size) + 1) ?? Data()
            return data.count == size ? data : nil
        } catch {
            return nil
        }
    }

    @discardableResult
    public func save(_ name: String, bundle: Data) -> Bool {
        guard GuestWidgets.isValidName(name), let directory, !bundle.isEmpty, bundle.count <= WidgetLibrary.maxBundleBytes, bundle.starts(with: [0x1f, 0x8b]) else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var file = directory.appendingPathComponent("\(name).tar.gz")
            try bundle.write(to: file, options: .atomic)
            do {
                try WidgetLibrary.quarantine(&file)
            } catch {
                try? FileManager.default.removeItem(at: file)
                return false
            }
            return true
        } catch {
            return false
        }
    }

    private static func quarantine(_ file: inout URL) throws {
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineAgentNameKey as String: "Dictator",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String
        ]
        try file.setResourceValues(values)
    }
}
