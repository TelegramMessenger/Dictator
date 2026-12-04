import Foundation
import Security

public final class RemoteCredentials {
    public static let agentKeyAccount = "remote-agent-key"
    public static let proxyTokenAccount = "remote-proxy-token"

    private let read: (String) throws -> String?
    private let write: (String, String) throws -> Void
    private let lock = NSLock()

    public init(read: @escaping (String) throws -> String?, write: @escaping (String, String) throws -> Void) {
        self.read = read
        self.write = write
    }

    public convenience init(secrets: SecretStore) {
        self.init(read: { account in
            switch secrets.read(account: account, interactive: true, owned: true) {
            case let .value(value): return value
            case .missing: return nil
            case let .unavailable(status): throw HarnessError.keychain(status)
            }
        }, write: { try secrets.setOwned(account: $0, value: $1) })
    }

    public func load() throws -> (agentKey: String, proxyToken: String) {
        lock.lock()
        defer { lock.unlock() }
        return (try value(RemoteCredentials.agentKeyAccount), try value(RemoteCredentials.proxyTokenAccount))
    }

    public func rotate() throws -> (agentKey: String, proxyToken: String) {
        lock.lock()
        defer { lock.unlock() }
        let fresh = (try RemoteCredentials.newSecret(), try RemoteCredentials.newSecret())
        let previousAgentKey = try read(RemoteCredentials.agentKeyAccount)
        try write(RemoteCredentials.agentKeyAccount, fresh.0)
        do {
            try write(RemoteCredentials.proxyTokenAccount, fresh.1)
        } catch {
            try? write(RemoteCredentials.agentKeyAccount, previousAgentKey ?? "")
            throw error
        }
        return fresh
    }

    private func value(_ account: String) throws -> String {
        if let existing = try read(account), RemoteCredentials.isWellFormed(existing) {
            return existing
        }
        let fresh = try RemoteCredentials.newSecret()
        try write(account, fresh)
        return fresh
    }

    static func newSecret() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw HarnessError.keychain(status)
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func isWellFormed(_ secret: String) -> Bool {
        return secret.utf8.count == 64 && secret.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func shellQuoted(_ value: String) -> String {
        return "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static let remoteProfile = "dictator"
    public static let proxyTokenVariable = "DICTATOR_PROXY_TOKEN"

    static func envFileLines(agentKey: String, proxyToken: String) -> [String] {
        let file = "\"$dictator_env\""
        let names = "API_SERVER_KEY|\(proxyTokenVariable)"
        return [
            "dictator_env=\"$(hermes -p \(remoteProfile) config env-path | tail -n 1)\"",
            ": >> \(file)",
            "grep -Ev '^[[:space:]]*(export[[:space:]]+)?(\(names))[[:space:]]*=' \(file) > \"$dictator_env.tmp\" || [ $? -eq 1 ]",
            "printf 'API_SERVER_KEY=%s\\n\(proxyTokenVariable)=%s\\n' \(shellQuoted(agentKey)) \(shellQuoted(proxyToken)) >> \"$dictator_env.tmp\"",
            "mv \"$dictator_env.tmp\" \(file)",
            "chmod 600 \(file)"
        ]
    }

    public static func setupLines(agentKey: String, proxyToken: String, agentPort: Int, proxyPort: Int = 8080) -> [String] {
        let profile = "hermes -p \(remoteProfile) config set"
        let proxy = "http://127.0.0.1:\(proxyPort)/llm/v1"
        let tokenReference = shellQuoted("${\(proxyTokenVariable)}")
        let routes = AgentLane.allCases.flatMap { lane -> [String] in [
            "\(profile) platforms.api_server.extra.model_routes.\(lane.route).model \(lane.route)",
            "\(profile) platforms.api_server.extra.model_routes.\(lane.route).provider custom",
            "\(profile) platforms.api_server.extra.model_routes.\(lane.route).base_url \(proxy)",
            "\(profile) platforms.api_server.extra.model_routes.\(lane.route).api_key \(tokenReference)"
        ] }
        return ["hermes profile create \(remoteProfile) || true"] + envFileLines(agentKey: agentKey, proxyToken: proxyToken) + [
            "\(profile) API_SERVER_HOST 127.0.0.1",
            "\(profile) API_SERVER_PORT \(agentPort)",
            "\(profile) gateway.standalone true",
            "\(profile) kanban.dispatch_in_gateway false",
            "\(profile) approvals.mode manual",
            "\(profile) approvals.unattended_mode deny",
            "\(profile) approvals.timeout 15",
            "\(profile) model.provider custom",
            "\(profile) model.default \(remoteProfile)",
            "\(profile) model.base_url \(proxy)",
            "\(profile) model.api_key \(tokenReference)"
        ] + routes + ["chmod 600 \"$(hermes -p \(remoteProfile) config path | tail -n 1)\"", "hermes -p \(remoteProfile) gateway restart --interrupt --detach || { nohup hermes -p \(remoteProfile) gateway run --replace </dev/null >/dev/null 2>&1 & }"]
    }

    public static func setupScript(agentKey: String, proxyToken: String, agentPort: Int, proxyPort: Int = 8080) -> String {
        let body = setupLines(agentKey: agentKey, proxyToken: proxyToken, agentPort: agentPort, proxyPort: proxyPort)
        return (["set -e", "umask 077", "{"] + body + ["} </dev/null"]).joined(separator: "\n") + "\n"
    }
}
