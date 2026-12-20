import Foundation

extension ClientServer {
    func loopCommand(_ input: CommandInput) -> String {
        guard let loops else {
            return CoreL10n.tr("loopCommands.loops.aren.t.available.in.this.mode")
        }
        guard let chat = input.chat else {
            return CoreL10n.tr("loopCommands.loop.works.in.an.ai.chat.in.telegram")
        }
        let agent = input.agent.flatMap { agents?.find($0) }
        if input.agent != nil, agent == nil {
            return CoreL10n.tr("loopCommands.this.agent.was.removed")
        }
        switch LoopCommand.parse(input.rest) {
        case let .start(prompt, interval, note):
            switch loops.start(chat: chat, agent: agent?.id, session: agent?.session(in: chat) ?? chat, prompt: prompt, interval: interval) {
            case let .success(loop):
                var lines = [CoreL10n.tr("loopCommands.loop.started", CoreL10n.argument(loop.id), CoreL10n.argument(loop.paceText), CoreL10n.argument(loop.title))]
                if let note {
                    lines.append(note)
                }
                lines.append(loop.pace == .selfPaced ? CoreL10n.tr("loopCommands.the.first.run.starts.now.and.after.each") : CoreL10n.tr("loopCommands.the.first.run.starts.now.only.news.is"))
                lines.append(CoreL10n.tr("loopCommands.stop.it.with.loop.stop.it.ends.by", CoreL10n.argument(loop.id)))
                return lines.joined(separator: "\n")
            case let .failure(error):
                return error.localizedMessage
            }
        case .list:
            return ClientServer.loopList(loops.loops(chat: chat), running: loops.isRunning, now: Date())
        case let .stop(id):
            let current = loops.loops(chat: chat)
            guard let target = id ?? (current.count == 1 ? current.first?.id : nil) else {
                return current.isEmpty ? CoreL10n.tr("loopCommands.no.loops.run.in.this.chat") : CoreL10n.tr("loopCommands.which.one") + ClientServer.loopList(current, running: loops.isRunning, now: Date()) + CoreL10n.tr("loopCommands.use.loop.stop.id.or.loop.stop.all")
            }
            let result = loops.stopLoops(chat: chat, id: target)
            guard let stopped = result.stopped.first else {
                return CoreL10n.tr("loopCommands.there.is.no.loop.in.this.chat", CoreL10n.argument(target)) + ClientServer.loopList(current, running: loops.isRunning, now: Date())
            }
            guard result.saved else { return CoreL10n.tr("chatLoops.stopNotSaved") }
            return CoreL10n.tr("loopCommands.loop.stopped", CoreL10n.argument(stopped.id), CoreL10n.argument(stopped.title))
        case .stopAll:
            let result = loops.stopLoops(chat: chat, id: nil)
            guard !result.stopped.isEmpty else { return CoreL10n.tr("loopCommands.no.loops.run.in.this.chat") }
            guard result.saved else { return CoreL10n.tr("chatLoops.stopNotSaved") }
            return CoreL10n.tr("loopCommands.stopped", result.stopped.count)
        case let .invalid(message):
            return message + "\n\n" + LoopCommand.usage
        }
    }

    static func loopList(_ loops: [ChatLoop], running: (Int) -> Bool, now: Date) -> String {
        guard !loops.isEmpty else {
            return CoreL10n.tr("loopCommands.no.loops.run.in.this.chat.prefix") + LoopCommand.usage
        }
        let lines = loops.map { loop -> String in
            let next = running(loop.id) ? CoreL10n.tr("loopCommands.running.now") : "next " + ClientServer.relative(loop.nextRun, now: now)
            let checked = loop.quiet > 0 ? CoreL10n.tr("loopCommands.nothing.new", CoreL10n.argument(loop.quiet)) : ""
            return CoreL10n.tr("loopCommands.ran", CoreL10n.argument(loop.id), CoreL10n.argument(loop.paceText), CoreL10n.argument(loop.title), CoreL10n.argument(next), CoreL10n.argument(loop.runs), CoreL10n.argument(checked))
        }
        return ([CoreL10n.tr("loopCommands.loops.in.this.chat")] + lines).joined(separator: "\n")
    }

    static func relative(_ date: Date, now: Date) -> String {
        let seconds = Int(date.timeIntervalSince(now).rounded())
        if seconds <= 0 {
            return CoreL10n.tr("loopCommands.any.moment")
        }
        if seconds < 60 {
            return "in \(seconds) s" //TODOLANG
        }
        if seconds < 3600 {
            return "in \((seconds + 59) / 60) min" //TODOLANG
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? "in \(hours) h" : "in \(hours) h \(minutes) min" //TODOLANG
    }

    func handleLoops(_ request: HTTPRequest, writer: SocketWriter) {
        guard let loops else {
            writer.respondJSON(status: 404, ["error": "loops are not available"])
            return
        }
        if request.method == "GET" {
            let chat = request.query.flatMap { URLComponents(string: "?" + $0)?.queryItems?.first(where: { $0.name == "chat" })?.value }.flatMap(ClientServer.chatId)
            guard let chat else {
                writer.respondJSON(status: 400, ["error": "expected ?chat=<id>"])
                return
            }
            writer.respondJSON(status: 200, ["loops": loops.json(chat: chat)])
            return
        }
        guard let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any], let chat = ClientServer.chatId(object["chat"]) else {
            writer.respondJSON(status: 400, ["error": "expected {\"chat\": <id>, \"id\": <loop> or \"all\": true}"])
            return
        }
        let all = object["all"] as? Bool == true
        let id = (object["id"] as? NSNumber)?.intValue
        guard all || id != nil else {
            writer.respondJSON(status: 400, ["error": "expected \"id\" or \"all\""])
            return
        }
        let result = loops.stopLoops(chat: chat, id: all ? nil : id)
        let stopped = result.stopped.map(\.id)
        guard result.saved else {
            writer.respondJSON(status: 500, ["stopped": stopped, "error": CoreL10n.tr("chatLoops.stopNotSaved")])
            return
        }
        writer.respondJSON(status: 200, ["stopped": stopped])
    }
}
