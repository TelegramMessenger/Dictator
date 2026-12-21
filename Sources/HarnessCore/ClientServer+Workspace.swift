import Foundation

extension ClientServer {
    func handleWorkspace(_ request: HTTPRequest, writer: SocketWriter) -> Bool {
        let account = clientAccount(request)
        let store = accountMemories?.store(chat: account.owner)
        let memory = store?.memory ?? self.memory
        let deepMemory = store?.deep ?? self.deepMemory
        let appUsage = store?.usage ?? self.appUsage
        switch (request.method, request.path) {
        case ("GET", "/v1/tasks"):
            guard let tasks else {
                writer.respondJSON(status: 404, ["error": "background tasks are not available"])
                return true
            }
            lazy var formatter = ISO8601DateFormatter()
            writer.respondJSON(status: 200, ["tasks": tasks.all.filter { account.owns($0.chat) }.reversed().map { task -> [String: Any] in
                var json = task.json(using: formatter)
                json["chat"] = task.chat
                return json
            }])
        case ("POST", "/v1/tasks/start"):
            guard let tasks,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let title = object["title"] as? String, let prompt = object["prompt"] as? String,
                  let chat = object["chat"] as? String, !chat.isEmpty else {
                writer.respondJSON(status: 400, ["error": "expected {\"title\", \"prompt\", \"chat\"}"])
                return true
            }
            guard account.owns(chat) else {
                writer.respondJSON(status: 400, ["error": "task chat belongs to another account"])
                return true
            }
            switch tasks.start(title: title, prompt: String(prompt.prefix(BackgroundTasks.maxAppPrompt)), chat: chat) {
            case let .success(task):
                writer.respondJSON(status: 200, ["ok": true, "task": task.json])
            case let .failure(error):
                writer.respondJSON(status: 409, ["error": error.message])
            }
        case ("POST", "/v1/tasks/detail"):
            guard let tasks,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <task>}"])
                return true
            }
            guard let task = tasks.task(id: id), account.owns(task.chat) else {
                writer.respondJSON(status: 404, ["error": "no background task #\(id)"])
                return true
            }
            writer.respondJSON(status: 200, ["task": task.detailJSON])
        case ("POST", "/v1/tasks/stop"), ("POST", "/v1/tasks/remove"), ("POST", "/v1/tasks/retry"):
            guard let tasks,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <task>}"])
                return true
            }
            guard let task = tasks.task(id: id), account.owns(task.chat) else {
                writer.respondJSON(status: 404, ["error": "unknown background task"])
                return true
            }
            if request.path.hasSuffix("/retry") {
                switch tasks.retry(id: id) {
                case let .success(task):
                    writer.respondJSON(status: 200, ["ok": true, "task": task.json])
                case let .failure(error):
                    writer.respondJSON(status: 409, ["error": error.message])
                }
                return true
            }
            if request.path.hasSuffix("/remove") {
                writer.respondJSON(status: tasks.remove(id: id) ? 200 : 404, ["ok": true])
                return true
            }
            switch tasks.stop(id: id) {
            case let .success(task):
                writer.respondJSON(status: 200, ["ok": true, "task": task.json])
            case let .failure(error):
                writer.respondJSON(status: 409, ["error": error.message])
            }
        case ("GET", "/v1/automations"):
            writer.respondJSON(status: automations == nil ? 404 : 200, ["automations": (automations?.all ?? []).filter { account.owns($0.reportTo) }.map(\.json)])
        case ("POST", "/v1/automations/remove"), ("POST", "/v1/automations/pause"):
            guard let automations,
                  let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
                  let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <automation>}"])
                return true
            }
            guard automations.all.contains(where: { $0.id == id && account.owns($0.reportTo) }) else {
                writer.respondJSON(status: 404, ["error": "unknown automation"])
                return true
            }
            let control: Automations.Control = request.path.hasSuffix("/remove") ? .remove : .setPaused(object["paused"] as? Bool ?? true)
            switch automations.apply(control, id: id) {
            case .success:
                writer.respondJSON(status: 200, ["ok": true])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("GET", "/v1/plugins"):
            writer.respondJSON(status: integrations == nil ? 404 : 200, ["plugins": (integrations?.all ?? []).map { $0.json(installed: integrations?.installedAt($0.id), storedSecrets: []) }])
        case ("GET", "/v1/model"):
            writer.respondJSON(status: 200, hooks.modelInfo())
        case ("GET", "/v1/models"):
            switch hooks.models() {
            case let .success(models):
                writer.respondJSON(status: 200, ["models": models])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/model"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"model\"?, \"effort\"?}"])
                return true
            }
            switch hooks.setModel(object["model"] as? String, object["effort"] as? String, object["provider"] as? String) {
            case let .success(value):
                var info = hooks.modelInfo()
                info["model"] = value.model
                info["effort"] = value.effort
                writer.respondJSON(status: 200, info)
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("POST", "/v1/plugins/install"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = object["id"] as? String else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\"}"])
                return true
            }
            switch hooks.installPlugin(id) {
            case .success:
                writer.respondJSON(status: 200, ["ok": true])
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
            }
        case ("GET", "/v1/agents"):
            lazy var formatter = ISO8601DateFormatter()
            writer.respondJSON(status: agents == nil ? 404 : 200, ["agents": (agents?.visible ?? []).map { agentJSON($0, account: account, using: formatter) }])
        case ("POST", "/v1/agents"):
            guard let agents, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"name\": ..., \"instructions\": ...}"])
                return true
            }
            let avatar: AgentAvatar?
            switch AgentAvatar.parse(object["avatar"]) {
            case let .success(value):
                avatar = value
            case let .failure(error):
                writer.respondJSON(status: 422, ["error": error.message])
                return true
            }
            let result = (object["id"] as? NSNumber).map { agents.update(id: $0.intValue, name: object["name"] as? String, instructions: object["instructions"] as? String, speed: object["speed"] as? String, avatar: avatar) } ?? agents.create(name: object["name"] as? String ?? "", instructions: object["instructions"] as? String ?? "", speed: object["speed"] as? String, avatar: avatar)
            switch result {
            case let .success(agent):
                writer.respondJSON(status: 200, ["ok": true, "agent": agentJSON(agent, account: account)])
            case let .failure(error):
                writer.respondJSON(status: error == CustomAgents.saveFailure ? 500 : 422, ["error": error.message])
            }
        case ("POST", "/v1/agents/remove"):
            guard let agents, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <agent>}"])
                return true
            }
            do {
                guard let removal = try agents.removeWithCleanup(id: id, automations: automations, appHooks: appHooks, groups: groups) else {
                    writer.respondJSON(status: 404, ["error": "no agent #\(id)"])
                    return true
                }
                goals?.forget(agent: id)
                writer.respondJSON(status: 200, ["ok": true, "removed": removal.json])
            } catch {
                writer.respondJSON(status: 500, ["error": CustomAgents.saveFailure.message])
            }
        case ("GET", "/v1/memory"):
            guard let memory else {
                writer.respondJSON(status: 404, ["error": "memory is not available"])
                return true
            }
            var reply: [String: Any] = ["memories": MemoryItem.json(for: memory.all), "learnUsage": appUsage?.isEnabled ?? false]
            if let deepMemory, deepMemory.isInstalled {
                reply["deep"] = deepMemory.status(memory: memory).json.merging(["paused": deepMemory.isPaused]) { $1 }
            }
            writer.respondJSON(status: 200, reply)
        case ("GET", "/v1/memory/deep"):
            guard let deepMemory, deepMemory.isInstalled else {
                writer.respondJSON(status: 404, ["error": "deep memory is not installed"])
                return true
            }
            let lines = URLComponents(string: request.target)?.queryItems?.first { $0.name == "lines" }?.value.flatMap(Int.init) ?? 200
            writer.respondJSON(status: 200, deepMemory.diagnostics(logLines: lines))
        case ("GET", "/v1/memory/recall"):
            guard let deepMemory, deepMemory.isInstalled else {
                writer.respondJSON(status: 404, ["error": "deep memory is not installed"])
                return true
            }
            guard let query = URLComponents(string: request.target)?.queryItems?.first(where: { $0.name == "q" })?.value, !query.isEmpty else {
                writer.respondJSON(status: 400, ["error": "give q"])
                return true
            }
            let items = URLComponents(string: request.target)?.queryItems ?? []
            if let raw = items.first(where: { $0.name == "options" })?.value {
                let options = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
                let started = Date()
                let traced = deepMemory.recallTrace(query, options: options)
                let seconds = Date().timeIntervalSince(started)
                switch traced {
                case let .success(object):
                    writer.respondJSON(status: 200, ["seconds": seconds, "count": (object["results"] as? [Any])?.count ?? 0, "trace": object["trace"] ?? NSNull()])
                case let .failure(error):
                    writer.respondJSON(status: 502, ["seconds": seconds, "error": error.message])
                }
                return true
            }
            let started = Date()
            let result = deepMemory.recall(query, budget: "low", maxTokens: 600, timeout: DeepMemory.recallTimeout)
            let seconds = Date().timeIntervalSince(started)
            switch result {
            case let .success(found):
                writer.respondJSON(status: 200, ["seconds": seconds, "found": found.map(\.json), "fast": seconds <= DeepMemory.contextTimeout])
            case let .failure(error):
                writer.respondJSON(status: 502, ["seconds": seconds, "error": error.message])
            }
        case ("POST", "/v1/memory/settings"):
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] else {
                writer.respondJSON(status: 400, ["error": "expected {\"learnUsage\": true|false, \"deep\": true|false}"])
                return true
            }
            if let learn = object["learnUsage"] as? Bool, let appUsage, case let .failure(error) = appUsage.setEnabled(learn) {
                writer.respondJSON(status: 500, ["error": error.message, "learnUsage": appUsage.isEnabled])
                return true
            }
            if let deep = object["deep"] as? Bool, let deepMemory {
                deepMemory.setPaused(!deep)
            }
            writer.respondJSON(status: 200, ["ok": true, "learnUsage": appUsage?.isEnabled ?? false, "deep": deepMemory.map { $0.isInstalled && !$0.isPaused } ?? false])
        case ("POST", "/v1/usage"):
            guard let appUsage else {
                writer.respondJSON(status: 404, ["error": "usage learning is not available"])
                return true
            }
            guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let raw = object["events"] as? [[String: Any]] else {
                writer.respondJSON(status: 400, ["error": "expected {\"events\": [{\"kind\": \"chat\"|\"feature\", \"name\": \"…\", \"type\": \"group\", \"at\": <unix seconds>}]}"])
                return true
            }
            let events = raw.prefix(500).compactMap { entry -> UsageEvent? in
                guard let kind = (entry["kind"] as? String).flatMap(UsageEvent.Kind.init(rawValue:)), let name = entry["name"] as? String, let at = (entry["at"] as? NSNumber)?.doubleValue else {
                    return nil
                }
                return UsageEvent(kind: kind, name: name, type: entry["type"] as? String, date: Date(timeIntervalSince1970: at))
            }
            let recorded = appUsage.record(events)
            writer.respondJSON(status: 200, ["ok": true, "recorded": recorded, "learnUsage": appUsage.isEnabled])
        case ("POST", "/v1/memory/forget"):
            guard let memory, let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let id = (object["id"] as? NSNumber)?.intValue else {
                writer.respondJSON(status: 400, ["error": "expected {\"id\": <memory id>}"])
                return true
            }
            switch memory.forgetItem(id: id) {
            case .success(true):
                journal.log("memory", "forgot #\(id) from a client")
                writer.respondJSON(status: 200, ["ok": true])
            case .success(false):
                writer.respondJSON(status: 404, ["error": "no memory #\(id)"])
            case let .failure(error):
                writer.respondJSON(status: 500, ["error": error.message])
            }
        default:
            return false
        }
        return true
    }
}

