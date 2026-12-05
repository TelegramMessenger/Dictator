import Foundation

public struct PhoneCallRequest: Equatable {
    public var to: String
    public var task: String
    public var firstSentence: String
    public var language: String?
    public var voice: String?
    public var maxMinutes: Int
    public var from: String?

    public init(to: String, task: String, firstSentence: String, language: String? = nil, voice: String? = nil, maxMinutes: Int, from: String? = nil) {
        self.to = to
        self.task = task
        self.firstSentence = firstSentence
        self.language = language
        self.voice = voice
        self.maxMinutes = maxMinutes
        self.from = from
    }
}

public struct PhoneCallLine: Equatable {
    public let speaker: String
    public let text: String
}

public struct PhoneCallState: Equatable {
    public var id: String
    public var status: String
    public var completed: Bool
    public var minutes: Double?
    public var lines: [PhoneCallLine]
    public var transcript: String
    public var summary: String?
    public var price: Double?
    public var answeredBy: String?
    public var error: String?

    public init(id: String, status: String, completed: Bool, minutes: Double? = nil, lines: [PhoneCallLine] = [], transcript: String = "", summary: String? = nil, price: Double? = nil, answeredBy: String? = nil, error: String? = nil) {
        self.id = id
        self.status = status
        self.completed = completed
        self.minutes = minutes
        self.lines = lines
        self.transcript = transcript
        self.summary = summary
        self.price = price
        self.answeredBy = answeredBy
        self.error = error
    }

    public static let finalStatuses: Set<String> = ["completed", "failed", "busy", "no-answer", "canceled", "cancelled", "ended", "error"]

    public var isFinal: Bool {
        return completed || PhoneCallState.finalStatuses.contains(status.lowercased())
    }
}

public protocol PhoneCallProvider {
    var id: String { get }
    var title: String { get }
    var keyPage: String { get }
    var numbersPage: String { get }
    var priceNote: String { get }
    func validate(key: String) -> Result<String, HarnessFailure>
    func start(_ request: PhoneCallRequest, key: String) -> Result<String, HarnessFailure>
    func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure>
    func stop(id: String, key: String) -> Result<Void, HarnessFailure>
}

public struct BlandProvider: PhoneCallProvider {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    public let id = "bland"
    public let title = "Bland AI"
    public let keyPage = "https://app.bland.ai/dashboard/settings"
    public let numbersPage = "https://app.bland.ai/dashboard/phone-numbers"
    public var priceNote: String { CoreL10n.tr("phone.price") }

    static let base = "https://api.bland.ai/v1"

    private let fetch: Fetch

    public init(fetch: Fetch? = nil) {
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
    }

    func request(_ method: String, _ path: String, key: String, body: [String: Any]? = nil) -> URLRequest? {
        guard let url = URL(string: BlandProvider.base + path) else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    static func startBody(_ request: PhoneCallRequest) -> [String: Any] {
        var body: [String: Any] = [
            "phone_number": request.to,
            "task": request.task,
            "first_sentence": request.firstSentence,
            "max_duration": request.maxMinutes,
            "wait_for_greeting": true,
            "record": false
        ]
        if let language = request.language, !language.isEmpty {
            body["language"] = language
        }
        if let voice = request.voice, !voice.isEmpty {
            body["voice"] = voice
        }
        if let from = request.from, !from.isEmpty {
            body["from"] = from
        }
        return body
    }

    private func send(_ request: URLRequest?) -> Result<[String: Any], HarnessFailure> {
        guard let request else {
            return .failure(HarnessFailure("bad Bland request"))
        }
        guard let response = fetch(request) else {
            return .failure(HarnessFailure(CoreL10n.message("phone.unreachable")))
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard response.status == 200 || response.status == 201 else {
            if response.status == 401 || response.status == 403 {
                return .failure(HarnessFailure(CoreL10n.message("phone.keyRejected")))
            }
            return .failure(HarnessFailure(CoreL10n.message("phone.response", response.status, BlandProvider.errorText(object))))
        }
        if (object["status"] as? String)?.lowercased() == "error" {
            return .failure(HarnessFailure("Bland AI: \(BlandProvider.errorText(object))"))
        }
        return .success(object)
    }

    static func errorText(_ object: [String: Any]) -> String {
        if let message = object["message"] as? String, !message.isEmpty {
            return message
        }
        if let errors = object["errors"] as? [Any], !errors.isEmpty {
            return errors.map { item -> String in
                if let text = item as? String {
                    return text
                }
                if let item = item as? [String: Any] {
                    return item["message"] as? String ?? item["error"] as? String ?? "\(item)"
                }
                return "\(item)"
            }.joined(separator: "; ")
        }
        return "unknown error"
    }

    public func validate(key: String) -> Result<String, HarnessFailure> {
        return send(request("GET", "/me", key: key)).map { object in
            let balance = ((object["billing"] as? [String: Any])?["current_balance"] as? NSNumber)?.doubleValue
            return balance.map { CoreL10n.tr("phone.balance", $0) } ?? CoreL10n.tr("phone.active")
        }
    }

    public func start(_ call: PhoneCallRequest, key: String) -> Result<String, HarnessFailure> {
        return send(request("POST", "/calls", key: key, body: BlandProvider.startBody(call))).flatMap { object in
            guard let id = object["call_id"] as? String, !id.isEmpty else {
                return .failure(HarnessFailure("Bland AI didn't return a call id: \(BlandProvider.errorText(object))"))
            }
            return .success(id)
        }
    }

    public func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("GET", "/calls/" + encoded, key: key)).map { BlandProvider.parseState($0, id: id) }
    }

