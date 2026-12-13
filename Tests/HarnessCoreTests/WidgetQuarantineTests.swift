import XCTest
@testable import HarnessCore

final class WidgetQuarantineTests: XCTestCase {
    func testReadingWidgetBackupsHonorsTheSaveLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("widget-size-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = WidgetLibrary(directory: directory)
        var data = Data([0x1f, 0x8b])
        data.append(Data(repeating: 0, count: WidgetLibrary.maxBundleBytes - data.count))
        XCTAssertTrue(library.save("weather", bundle: data))
        XCTAssertEqual(library.bundle("weather"), data)

        data.append(1)
        XCTAssertFalse(library.save("weather", bundle: data))
        let archive = directory.appendingPathComponent("weather.tar.gz")
        try data.write(to: archive, options: .atomic)
        XCTAssertNil(library.bundle("weather")?.count)
        XCTAssertTrue(FileManager.default.fileExists(atPath: archive.path))
    }

    func testSavedWidgetArchivesCarryTheQuarantineAttribute() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("widget-quarantine-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = WidgetLibrary(directory: directory)
        XCTAssertTrue(library.save("weather", bundle: Data([0x1f, 0x8b, 0x08, 0x00])))
        let archive = directory.appendingPathComponent("weather.tar.gz")
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        process.arguments = ["-p", "com.apple.quarantine", archive.path]
        process.standardOutput = output
        process.standardError = Pipe()
        try process.run()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertFalse(printed.isEmpty)
        XCTAssertEqual(library.bundle("weather"), Data([0x1f, 0x8b, 0x08, 0x00]))
    }
}
