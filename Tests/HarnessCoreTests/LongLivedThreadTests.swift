import Foundation
import XCTest
@testable import HarnessCore

final class LongLivedThreadTests: XCTestCase {
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private weak var object: NSObject?
        let ticked = DispatchSemaphore(value: 0)

        func autoreleaseOne() {
            let object = NSObject()
            _ = Unmanaged.passUnretained(object).retain().autorelease()
            lock.withLock { self.object = object }
            ticked.signal()
        }

        func released(within seconds: TimeInterval) -> Bool {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if lock.withLock({ object == nil }) {
                    return true
                }
                usleep(10_000)
            }
            return false
        }
    }

    func testAnAutomationTickReleasesWhatItAutoreleasedWhileTheLoopKeepsRunning() {
        let probe = Probe()
        let automations = Automations(url: nil, journal: Journal(url: nil), isReady: {
            probe.autoreleaseOne()
            return false
        }, readMessages: { _, _ in .success(("Chat", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        automations.start()
        defer { automations.stop() }
        XCTAssertEqual(probe.ticked.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(probe.released(within: 2), "each automation tick must drain its own pool before the next check")
    }

    func testStoppingAfterTheFirstTickReleasesTheSchedulerBeforeTheNextInterval() {
        let started = expectation(description: "first tick")
        var scheduler: Automations? = Automations(url: nil, journal: Journal(url: nil), isReady: {
            started.fulfill()
            return false
        }, readMessages: { _, _ in .success(("", [])) }, run: { _, _ in .success("") }, deliver: { _ in true })
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { [weak scheduler] _, _ in
            scheduler == nil
        }, object: nil)
        scheduler?.start()
        wait(for: [started], timeout: 2)
        scheduler?.stop()
        scheduler = nil
        wait(for: [released], timeout: 2)
    }

    func testAnIdleChatLoopSchedulerCanBeReleasedBeforeItsNextTick() {
        let started = expectation(description: "first tick")
        var loops: ChatLoops? = ChatLoops(url: nil, journal: Journal(url: nil), isReady: {
            started.fulfill()
            return false
        }, run: { _, _ in .success("") }, deliver: { _, _ in })
        addTeardownBlock { [weak loops] in loops?.stopTicking() }
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { [weak loops] _, _ in
            loops == nil
        }, object: nil)
        loops?.start()
        wait(for: [started], timeout: 2)
        loops = nil
        wait(for: [released], timeout: 2)
    }

    func testStartingALoopDuringATickWakesTheSchedulerAgain() throws {
        let tick = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let loops = ChatLoops(url: nil, journal: Journal(url: nil), isReady: {
            tick.signal()
            _ = resume.wait(timeout: .now() + 5)
            return false
        }, run: { _, _ in .success("") }, deliver: { _, _ in })
        defer {
            loops.stopTicking()
            resume.signal()
        }
        loops.start()
        XCTAssertEqual(tick.wait(timeout: .now() + 2), .success)
        _ = try loops.start(chat: "sample", agent: nil, session: "sample", prompt: "check", interval: 60).get()
        resume.signal()
        XCTAssertEqual(tick.wait(timeout: .now() + 2), .success)
    }

    func testAChatLoopTickReleasesWhatItAutoreleasedWhileTheLoopKeepsRunning() {
        let probe = Probe()
        let loops = ChatLoops(url: nil, journal: Journal(url: nil), isReady: {
            probe.autoreleaseOne()
            return false
        }, run: { _, _ in .success("") }, deliver: { _, _ in })
        loops.start()
        defer { loops.stopTicking() }
        XCTAssertEqual(probe.ticked.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(probe.released(within: 2))
    }
}

final class SocketResilienceTests: XCTestCase {
    func testAnIdleListenerDoesNotKeepTheServerAliveAfterARequest() throws {
        let socket = URL(fileURLWithPath: "/tmp/client-\(UUID().uuidString).sock")
        var server: ClientServer? = ClientServer(socketURL: socket, hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
        addTeardownBlock { [weak server] in server?.stop() }
        server?.peerRefusal = { _, _, _ in nil }
        try server?.start()
        let response = try UnixSocketClient.request(socket: socket.path, method: "GET", path: "/v1/status", json: nil, timeout: 5)
        XCTAssertEqual(response.status, 200)
        let released = XCTNSPredicateExpectation(predicate: NSPredicate { [weak server] _, _ in
            server == nil && !FileManager.default.fileExists(atPath: socket.path)
        }, object: nil)
        server = nil
        wait(for: [released], timeout: 2)
    }

    func testStoppingAnOldServerLeavesItsReplacementReachable() throws {
        for stopBeforeRebinding in [true, false] {
            let socket = URL(fileURLWithPath: "/tmp/client-\(UUID().uuidString).sock")
            let first = ClientServer(socketURL: socket, hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
            try first.start()
            if stopBeforeRebinding { first.stop() }

            let next = ClientServer(socketURL: socket, hooks: ClientHooks(link: { nil }), journal: Journal(url: nil))
            next.peerRefusal = { _, _, _ in nil }
            try next.start()
            defer { next.stop() }
            first.stop()
            let response = try UnixSocketClient.request(socket: socket.path, method: "GET", path: "/v1/status", json: nil, timeout: 5)
            XCTAssertEqual(response.status, 200)
        }
    }

    func testTheClientSocketKeepsListeningThroughTransientErrorsAndStopsWhenClosed() {
        for code in [EINTR, ECONNABORTED, EMFILE, ENFILE, ENOBUFS] {
            XCTAssertTrue(ClientServer.acceptKeepsListening(code), "errno \(code)")
        }
        for code in [EBADF, EINVAL, ENOTSOCK] {
            XCTAssertFalse(ClientServer.acceptKeepsListening(code), "errno \(code) means the socket was closed")
        }
    }

    func testHarnessRaisesTheOpenFileLimitFromTheGUIDefault() {
        var limit = rlimit()
        getrlimit(RLIMIT_NOFILE, &limit)
        let saved = limit
        limit.rlim_cur = 256
        setrlimit(RLIMIT_NOFILE, &limit)
        defer {
            var restore = saved
            setrlimit(RLIMIT_NOFILE, &restore)
        }
        Harness.raiseFileLimit()
        getrlimit(RLIMIT_NOFILE, &limit)
        XCTAssertEqual(limit.rlim_cur, min(Harness.fileLimit, limit.rlim_max))
    }
}

final class HostileChunkTests: XCTestCase {
    private func read(_ raw: String) -> Result<HTTPRequest?, Error> {
        Result { try HTTPRequestReader(source: DataSource(Data(raw.utf8))).readRequest() }
    }

    func testANegativeOrOverflowingChunkSizeIsRefusedInsteadOfCrashing() {
        let head = "POST /v1/message HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"
        guard case .failure = read(head + "-1\r\nx\r\n0\r\n\r\n") else {
            return XCTFail("a negative size is refused")
        }
        guard case .failure = read(head + "1\r\nx\r\n7fffffffffffffff\r\n") else {
            return XCTFail("a size that would overflow the total is refused")
        }
        guard case let .success(request) = read(head + "3\r\nabc\r\n0\r\n\r\n") else {
            return XCTFail("a normal chunked body still reads")
        }
        XCTAssertEqual(request.map { String(decoding: $0.body, as: UTF8.self) }, "abc")
    }
}

final class QuietAgentTests: XCTestCase {
    private func pair(timeout seconds: Int) -> (Int32, Int32) {
        var fds: [Int32] = [0, 0]
        socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
        var timeout = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fds[0], SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return (fds[0], fds[1])
    }

    func testAQuietButLiveAgentIsWaitedForAndADeadOneIsNot() {
        let (reader, writer) = pair(timeout: 1)
        defer { close(reader); close(writer) }
        let source = FileDescriptorSource(fd: reader)
        var stalls = 0
        source.onStall = {
            stalls += 1
            return .keepWaiting
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) {
            _ = "late".withCString { Darwin.write(writer, $0, 4) }
        }
        var buffer: [UInt8] = []
        XCTAssertEqual(source.read(into: &buffer, maxLength: 16), 4, "the reply that came after a quiet stretch is read")
        XCTAssertGreaterThanOrEqual(stalls, 1)
        XCTAssertFalse(source.stalled)

        let (deadReader, deadWriter) = pair(timeout: 1)
        defer { close(deadReader); close(deadWriter) }
        let dead = FileDescriptorSource(fd: deadReader)
        dead.onStall = { .stop }
        XCTAssertEqual(dead.read(into: &buffer, maxLength: 16), -1)
        XCTAssertTrue(dead.stalled)
    }

    func testAQuietLiveAgentEndsTheTurnWithAnErrorInsteadOfReplayingIt() {
        let quiet = AgentLink.readFailure(HTTPParseError.malformed("closed"), stalled: true, agentAlive: true, seconds: 2400)
        XCTAssertFalse(PendingRequests.isInterruption(quiet), "replaying a turn the agent may still be running would do it twice")
        let died = AgentLink.readFailure(HTTPParseError.malformed("closed"), stalled: true, agentAlive: false, seconds: 600)
        XCTAssertTrue(PendingRequests.isInterruption(died), "an agent that died mid-turn is replayed after it restarts")
        XCTAssertTrue(PendingRequests.isInterruption(AgentLink.readFailure(HTTPParseError.malformed("closed"), stalled: false, agentAlive: true, seconds: 600)))
    }
}

final class CutOffStreamTests: XCTestCase {
    func testAStreamCutOffMidwayEndsWithAnErrorEventTheAgentRecognizes() throws {
        let event = try XCTUnwrap(UpstreamFetcher.cutOffEvent(headers: [("Content-Type", "text/event-stream; charset=utf-8")], error: URLError(.networkConnectionLost)))
        let text = String(decoding: event, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("data: {"))
        XCTAssertTrue(text.hasSuffix("\n\n"))
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.dropFirst(6).dropLast(2).utf8)) as? [String: Any])
        XCTAssertNotNil(json["error"], "OpenAI-style clients raise on an error event instead of keeping half a reply")
        XCTAssertNil(UpstreamFetcher.cutOffEvent(headers: [("Content-Type", "application/json")], error: URLError(.networkConnectionLost)), "a plain JSON body is left as it is")
    }
}