struct ClientAccount {
    let owner: String?
    let fallback: String?

    func owns(_ key: String?) -> Bool {
        guard let owner else { return true }
        return TaskToolHandler.sameAccount(key ?? fallback, owner)
    }
}

extension ClientServer {
    func clientAccount(_ request: HTTPRequest) -> ClientAccount {
        let fallback = memory?.bindDefaultAccount(nil)
        return ClientAccount(owner: request.header("X-Telegram-Account") ?? fallback, fallback: fallback)
    }

    func routines(of agent: Int, account: ClientAccount) -> [[String: Any]] {
        let owned = (automations?.all ?? []).filter { $0.agent == agent && account.owns($0.reportTo) }.map { $0.json.merging(["type": $0.kind.rawValue]) { $1 } }
        return owned + (appHooks?.all ?? []).filter { $0.agent == agent && account.owns($0.reportTo) }.map { $0.json.merging(["type": "hook"]) { $1 } }
    }

    func agentJSON(_ agent: CustomAgent, account: ClientAccount, using formatter: ISO8601DateFormatter = ISO8601DateFormatter()) -> [String: Any] {
        let count = (automations?.all ?? []).filter { $0.agent == agent.id && account.owns($0.reportTo) }.count + (appHooks?.all ?? []).filter { $0.agent == agent.id && account.owns($0.reportTo) }.count
        return agent.json(using: formatter).merging(["routines": count]) { $1 }
    }
}

extension ClientServer {
    static let titlePrompt = "You name chats in a Telegram assistant's chat list. Reply with only a title of 2 to 5 words that captures what the user wants, in the language of their message. Use sentence case. No quotes, no emoji, no trailing period."

    static func titleRequest(text: String, reply: String?) -> String {
        var request = "User's first message:\n" + String(text.prefix(1500))
        if let reply = reply?.trimmingCharacters(in: .whitespacesAndNewlines), !reply.isEmpty {
            request += "\n\nAssistant's reply:\n" + String(reply.prefix(600))
        }
        return request
    }

    static func cleanTitle(_ raw: String) -> String? {
        var title = raw.components(separatedBy: .newlines).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        title = title.trimmingCharacters(in: .whitespaces)
        if title.lowercased().hasPrefix("title:") {
            title = String(title.dropFirst(6))
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”«»*#`.").union(.whitespaces))
        guard !title.isEmpty else {
            return nil
        }
        return title.count > 48 ? String(title.prefix(47)).trimmingCharacters(in: .whitespaces) + "…" : title
    }
}
