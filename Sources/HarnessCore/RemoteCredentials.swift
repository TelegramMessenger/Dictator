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
        self.init(read: { try secrets.get(account: $0) }, write: { try secrets.set(account: $0, value: $1) })
    }

    public func load() throws -> (agentKey: String, proxyToken: String) {
        lock.lock()
        defer { lock.unlock() }
        return (try value(RemoteCredentials.agentKeyAccount), try value(RemoteCredentials.proxyTokenAccount))
    }

    private func value(_ account: String) throws -> String {
        if let existing = try read(account), !existing.isEmpty {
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

    public static let remoteProfile = "dictator"

    public static func setupLines(agentKey: String, proxyToken: String, agentPort: Int) -> [String] {
        let profile = "hermes -p \(remoteProfile) config set"
        return [
            "hermes profile create \(remoteProfile)",
            "\(profile) API_SERVER_KEY \(agentKey)",
            "\(profile) API_SERVER_HOST 127.0.0.1",
            "\(profile) API_SERVER_PORT \(agentPort)",
            "\(profile) gateway.standalone true",
            "\(profile) kanban.dispatch_in_gateway false",
            "\(profile) model.provider custom",
            "\(profile) model.default \(remoteProfile)",
            "\(profile) model.base_url \(GuestScripts.guestProxyURL)/llm/v1",
            "\(profile) model.api_key \(proxyToken)",
            "hermes -p \(remoteProfile) gateway start"
        ]
    }
}