    static func parseState(_ object: [String: Any], id: String) -> PhoneCallState {
        let lines = (object["transcripts"] as? [[String: Any]] ?? []).compactMap { item -> PhoneCallLine? in
            guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            let user = item["user"] as? String ?? ""
            guard user != "agent-action" && user != "robot" else {
                return nil
            }
            return PhoneCallLine(speaker: user == "assistant" ? CoreL10n.tr("phone.speaker.ai") : CoreL10n.tr("phone.speaker.other"), text: text)
        }
        let transcript = (object["concatenated_transcript"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return PhoneCallState(
            id: object["call_id"] as? String ?? id,
            status: (object["status"] as? String) ?? (object["queue_status"] as? String) ?? "unknown",
            completed: object["completed"] as? Bool ?? false,
            minutes: (object["call_length"] as? NSNumber)?.doubleValue,
            lines: lines,
            transcript: transcript.isEmpty ? lines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n") : transcript,
            summary: (object["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            price: (object["price"] as? NSNumber)?.doubleValue,
            answeredBy: object["answered_by"] as? String,
            error: (object["error_message"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    public func stop(id: String, key: String) -> Result<Void, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("POST", "/calls/\(encoded)/stop", key: key)).map { _ in () }
    }
}

public struct SpekoProvider: PhoneCallProvider {
    public typealias Fetch = (URLRequest) -> (status: Int, body: Data)?

    public let id = "speko"
    public let title = "Speko"
    public let keyPage = "https://platform.speko.ai/agents/keys"
    public let numbersPage = "https://platform.speko.ai/agents/phone-numbers"
    public var priceNote: String { CoreL10n.tr("phone.speko.price") }

    static let base = "https://api.speko.dev/v1"

    /// Speko writes the report (summary, cost, who answered) a few seconds after the call ends.
    static let reportWait: TimeInterval = 45

    private let fetch: Fetch
    private let now: () -> Date

    public init(fetch: Fetch? = nil, now: @escaping () -> Date = Date.init) {
        self.fetch = fetch ?? LLMKeyValidator.urlSessionFetch
        self.now = now
    }

    func request(_ method: String, _ path: String, key: String, body: [String: Any]? = nil) -> URLRequest? {
        guard let url = URL(string: SpekoProvider.base + path) else {
            return nil
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        return request
    }

    static func language(_ raw: String?) -> String {
        let text = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = text.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let first = parts.first, first.count == 2, first.allSatisfy(\.isLetter) else {
            return text.isEmpty ? "en" : text
        }
        guard parts.count == 2, parts[1].count == 2, parts[1].allSatisfy(\.isLetter) else {
            return first.lowercased()
        }
        return first.lowercased() + "-" + parts[1].uppercased()
    }

    static func startBody(_ request: PhoneCallRequest) -> [String: Any] {
        var body: [String: Any] = [
            "to": request.to,
            "systemPrompt": request.task,
            "firstMessage": request.firstSentence,
            "intent": ["language": SpekoProvider.language(request.language)],
            // Speko's cap counts from dialing, so ringing gets a minute on top of the talk time.
            "maxDurationSeconds": request.maxMinutes * 60 + 60,
            "metadata": ["source": "dictator"]
        ]
        if let voice = request.voice, !voice.isEmpty {
            body["voice"] = voice
        }
        if let from = request.from, !from.isEmpty {
            body["from"] = from
        }
        return body
    }

    private func send(_ request: URLRequest?) -> Result<[String: Any], HarnessFailure> {
        guard let request else {
            return .failure(HarnessFailure("bad Speko request"))
        }
        return read(fetch(request))
    }

    private func read(_ response: (status: Int, body: Data)?) -> Result<[String: Any], HarnessFailure> {
        guard let response else {
            return .failure(HarnessFailure(CoreL10n.message("phone.speko.unreachable")))
        }
        let object = (try? JSONSerialization.jsonObject(with: response.body)) as? [String: Any] ?? [:]
        guard (200 ..< 300).contains(response.status) else {
            if response.status == 401 {
                return .failure(HarnessFailure(CoreL10n.message("phone.speko.keyRejected")))
            }
            return .failure(HarnessFailure(CoreL10n.message("phone.speko.response", response.status, SpekoProvider.errorText(object))))
        }
        return .success(object)
    }

    static func errorText(_ object: [String: Any]) -> String {
        let nested = object["error"] as? [String: Any]
        var text = (object["error"] as? String) ?? (nested?["message"] as? String) ?? (object["message"] as? String) ?? ""
        if text.isEmpty {
            text = "unknown error"
        }
        if let code = (object["code"] as? String) ?? (nested?["code"] as? String), !code.isEmpty {
            text += " (\(code))"
        }
        if let link = object["topUpUrl"] as? String, !link.isEmpty {
            text += " " + link
        }
        return text
    }

    public func validate(key: String) -> Result<String, HarnessFailure> {
        return send(request("GET", "/credits/balance", key: key)).map { object in
            let balance = (object["balanceUsd"] as? NSNumber)?.doubleValue
            return balance.map { CoreL10n.tr("phone.speko.balance", $0) } ?? CoreL10n.tr("phone.speko.active")
        }
    }

    public func start(_ call: PhoneCallRequest, key: String) -> Result<String, HarnessFailure> {
        // One key for both tries: a retry after a lost answer returns the call already placed instead of dialing twice.
        var start = request("POST", "/sessions/phone", key: key, body: SpekoProvider.startBody(call))
        start?.setValue(UUID().uuidString, forHTTPHeaderField: "Idempotency-Key")
        var answer = start.flatMap(fetch)
        if start != nil, answer == nil {
            answer = start.flatMap(fetch)
        }
        return read(answer).flatMap { object in
            guard let id = object["sessionId"] as? String, !id.isEmpty else {
                return .failure(HarnessFailure("Speko didn't return a session id: \(SpekoProvider.errorText(object))"))
            }
            return .success(id)
        }
    }

    public func state(id: String, key: String) -> Result<PhoneCallState, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("GET", "/calls/" + encoded, key: key)).map { SpekoProvider.parseState($0, id: id, now: now()) }
    }

    static func status(_ raw: String, reason: String?, report: [String: Any]?) -> String {
        switch raw {
        case "created":
            return "queued"
        case "connecting":
            return "ringing"
        case "active":
            return "in-progress"
        case "ended", "failed":
            // A busy or declined line closes as failed, a ring-out as ended; the reason and the SIP code say which.
            let code = (report?["sip_code"] as? NSNumber)?.intValue
            if reason == "sip_busy" || code == 486 || code == 600 {
                return "busy"
            }
            if raw == "failed" {
                return raw
            }
            let unreached = ["no_answer", "not_connected", "no_response"].contains(report?["contact"] as? String ?? "")
            return reason == "sip_no_answer" || unreached ? "no-answer" : "completed"
        default:
            return raw
        }
    }

    private static let stamps: [ISO8601DateFormatter] = ([[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] as [ISO8601DateFormatter.Options]).map { options in
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = options
        return formatter
    }

    /// The call is over for Dictator once the report is there, or once Speko had `reportWait` to write it.
    static func settled(_ object: [String: Any], now: Date) -> Bool {
        if object["report"] is [String: Any] {
            return true
        }
        guard let text = object["ended_at"] as? String, let ended = stamps.lazy.compactMap({ $0.date(from: text) }).first else {
            return true
        }
        return now.timeIntervalSince(ended) >= reportWait
    }

    static func parseState(_ object: [String: Any], id: String, now: Date = Date()) -> PhoneCallState {
        let report = object["report"] as? [String: Any]
        let entries = (object["transcript"] as? [String: Any])?["entries"] as? [[String: Any]] ?? []
        let lines = entries.compactMap { entry -> PhoneCallLine? in
            guard let text = (entry["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            switch entry["source"] as? String {
            case "agent":
                return PhoneCallLine(speaker: CoreL10n.tr("phone.speaker.ai"), text: text)
            case "user":
                return PhoneCallLine(speaker: CoreL10n.tr("phone.speaker.other"), text: text)
            default:
                return nil
            }
        }
        let raw = (object["status"] as? String) ?? "unknown"
        let voicemail = report?["voicemail"] as? [String: Any]
        let cost = (report?["cost_micro_usd"] as? String).flatMap(Double.init) ?? (report?["cost_micro_usd"] as? NSNumber)?.doubleValue
        let reason = (object["end_reason"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let settled = SpekoProvider.settled(object, now: now)
        // A final status ends the wait, so an answered call stays in progress until its report is there.
        let outcome = SpekoProvider.status(raw, reason: reason, report: report)
        let status = outcome == "completed" && !settled ? "in-progress" : outcome
        return PhoneCallState(
            id: object["id"] as? String ?? id,
            status: status,
            completed: raw == "failed" || (raw == "ended" && settled),
            minutes: (object["duration_seconds"] as? NSNumber).map { $0.doubleValue / 60 },
            lines: lines,
            transcript: lines.map { "\($0.speaker): \($0.text)" }.joined(separator: "\n"),
            summary: (report?["summary"] as? String).flatMap { $0.isEmpty ? nil : $0 },
            price: cost.map { $0 / 1_000_000 },
            answeredBy: voicemail?["detected"] as? Bool == true ? "voicemail" : voicemail?["amd_verdict"] as? String,
            error: status == "failed" ? reason : nil
        )
    }

    public func stop(id: String, key: String) -> Result<Void, HarnessFailure> {
        guard let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return .failure(HarnessFailure("bad call id"))
        }
        return send(request("POST", "/calls/\(encoded)/end", key: key)).map { _ in () }
    }
}
