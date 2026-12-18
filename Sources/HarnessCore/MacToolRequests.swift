import Foundation

final class MacToolRequests {
    static let sessionParameter = "_macToolSession"

    struct Owner: Equatable {
        let session: String
        let server: String
        let tool: String
    }

    private final class Request {
        let id = UUID().uuidString
        let owner: Owner
        var waiting = true
        var progress: ToolProgressUpdate?
        var reply: ToolReply?
        var collected = false

        init(owner: Owner) {
            self.owner = owner
        }
    }

    private let condition = NSCondition()
    private var requests: [String: Request] = [:]

    func start(_ call: MacMCPServers.Call, prompt: MacConfirmation, owner: Owner, confirm: @escaping (MacConfirmation) -> Bool, lockdown: @escaping () -> Bool) -> ToolReply {
        let request = Request(owner: owner)
        condition.lock()
        defer { condition.unlock() }
        if requests.count >= 64, let collected = requests.first(where: { $0.value.collected }) {
            requests.removeValue(forKey: collected.key)
        }
        guard requests.count < 64 else { return .fail("Too many outstanding Mac tool requests. Collect their results first.") }
        requests[request.id] = request
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let reply: ToolReply
            if !confirm(prompt) {
                reply = .fail(call.declined().message)
            } else if lockdown() {
                reply = .fail(LockdownPolicy.refusal(service: "macmcp", tool: "call_mac_tool"))
            } else {
                condition.withLock { request.waiting = false }
                reply = Self.perform {
                    try call.execute { [self] update in
                        condition.withLock {
                            request.progress = update
                            condition.broadcast()
                        }
                    }
                }
            }
            condition.withLock {
                request.reply = reply
                condition.broadcast()
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 600) { [weak self, id = request.id] in
                guard let self else { return }
                condition.withLock { _ = self.requests.removeValue(forKey: id) }
            }
        }
        let reply = result(request)
        if request.reply != nil {
            requests.removeValue(forKey: request.id)
        }
        return reply
    }

    func status(_ id: String, owner: Owner) -> ToolReply {
        condition.lock()
        defer { condition.unlock() }
        guard let request = requests[id], request.owner == owner else {
            return Self.refusal(MacMCPServers.LookupFailure(status: "unknown_request", description: "No such Mac tool request for this conversation and tool."))
        }
        let reply = result(request)
        request.collected = request.reply != nil
        return reply
    }

    private func result(_ request: Request) -> ToolReply {
        let until = Date().addingTimeInterval(1)
        while request.reply == nil, Date() < until {
            if let progress = request.progress {
                request.progress = nil
                condition.unlock()
                ToolProgress.report(MCPProgress.tools, progress)
                condition.lock()
            } else if !condition.wait(until: until) {
                break
            }
        }
        if let reply = request.reply { return reply }
        let message = request.waiting ? "Waiting for the user's confirmation on the Mac." : "The approved Mac tool is running."
        return .pending(["request": request.id, "awaiting_approval": request.waiting, "message": message + " Check this request with call_mac_tool using the same server, tool and the returned request id."])
    }

    static func perform(_ run: () throws -> String) -> ToolReply {
        do {
            return .ok(try run())
        } catch let error as MacMCPServers.LookupFailure {
            return refusal(error)
        } catch {
            return .fail(String(describing: error))
        }
    }

    static func refusal(_ error: MacMCPServers.LookupFailure) -> ToolReply {
        ToolReply(body: ["ok": false, "error": error.description, "mac_tool_status": error.status])
    }
}
