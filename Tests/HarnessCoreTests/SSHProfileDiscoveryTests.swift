import XCTest
@testable import HarnessCore

final class SSHProfileDiscoveryTests: XCTestCase {
    private var root: URL!
    private var sshDirectory: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp").appendingPathComponent("hprof-\(UUID().uuidString.prefix(6))", isDirectory: true)
        sshDirectory = root.appendingPathComponent(".ssh", isDirectory: true)
        try FileManager.default.createDirectory(at: sshDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        root = nil
        sshDirectory = nil
    }

    func testWindowsLineEndingsKeepHostsAndIncludesSeparate() throws {
        let config = try write("Host alpha\r\n  HostName example.org\r\nInclude extra.conf\r\nHost beta\n", to: sshDirectory.appendingPathComponent("config"))
        try write("# more hosts\r\nHost gamma\r\n", to: sshDirectory.appendingPathComponent("extra.conf"))
        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha", "gamma", "beta"])
    }

    func testNegatedHostPatternsAreNotListed() throws {
        let config = try write("Host foo !bad\n  HostName 10.0.0.1\n", to: sshDirectory.appendingPathComponent("config"))
        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["foo"], "a negated pattern is never a concrete host")
    }

    func testEqualsSeparatedKeywordsAreRecognized() throws {
        let config = try write("""
        Host=alpha
        Host = beta
        Host =gamma
        Include=extra.conf

        """, to: sshDirectory.appendingPathComponent("config"))
        try write("Host delta\n", to: sshDirectory.appendingPathComponent("extra.conf"))

        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha", "beta", "gamma", "delta"], "OpenSSH accepts keyword=value and keyword = value, including Include")
    }

    func testEqualsInsideAValueIsKept() throws {
        XCTAssertEqual(SSHProfileDiscovery.tokens(of: "Host a=b c"), ["Host", "a=b", "c"], "only the keyword separator splits on =")
    }

    func testIncludeGlobListsOnlyVisibleRegularFiles() throws {
        let includes = sshDirectory.appendingPathComponent("config.d", isDirectory: true)
        try FileManager.default.createDirectory(at: includes.appendingPathComponent("subdir.conf", isDirectory: true), withIntermediateDirectories: true)
        try write("Host alpha\n", to: includes.appendingPathComponent("a.conf"))
        try write("Host beta\n", to: includes.appendingPathComponent("b.conf"))
        try write("Host hidden\n", to: includes.appendingPathComponent(".secret.conf"))
        try write("Host notes\n", to: includes.appendingPathComponent("notes.txt"))
        let config = try write("Include config.d/*.conf\n", to: sshDirectory.appendingPathComponent("config"))

        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha", "beta"], "the glob matches regular, non-hidden files of that directory only")
    }

    func testIncludeCycleTerminatesAndListsEachFileOnce() throws {
        let config = try write("Host alpha\nInclude b.conf\n", to: sshDirectory.appendingPathComponent("config"))
        try write("Host beta\nInclude config\nInclude b.conf\n", to: sshDirectory.appendingPathComponent("b.conf"))

        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["alpha", "beta"], "a file that includes an already-parsed file (directly or through a cycle) is skipped")
    }

    func testRelativeIncludeIgnoresTheIncludingDirectory() throws {
        let custom = root.appendingPathComponent("custom", isDirectory: true)
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: true)
        try write("Host sibling\n", to: custom.appendingPathComponent("sibling.conf"))
        try write("Host fromssh\n", to: sshDirectory.appendingPathComponent("fromssh.conf"))
        let config = try write("Include sibling.conf\nInclude fromssh.conf\n", to: custom.appendingPathComponent("config"))

        XCTAssertEqual(SSHProfileDiscovery.aliases(configFile: config.path, home: root.path), ["fromssh"], "a relative Include is resolved against ~/.ssh, not the including file's directory")
    }

    func testResolverReadsLargeOutputWithoutDeadlock() throws {
        let forwards = (0..<3500).map { "  DynamicForward \(20000 + $0)" }.joined(separator: "\n")
        let config = try write("Host bulk\n  HostName 10.0.0.9\n\(forwards)\n", to: sshDirectory.appendingPathComponent("config"))

        let resolved = try SSHProfileResolver.resolve(alias: "bulk", configFile: config.path)
        XCTAssertEqual(resolved.hostname, "10.0.0.9", "the settings after a ~80 KB ssh -G output are still read: the pipe is drained before waiting")
    }

    func testResolverFailsAfterTheTimeout() throws {
        let config = try write("Match exec \"exec sleep 30 >/dev/null 2>&1\"\n  HostName 10.0.0.8\n", to: sshDirectory.appendingPathComponent("config"))

        let started = Date()
        XCTAssertThrowsError(try SSHProfileResolver.resolve(alias: "slow", configFile: config.path)) { error in
            guard case SSHProfileResolver.ResolverError.failed = error else {
                return XCTFail("a timed out ssh -G surfaces as the resolver error, got \(error)")
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 15, "the resolver gives up after its timeout instead of waiting for the child")
    }

    @discardableResult
    private func write(_ text: String, to url: URL) throws -> URL {
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
