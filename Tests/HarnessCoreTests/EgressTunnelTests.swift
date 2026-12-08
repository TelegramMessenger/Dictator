import Network
import XCTest
@testable import HarnessCore

private final class EchoServer {
    private let queue = DispatchQueue(label: "agent-harness.test.echo")
    private let lock = NSLock()
    private var listener: NWListener?
    private var acceptedCount = 0
    private var receivedBytes = Data()
    private(set) var port: UInt16 = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                ready.signal()
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        XCTAssertEqual(ready.wait(timeout: .now() + 10), .success)
        self.listener = listener
        port = listener.port?.rawValue ?? 0
    }

    var accepted: Int {
        lock.lock()
        defer { lock.unlock() }
        return acceptedCount
    }

    var received: Data {
        lock.lock()
        defer { lock.unlock() }
        return receivedBytes
    }

    func stop() {
        listener?.cancel()
    }

    private func accept(_ connection: NWConnection) {
        lock.lock()
        acceptedCount += 1
        lock.unlock()
        connection.start(queue: queue)
        receive(on: connection)
    }

    private func receive(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                lock.lock()
                receivedBytes.append(data)
                lock.unlock()
                connection.send(content: data, completion: .contentProcessed { _ in })
            }
            if isComplete {
                connection.send(content: Data("<eof>".utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    connection.cancel()
                })
                return
            }
            if error != nil {
                connection.cancel()
                return
            }
            receive(on: connection)
        }
    }
}

private final class GuestEnd {
    let hostDescriptor: Int32
    let guestDescriptor: Int32
    private let handle: FileHandle

    init() {
        var pair: [Int32] = [0, 0]
        precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        hostDescriptor = pair[0]
        guestDescriptor = pair[1]
        var enabled: Int32 = 1
        for descriptor in pair {
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        }
        var wait = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(pair[1], SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        handle = FileHandle(fileDescriptor: pair[1], closeOnDealloc: false)
    }

    func serve(_ proxy: ProxyServer, privileged: Bool) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        let descriptor = hostDescriptor
        DispatchQueue.global().async {
            proxy.serve(fd: descriptor, privileged: privileged)
            Darwin.close(descriptor)
            done.signal()
        }
        return done
    }

    func write(_ text: String) {
        try? handle.write(contentsOf: Data(text.utf8))
    }

    func shutdownWrite() {
        shutdown(guestDescriptor, SHUT_WR)
    }

    func read() -> Data {
        var buffer = [UInt8](repeating: 0, count: 65536)
        let count = Darwin.read(guestDescriptor, &buffer, buffer.count)
        return count > 0 ? Data(buffer[0 ..< count]) : Data()
    }

    func readHead() -> (head: String, rest: Data) {
        var collected = Data()
        let separator = Data("\r\n\r\n".utf8)
        while collected.range(of: separator) == nil {
            let chunk = read()
            if chunk.isEmpty {
                break
            }
            collected.append(chunk)
        }
        guard let range = collected.range(of: separator) else {
            return (String(decoding: collected, as: UTF8.self), Data())
        }
        return (String(decoding: collected[..<range.lowerBound], as: UTF8.self), Data(collected[range.upperBound...]))
    }

    func read(atLeast count: Int, after start: Data = Data()) -> Data {
        var collected = start
        while collected.count < count {
            let chunk = read()
            if chunk.isEmpty {
                break
            }
            collected.append(chunk)
        }
        return collected
    }

    func readToEnd(after start: Data = Data()) -> Data {
        var collected = start
        while true {
            let chunk = read()
            if chunk.isEmpty {
                return collected
            }
            collected.append(chunk)
        }
    }

    func close() {
        Darwin.close(guestDescriptor)
    }
}

final class EgressTunnelTests: XCTestCase {
    private func makeProxy(internet: Bool = true, allowsLocalTargets: Bool = false) -> ProxyServer {
        var config = HarnessConfig.default
        config.internet = internet
        let proxy = ProxyServer(config: config, llmKey: nil, agentAPIKey: "k", journal: Journal(url: nil), usageURL: nil)
        proxy.tunnelAllowsLocalTargets = allowsLocalTargets
        return proxy
    }

