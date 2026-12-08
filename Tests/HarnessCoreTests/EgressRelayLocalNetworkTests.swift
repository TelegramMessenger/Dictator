import XCTest
@testable import HarnessCore

final class EgressRelayLocalNetworkTests: XCTestCase {
    func testTheRelayNeverDialsANameThatResolvesToTheLocalNetwork() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relay-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let relay = folder.appendingPathComponent("egress.py")
        try EgressGuest.relay.write(to: relay, atomically: true, encoding: .utf8)
        let probe = folder.appendingPathComponent("probe.py")
        try #"""
import importlib.util, socket, sys
spec = importlib.util.spec_from_file_location("egress", sys.argv[1])
egress = importlib.util.module_from_spec(spec)
spec.loader.exec_module(egress)
connected = []

class FakeSocket:
    def __init__(self, *_):
        pass
    def settimeout(self, _):
        pass
    def connect(self, address):
        connected.append(address)
    def close(self):
        pass

resolved = {}

def lookup(name, port, *_):
    answer = resolved[name]
    family = socket.AF_INET6 if ":" in answer else socket.AF_INET
    return [(family, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", (answer, port))]

egress.interface_addresses = lambda: set()
egress.socket.getaddrinfo = lookup
egress.socket.socket = FakeSocket
for answer in ["10.0.0.5", "192.168.64.1", "169.254.169.254", "100.64.0.1", "::ffff:10.0.0.5", "fe80::1", "172.16.0.9", "224.0.0.1"]:
    resolved["rebind.example"] = answer
    assert egress.dial("rebind.example", 443) is None, answer
assert not connected, connected
for address in ["10.0.0.5", "192.168.64.1", "169.254.169.254", "100.64.0.1", "::ffff:10.0.0.5", "fe80::1", "fd00::1", "224.0.0.1", "127.0.0.1", "0.0.0.0", "not an address"]:
    assert not egress.public(address), address
for address in ["93.184.216.34", "8.8.8.8", "2606:2800:220:1:248:1893:25c8:1946"]:
    assert egress.public(address), address
resolved["public.example"] = "93.184.216.34"
assert isinstance(egress.dial("public.example", 443), FakeSocket)
assert connected == [("93.184.216.34", 443)], connected
del connected[:]
for literal in ["10.0.0.5", "192.168.64.1", "169.254.169.254"]:
    resolved[literal] = literal
    assert isinstance(egress.dial(literal, 80), FakeSocket), literal
assert connected == [("10.0.0.5", 80), ("192.168.64.1", 80), ("169.254.169.254", 80)], connected
print("ok")
"""#.write(to: probe, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", probe.path, relay.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 0, output)
        XCTAssertTrue(output.contains("ok"), output)
    }
}
