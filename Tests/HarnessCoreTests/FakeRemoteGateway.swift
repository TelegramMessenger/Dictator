import XCTest
@testable import HarnessCore

final class FakeRemoteGateway {
    private let lock = NSLock()
    private var received: [HTTPRequest] = []
    private var mintedRuns: [String] = []

    var healthStatus = 200
    var acceptedKey: String?
    var status = 200
    var hang = false
    var breaksOff = false
    var slowStream: TimeInterval = 0
    var sessionEchoOverride: String?

    var failing: ((HTTPRequest) -> Bool)?
    var hangs: ((HTTPRequest) -> Bool)?

    let path = "/tmp/hgw-\(UUID().uuidString.prefix(8)).sock"
    private var listener: Int32 = -1
    private var open: Set<Int32> = []
    private var stopped = false

    var requests: [HTTPRequest] {
        lock.lock()
        defer { lock.unlock() }
        return received
    }

    var runIds: [String] {
        lock.lock()
        defer { lock.unlock() }
        return mintedRuns
    }

    init() throws {
        listener = try ClientServer.listen(path: path)
        Thread.detachNewThread { [weak self] in
            self?.acceptLoop()
        }
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        stopped = true
        let listener = self.listener
        self.listener = -1
        let connections = open
        open = []
        lock.unlock()
        if listener >= 0 {
            close(listener)
            unlink(path)
        }
        for connection in connections {
            shutdown(connection, SHUT_RDWR)
            close(connection)
        }
    }

    func connect() throws -> Int32 {
        return try RemoteAgentTransport.connect(path: path)
    }

    private func acceptLoop() {
        while true {
            lock.lock()
            let listener = self.listener
            lock.unlock()
            guard listener >= 0 else {
                return
            }
            var probe = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&probe, 1, 100) > 0 else {
                continue
            }
            let fd = accept(listener, nil, nil)
            guard fd >= 0 else {
                return
            }
            DispatchQueue.global().async { [weak self] in
                self?.serve(fd)
                close(fd)
            }
        }
    }

    private func serve(_ fd: Int32) {
        lock.lock()
        open.insert(fd)
        lock.unlock()
        defer {
            lock.lock()
            open.remove(fd)
            lock.unlock()
        }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard let request = try? HTTPRequestReader(source: FileDescriptorSource(fd: fd)).readRequest() else {
            return
        }
        lock.lock()
        received.append(request)
        lock.unlock()
        respond(to: request, on: fd, with: SocketWriter(fd: fd))
    }

    private func respond(to request: HTTPRequest, on fd: Int32, with writer: SocketWriter) {
        let path = request.path
        if request.method == "GET", path == "/health" {
            writer.respondJSON(status: healthStatus, ["status": healthStatus == 200 ? "ok" : "unavailable"])
            return
        }
        if request.method == "GET", path == AgentLink.authenticatedHealthPath {
            lock.lock()
            let key = acceptedKey
            lock.unlock()
            if let key, request.header("Authorization") != "Bearer \(key)" {
                writer.respondJSON(status: 401, ["error": ["code": "gateway_auth_failed"]])
            } else {
                writer.respondJSON(status: healthStatus, ["object": "list", "data": []])
            }
            return
        }
        if request.method == "POST", path == "/v1/chat/completions" {
            chatCompletion(request, on: fd, with: writer)
            return
        }
        if request.method == "POST", path.hasPrefix("/v1/runs/"), path.hasSuffix("/stop") {
            let run = String(path.dropFirst("/v1/runs/".count).dropLast("/stop".count))
            lock.lock()
            let known = mintedRuns.contains(run)
            lock.unlock()
            if known {
                writer.respondJSON(status: 200, ["status": "stopped"])
            } else {
                writer.respondJSON(status: 409, ["error": ["message": "run_not_active", "type": "invalid_request_error", "code": "run_not_active"]])
            }
            return
        }
        if request.method == "DELETE", path.hasPrefix("/api/sessions/") {
            writer.respondJSON(status: 200, ["status": "deleted"])
            return
        }
        writer.respondJSON(status: 404, ["error": ["message": "unknown route"]])
    }

    private func chatCompletion(_ request: HTTPRequest, on fd: Int32, with writer: SocketWriter) {
        guard status == 200, failing?(request) != true else {
            writer.respondJSON(status: status == 200 ? 500 : status, ["error": ["message": "boom"]])
            return
        }
        let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any]
        let text = ((object?["messages"] as? [[String: Any]])?.last?["content"] as? String) ?? ""
        let streaming = object?["stream"] as? Bool == true
        lock.lock()
        let run = "chatcmpl-m0-\(mintedRuns.count + 1)"
        mintedRuns.append(run)
        let sessionEcho = sessionEchoOverride ?? request.header("X-Hermes-Session-Id") ?? AgentLink.derivedSessionId(text)
        let sessionKey = request.header("X-Hermes-Session-Key") ?? ""
        lock.unlock()
        let echoHeaders = [("X-Hermes-Session-Id", sessionEcho), ("X-Hermes-Session-Key", sessionKey)]
        if !streaming {
            let body = try! JSONSerialization.data(withJSONObject: ["id": run, "choices": [["message": ["role": "assistant", "content": " echo: \(text) "]]]])
            writer.writeHead(status: 200, headers: [("Content-Type", "application/json")] + echoHeaders, contentLength: body.count)
            writer.write(body)
            return
        }
        if breaksOff {
            writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream")] + echoHeaders, contentLength: 1 << 20)
            writer.write(Data("data: {\"id\":\"\(run)\",\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n".utf8))
            return
        }
        writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream")] + echoHeaders, contentLength: nil)
        writer.write(Data("data: {\"id\":\"\(run)\",\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n".utf8))
        writer.write(Data("event: hermes.tool.progress\ndata: {\"tool\":\"terminal\",\"toolCallId\":\"t1\",\"status\":\"running\",\"label\":\"listing files\"}\n\n".utf8))
        writer.write(Data("event: hermes.status\ndata: {\"kind\":\"working\",\"text\":\"thinking\"}\n\n".utf8))
        if hang || hangs?(request) == true {
            var byte: UInt8 = 0
            while Darwin.read(fd, &byte, 1) > 0 {}
            return
        }
        for piece in ["echo", ": ", text] {
            if slowStream > 0 {
                Thread.sleep(forTimeInterval: slowStream)
            }
            let chunk = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": piece]]]])
            writer.write(Data("data: ".utf8) + chunk + Data("\n\n".utf8))
        }
        writer.write(Data("data: [DONE]\n\n".utf8))
    }
}