    private func grant(_ proxy: ProxyServer, host: String, port: UInt16) {
        let body = #"{"host":"\#(host)","port":\#(port)}"#
        let raw = "POST /harness/egress HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)"
        let reply = exchange(raw, serve: { proxy.serve(fd: $0, privileged: true) })
        XCTAssertTrue(reply.head.contains("200"), reply.head)
        XCTAssertTrue(reply.body.contains("true"), reply.body)
    }

    private func tunnelRequest(host: String, port: UInt16, extra: String = "") -> String {
        let body = #"{"host":"\#(host)","port":\#(port)}"#
        return "POST /harness/egress/tunnel HTTP/1.1\r\nHost: dictator\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)\(extra)"
    }

    private func refusal(_ proxy: ProxyServer, privileged: Bool, host: String = "example.org", port: UInt16 = 443) -> (head: String, body: String) {
        let guest = GuestEnd()
        defer { guest.close() }
        let done = guest.serve(proxy, privileged: privileged)
        guest.write(tunnelRequest(host: host, port: port))
        let (head, rest) = guest.readHead()
        let body = String(decoding: guest.readToEnd(after: rest), as: UTF8.self)
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        return (head, body)
    }

    func testTheTunnelIsRefusedForAnUnprivilegedCaller() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let proxy = makeProxy(allowsLocalTargets: true)
        grant(proxy, host: "127.0.0.1", port: server.port)
        let reply = refusal(proxy, privileged: false, host: "127.0.0.1", port: server.port)
        XCTAssertTrue(reply.head.contains("403"), reply.head)
        XCTAssertTrue(reply.body.contains("reserved vsock"), reply.body)
        XCTAssertEqual(server.accepted, 0)
    }

    func testTheTunnelIsRefusedWithoutAFreshGrantForExactlyThatHostAndPort() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let proxy = makeProxy(allowsLocalTargets: true)
        let none = refusal(proxy, privileged: true, host: "127.0.0.1", port: server.port)
        XCTAssertTrue(none.head.contains("403"), none.head)
        grant(proxy, host: "127.0.0.1", port: server.port)
        let otherPort = refusal(proxy, privileged: true, host: "127.0.0.1", port: server.port &+ 1)
        XCTAssertTrue(otherPort.head.contains("403"), otherPort.head)
        let otherHost = refusal(proxy, privileged: true, host: "127.0.0.2", port: server.port)
        XCTAssertTrue(otherHost.head.contains("403"), otherHost.head)
        XCTAssertEqual(server.accepted, 0)
    }

    func testTheTunnelIsRefusedWhenTheAgentHasNoInternetOrLockdownIsOn() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let offline = makeProxy(internet: false, allowsLocalTargets: true)
        grant(offline, host: "127.0.0.1", port: server.port)
        let noInternet = refusal(offline, privileged: true, host: "127.0.0.1", port: server.port)
        XCTAssertTrue(noInternet.head.contains("403"), noInternet.head)
        XCTAssertTrue(noInternet.body.contains("no internet"), noInternet.body)
        let locked = makeProxy(allowsLocalTargets: true)
        locked.tools.lockdown = { true }
        grant(locked, host: "127.0.0.1", port: server.port)
        let underLockdown = refusal(locked, privileged: true, host: "127.0.0.1", port: server.port)
        XCTAssertTrue(underLockdown.head.contains("403"), underLockdown.head)
        XCTAssertEqual(server.accepted, 0)
    }

    func testTheTunnelNeverReachesTheMacItself() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let proxy = makeProxy()
        grant(proxy, host: "127.0.0.1", port: server.port)
        let reply = refusal(proxy, privileged: true, host: "127.0.0.1", port: server.port)
        XCTAssertTrue(reply.head.contains("502"), reply.head)
        XCTAssertTrue(reply.body.contains("error"), reply.body)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertEqual(server.accepted, 0)
    }

    func testNamesMustResolveToPublicAddressesLikeTheGuestRelayRequires() {
        for address in ["10.1.2.3", "172.16.0.1", "172.31.255.255", "192.168.1.1", "100.64.0.1", "169.254.1.1", "127.0.0.1", "0.1.2.3", "198.18.0.1", "192.0.2.1", "224.0.0.1", "255.255.255.255"] {
            XCTAssertFalse(EgressTunnel.isPublicAddress(.ipv4(IPv4Address(address)!)), address)
        }
        for address in ["fc00::1", "fd12::1", "fe80::1", "::1", "::", "ff02::1", "2001:db8::1", "::ffff:10.0.0.1"] {
            XCTAssertFalse(EgressTunnel.isPublicAddress(.ipv6(IPv6Address(address)!)), address)
        }
        for address in ["93.184.216.34", "142.250.74.10", "172.32.0.1", "100.128.0.1", "8.8.8.8"] {
            XCTAssertTrue(EgressTunnel.isPublicAddress(.ipv4(IPv4Address(address)!)), address)
        }
        for address in ["2606:2800:220:1:248:1893:25c8:1946", "2a00:1450:4001:80b::200a", "::ffff:93.184.216.34"] {
            XCTAssertTrue(EgressTunnel.isPublicAddress(.ipv6(IPv6Address(address)!)), address)
        }
        XCTAssertTrue(EgressTunnel.isAddressLiteral("10.0.0.1"))
        XCTAssertFalse(EgressTunnel.isAddressLiteral("example.org"))
    }

    func testLocalAndUnroutableTargetsAreRefusedBeforeAnyConnection() {
        for host in ["127.0.0.1", "0.0.0.0", "169.254.10.1", "224.0.0.251", "::1", "::", "fe80::1", "ff02::1", "::ffff:127.0.0.1", "localhost", "LOCALHOST.", "printer.localhost", ""] {
            XCTAssertNotNil(EgressTunnel.refusal(host: host, port: 443), host)
        }
        for port in [0, -1, 65536, 100000] {
            XCTAssertNotNil(EgressTunnel.refusal(host: "example.org", port: port), "\(port)")
        }
        for host in ["example.org", "93.184.216.34", "2606:2800:220:1:248:1893:25c8:1946", "192.168.64.1"] {
            XCTAssertNil(EgressTunnel.refusal(host: host, port: 443), host)
        }
    }

    func testBytesTravelBothWaysAndAGuestHalfCloseReachesTheServerWhileItsAnswerStillArrives() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let proxy = makeProxy(allowsLocalTargets: true)
        grant(proxy, host: "127.0.0.1", port: server.port)
        let calls = ProxyServer.maxHarnessCalls
        ProxyServer.maxHarnessCalls = 0
        defer { ProxyServer.maxHarnessCalls = calls }
        let guest = GuestEnd()
        defer { guest.close() }
        let done = guest.serve(proxy, privileged: true)
        guest.write(tunnelRequest(host: "127.0.0.1", port: server.port, extra: "early"))
        let (head, rest) = guest.readHead()
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 200"), head)
        XCTAssertEqual(String(decoding: guest.read(atLeast: 5, after: rest), as: UTF8.self), "early", "the bytes the reader had already buffered reach the server")
        guest.write("more")
        XCTAssertEqual(String(decoding: guest.read(atLeast: 4), as: UTF8.self), "more")
        let payload = String(repeating: "x", count: 300_000)
        DispatchQueue.global().async {
            guest.write(payload)
        }
        XCTAssertEqual(guest.read(atLeast: payload.utf8.count).count, payload.utf8.count)
        guest.shutdownWrite()
        XCTAssertEqual(String(decoding: guest.readToEnd(), as: UTF8.self), "<eof>", "the server saw the guest's end of stream and still answered")
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(String(decoding: server.received, as: UTF8.self), "earlymore" + payload)
        XCTAssertEqual(server.accepted, 1)
    }

    func testTheServerClosingFirstEndsTheGuestsStreamAndTheTunnelReturnsOnceTheGuestCloses() throws {
        let server = try EchoServer()
        defer { server.stop() }
        let proxy = makeProxy(allowsLocalTargets: true)
        grant(proxy, host: "127.0.0.1", port: server.port)
        let guest = GuestEnd()
        defer { guest.close() }
        let done = guest.serve(proxy, privileged: true)
        guest.write(tunnelRequest(host: "127.0.0.1", port: server.port))
        let (head, rest) = guest.readHead()
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 200"), head)
        guest.shutdownWrite()
        XCTAssertEqual(String(decoding: guest.readToEnd(after: rest), as: UTF8.self), "<eof>")
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
    }

    func testTheTunnelRouteIsRootOnly() {
        XCTAssertTrue(ProxyServer.rootOnly.contains("/harness/egress/tunnel"))
    }
}

final class EgressRelayFallbackTests: XCTestCase {
    private func runPython(_ probe: String) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", "-c", "__name__ = 'test'\n" + EgressGuest.relay + "\n" + probe]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, output)
        return output
    }

    func testTheReservedPortConnectIsOneFunctionThePrivilegedClientUses() {
        let transport = GuestGuardian.transport
        XCTAssertTrue(transport.contains("def privileged_socket(timeout):"))
        XCTAssertTrue(transport.contains("self.sock = privileged_socket(self.timeout)"))
        XCTAssertEqual(transport.components(separatedBy: "socket.AF_VSOCK").count - 1, 1)
        XCTAssertTrue(EgressGuest.relay.contains("sock = privileged_socket(30)"))
        XCTAssertTrue(EgressGuest.relay.contains("upstream = dial(target, port, DIRECT_WAIT)"))
        XCTAssertTrue(EgressGuest.relay.contains("upstream = upstream_for(name, target, port)"))
        XCTAssertFalse(EgressGuest.relay.contains("create_connection"))
    }

    func testADirectDialThatTimesOutSwitchesToTheMacAndTheNextConnectionSkipsTheDirectTry() throws {
        let output = try runPython(#"""
import errno
logged = []
log = logged.append
tunnelled = []
waits = []

def through_host(host, port):
    tunnelled.append((host, port))
    return "tunnel"

def dial(host, port, wait=20):
    waits.append(wait)
    raise socket.timeout("timed out")

now = [1000.0]
time.monotonic = lambda: now[0]
assert DIRECT_WAIT == 5 and HOST_ROUTE_SECONDS == 300
assert upstream_for("example.org", "example.org", 443) == "tunnel"
assert waits == [5], waits
assert DIRECT["until"] == 1300.0, DIRECT
assert len(logged) == 1 and "example.org:443" in logged[0] and "5 minutes" in logged[0], logged
now[0] = 1100.0
assert upstream_for("example.net", "example.net", 8443) == "tunnel"
assert waits == [5], "the direct try is skipped while the route is the Mac's"
assert len(logged) == 1, logged
assert tunnelled == [("example.org", 443), ("example.net", 8443)], tunnelled
now[0] = 1300.0
assert upstream_for("example.org", "example.org", 443) == "tunnel"
assert waits == [5, 5] and DIRECT["until"] == 1600.0 and len(logged) == 2, (waits, DIRECT, logged)

for number in (errno.ENETUNREACH, errno.EHOSTUNREACH, errno.ENETDOWN, errno.EHOSTDOWN, errno.ETIMEDOUT):
    DIRECT["until"] = float("-inf")
    del tunnelled[:]
    def dial(host, port, wait=20, number=number):
        raise OSError(number, "no route")
    assert upstream_for("example.org", "example.org", 443) == "tunnel", number
    assert tunnelled == [("example.org", 443)], number
print("fell back")
"""#)
        XCTAssertTrue(output.contains("fell back"), output)
    }

    func testOtherFailuresAndABlockedDialNeverFallBackToTheMac() throws {
        let output = try runPython(#"""
import errno
from types import SimpleNamespace
log = lambda text: None
real_dial = dial

def through_host(host, port):
    raise AssertionError("the Mac must not be used")

def dial(host, port, wait=20):
    raise ConnectionRefusedError(errno.ECONNREFUSED, "refused")

try:
    upstream_for("example.org", "example.org", 443)
    raise SystemExit("a refused connection must raise")
except ConnectionRefusedError:
    pass
assert DIRECT["until"] == float("-inf"), DIRECT

def dial(host, port, wait=20):
    raise PermissionError(errno.EACCES, "denied")

try:
    upstream_for("example.org", "example.org", 443)
    raise SystemExit("a denied connection must raise")
except PermissionError:
    pass

def dial(host, port, wait=20):
    return None

assert upstream_for("example.org", "example.org", 443) is None
assert DIRECT["until"] == float("-inf"), DIRECT

sentinel = object()

def dial(host, port, wait=20):
    return sentinel

assert upstream_for("example.org", "example.org", 443) is sentinel

dial = real_dial
timeouts = []
socket.socket = lambda *args: SimpleNamespace(settimeout=timeouts.append, connect=lambda address: None, close=lambda: None)
socket.getaddrinfo = lambda host, port, *rest: [(socket.AF_INET, socket.SOCK_STREAM, socket.IPPROTO_TCP, "", ("93.184.216.34", port))]
interface_addresses = lambda: set()
assert dial("example.org", 443) is not None
assert dial("example.org", 443, 5) is not None
assert timeouts == [20, 5], timeouts
print("no fallback")
"""#)
        XCTAssertTrue(output.contains("no fallback"), output)
    }

    func testThroughHostReadsOnlyTheReplyHeadAndRaisesWithTheHostsReason() throws {
        let output = try runPython(#"""
import json
import threading

def host_side(peer, reply, seen):
    data = b""
    while b"\r\n\r\n" not in data:
        data += peer.recv(4096)
    head, _, body = data.partition(b"\r\n\r\n")
    length = int([line for line in head.split(b"\r\n") if line.lower().startswith(b"content-length:")][0].split(b":")[1])
    while len(body) < length:
        body += peer.recv(4096)
    seen.append((head, body))
    peer.sendall(reply)
    if not reply.startswith(b"HTTP/1.1 200"):
        peer.close()

def attempt(reply):
    global privileged_socket
    guest, host = socket.socketpair()
    privileged_socket = lambda timeout: guest
    seen = []
    thread = threading.Thread(target=host_side, args=(host, reply, seen))
    thread.start()
    try:
        return guest, host, seen, through_host("example.org", 443), None
    except OSError as error:
        return guest, host, seen, None, error
    finally:
        thread.join()

guest, host, seen, sock, error = attempt(b"HTTP/1.1 200 OK\r\nConnection: close\r\n\r\nPAYLOAD")
assert error is None and sock is guest
assert sock.gettimeout() is None
assert sock.recv(100) == b"PAYLOAD", "the bytes after the head stay in the stream"
head, body = seen[0]
assert head.startswith(b"POST /harness/egress/tunnel HTTP/1.1\r\nHost: dictator\r\nContent-Type: application/json\r\nContent-Length: "), head
assert json.loads(body) == {"host": "example.org", "port": 443}, body
host.close()
guest.close()

guest, host, seen, sock, error = attempt(b'HTTP/1.1 403 Forbidden\r\nContent-Length: 27\r\n\r\n{"error": "not just allowed"}')
assert sock is None and isinstance(error, OSError)
assert "Dictator couldn't connect to example.org:443 from the Mac (not just allowed)" in str(error), error
assert guest.fileno() == -1, "the socket is closed"
host.close()

guest, host, seen, sock, error = attempt(b'HTTP/1.1 502 Bad Gateway\r\nContent-Length: 30\r\n\r\n{"error": "it didn\'t answer ok"}')
assert sock is None and "from the Mac (it didn't answer ok)" in str(error), error
host.close()

guest, host, seen, sock, error = attempt(b"HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\n\r\n")
assert sock is None and "(status 503)" in str(error), error
host.close()

guest, host, seen, sock, error = attempt(b"A" * 5000)
assert sock is None and isinstance(error, OSError), error
host.close()
print("tunnel head")
"""#)
        XCTAssertTrue(output.contains("tunnel head"), output)
    }
}
