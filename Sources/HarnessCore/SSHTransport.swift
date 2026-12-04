import Foundation

enum SSHPath {
    static let openSSH = "/usr/bin/ssh"
}

enum SSHProfileDiscovery {
    static let maxIncludeDepth = 8

    static func aliases(configFile: String? = nil, home: String = SSHProfileDiscovery.defaultHome) -> [String] {
        var visited: Set<String> = []
        var seen: Set<String> = []
        var aliases: [String] = []
        let path = configFile?.isEmpty == false ? configFile! : "\(home)/.ssh/config"
        parse(path: path, home: home, depth: 0, visited: &visited, seen: &seen, aliases: &aliases)
        return aliases
    }

    static var defaultHome: String {
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    private static func parse(path: String, home: String, depth: Int, visited: inout Set<String>, seen: inout Set<String>, aliases: inout [String]) {
        let identity = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        guard depth < maxIncludeDepth, visited.insert(identity).inserted, let source = try? String(contentsOfFile: path, encoding: .utf8) else {
            return
        }
        for rawLine in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let tokens = tokens(of: String(rawLine))
            guard let keyword = tokens.first?.lowercased() else {
                continue
            }
            switch keyword {
            case "host":
                for pattern in tokens.dropFirst() where !pattern.hasPrefix("!") && !pattern.contains("*") && !pattern.contains("?") && !seen.contains(pattern) {
                    seen.insert(pattern)
                    aliases.append(pattern)
                }
            case "include":
                for pattern in tokens.dropFirst() {
                    for included in expand(pattern: pattern, home: home) {
                        parse(path: included, home: home, depth: depth + 1, visited: &visited, seen: &seen, aliases: &aliases)
                    }
                }
            default:
                break
            }
        }
    }

    static func tokens(of line: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var started = false
        var quote: Character?
        for character in line {
            if quote != nil {
                if character == quote {
                    quote = nil
                } else {
                    current.append(character)
                }
            } else if character == "\"" || character == "'" {
                quote = character
                started = true
            } else if character == "#" {
                break
            } else if character == " " || character == "\t" || (character == "=" && (tokens.isEmpty || (tokens.count == 1 && !started))) {
                if started {
                    tokens.append(current)
                    current = ""
                    started = false
                }
            } else {
                current.append(character)
                started = true
            }
        }
        if started {
            tokens.append(current)
        }
        return tokens
    }

    static func expand(pattern: String, home: String) -> [String] {
        var pattern = pattern
        if pattern.hasPrefix("~/") {
            pattern = home + String(pattern.dropFirst())
        } else if pattern == "~" {
            pattern = home
        }
        let candidate = pattern.hasPrefix("/") ? pattern : home + "/.ssh/" + pattern
        let directory = (candidate as NSString).deletingLastPathComponent
        let name = (candidate as NSString).lastPathComponent
        guard name.contains("*") || name.contains("?") else {
            return FileManager.default.fileExists(atPath: candidate) ? [candidate] : []
        }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return []
        }
        return entries.sorted().filter { entry in
            var isDirectory: ObjCBool = false
            return !entry.hasPrefix(".") && fnmatch(name, entry, 0) == 0
                && FileManager.default.fileExists(atPath: directory + "/" + entry, isDirectory: &isDirectory) && !isDirectory.boolValue
        }.map { directory + "/" + $0 }
    }
}

struct SSHResolvedProfile: Equatable {
    var hostname = ""
    var user = ""
    var port = 22
    var identityFiles: [String] = []
    var strictHostKeyChecking = "ask"
}

enum SSHProfileResolver {
    enum ResolverError: Error, CustomStringConvertible {
        case failed(String)

        var description: String {
            switch self {
            case let .failed(message): return "ssh -G failed: \(message)"
            }
        }
    }

    static let timeout: TimeInterval = 5

    static func resolve(alias: String, configFile: String?, options: [String] = []) throws -> SSHResolvedProfile {
        var arguments = options
        if let configFile, !configFile.isEmpty {
            arguments += ["-F", configFile]
        }
        return try resolve(arguments: arguments + ["--", alias])
    }

    static func resolve(arguments: [String]) throws -> SSHResolvedProfile {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: SSHPath.openSSH)
        process.arguments = ["-G"] + arguments
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw ResolverError.failed(SSHTunnelLog.redacted(error.localizedDescription, hiding: []))
        }
        let collected = SSHResolverOutput()
        let drained = DispatchGroup()
        for (pipe, keep) in [(output, collected.set(output:)), (errors, collected.set(errors:))] {
            drained.enter()
            Thread.detachNewThread {
                keep(pipe.fileHandleForReading.readDataToEndOfFile())
                drained.leave()
            }
        }
        let deadline = Date().addingTimeInterval(SSHProfileResolver.timeout)
        while process.isRunning, Date() < deadline {
            usleep(20_000)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
            let killAt = Date().addingTimeInterval(1)
            while process.isRunning, Date() < killAt {
                usleep(20_000)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        guard !timedOut, drained.wait(timeout: .now() + 1) == .success else {
            throw ResolverError.failed("timed out after \(Int(SSHProfileResolver.timeout))s")
        }
        process.waitUntilExit()
        let text = String(decoding: collected.output, as: UTF8.self)
        let tail = String(decoding: collected.errors, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            throw ResolverError.failed(SSHTunnelLog.redacted(tail.isEmpty ? "exit \(process.terminationStatus)" : tail, hiding: []))
        }
        var resolved = SSHResolvedProfile()
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else {
                continue
            }
            let key = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            switch key {
            case "hostname": resolved.hostname = value
            case "user": resolved.user = value
            case "port": resolved.port = Int(value) ?? 22
            case "identityfile": resolved.identityFiles.append(value)
            case "stricthostkeychecking": resolved.strictHostKeyChecking = value.lowercased()
            default: break
            }
        }
        return resolved
    }
}

private final class SSHResolverOutput {
    private let lock = NSLock()
    private var outputData = Data()
    private var errorData = Data()

    var output: Data { lock.withLock { outputData } }
    var errors: Data { lock.withLock { errorData } }

    func set(output data: Data) { lock.withLock { outputData = data } }
    func set(errors data: Data) { lock.withLock { errorData = data } }
}

struct SSHTunnelTarget: Equatable {
    enum Mode: Equatable {
        case profile(alias: String, configFile: String)
        case manual(host: String, user: String, port: Int, identityFile: String, jump: String)
    }

    var mode: Mode

    var displayHost: String {
        switch mode {
        case let .profile(alias, _): return alias
        case let .manual(host, user, _, _, _): return user.isEmpty ? host : "\(user)@\(host)"
        }
    }

    static func from(config: HarnessConfig) throws -> SSHTunnelTarget? {
        let values = [config.sshProfile, config.sshHost, config.sshUser, config.sshJump]
        guard !values.contains(where: { $0.hasPrefix("-") }) else {
            throw HarnessError.invalidArgument(CoreL10n.tr("ssh.invalidDestination"))
        }
        switch config.sshMode {
        case .profile:
            guard !config.sshProfile.isEmpty else {
                return nil
            }
            return SSHTunnelTarget(mode: .profile(alias: config.sshProfile, configFile: config.sshConfigFile))
        case .manual:
            guard !config.sshHost.isEmpty else {
                return nil
            }
            return SSHTunnelTarget(mode: .manual(host: config.sshHost, user: config.sshUser, port: config.sshPort, identityFile: config.sshIdentityFile, jump: config.sshJump))
        }
    }
}

enum SSHTunnelCommand {
    static let hardening = [
        "-o", "ExitOnForwardFailure=yes",
        "-o", "ServerAliveInterval=30",
        "-o", "ServerAliveCountMax=3",
        "-o", "PasswordAuthentication=no",
        "-o", "ConnectTimeout=3",
        "-o", "ControlMaster=no",
        "-o", "ControlPath=none",
        "-o", "ForkAfterAuthentication=no",
    ]

    static func argv(for target: SSHTunnelTarget, agentSocket: String, remoteAgentPort: Int, proxySocket: String, remoteBindPort: Int = Int(GuestScripts.proxyPort), hostKeyPolicy: String? = nil) -> [String] {
        var arguments = ["-N"] + hardening
        if let hostKeyPolicy {
            arguments += ["-o", "StrictHostKeyChecking=\(hostKeyPolicy)"]
        }
        arguments += [
            "-o", "StreamLocalBindUnlink=yes",
            "-o", "StreamLocalBindMask=0177",
            "-L", "\(agentSocket):127.0.0.1:\(remoteAgentPort)",
            "-R", "127.0.0.1:\(remoteBindPort):\(proxySocket)",
        ]
        let destination: String
        switch target.mode {
        case let .profile(alias, configFile):
            if !configFile.isEmpty {
                arguments += ["-F", configFile]
            }
            destination = alias
        case let .manual(host, user, port, identityFile, jump):
            arguments += manualOptions(user: user, port: port, identityFile: identityFile, jump: jump)
            destination = host
        }
        return arguments + ["--", destination]
    }

    static func manualOptions(user: String, port: Int, identityFile: String, jump: String) -> [String] {
        var arguments = ["-p", String(port)]
        if !user.isEmpty {
            arguments += ["-l", user]
        }
        if !identityFile.isEmpty {
            arguments += ["-i", identityFile]
        }
        if !jump.isEmpty {
            arguments += ["-J", jump]
        }
        return arguments
    }
}

enum SSHTunnelFailureKind: String, CaseIterable {
    case auth
    case connect
    case forwarding
    case hostKey
    case unknown
}

struct SSHTunnelReport: Error, CustomStringConvertible {
    let kind: SSHTunnelFailureKind
    let displayHost: String
    let remoteBindPort: Int
    let exitStatus: Int32?
    let detail: String

    var description: String {
        return "tunnel failure (\(kind.rawValue)\(exitStatus.map { ", exit \($0)" } ?? "")): \(detail)"
    }

    var message: CoreL10n.Message {
        let key: String
        let arguments: [CVarArg]
        switch kind {
        case .auth:
            key = "tunnel.authFailed"
            arguments = [displayHost]
        case .connect:
            key = "tunnel.connectFailed"
            arguments = [displayHost]
        case .forwarding:
            key = "tunnel.forwardFailed"
            arguments = [String(remoteBindPort)]
        case .hostKey:
            key = "tunnel.hostKeyRefused"
            arguments = [displayHost]
        case .unknown:
            key = exitStatus == nil ? "tunnel.spawnFailed" : "tunnel.exited"
            arguments = []
        }
        return CoreL10n.Message(english: CoreL10n.string(key, language: "en", arguments: arguments), localized: CoreL10n.string(key, arguments: arguments))
    }
}

enum SSHTunnelFailureClassifier {
    static func classify(exitStatus: Int32, stderrTail: String) -> SSHTunnelFailureKind {
        let tail = stderrTail.lowercased()
        if tail.contains("remote host identification") || tail.contains("host key") || tail.contains("known_hosts") {
            return .hostKey
        }
        if tail.contains("remote port forwarding failed") || tail.contains("local forwarding") || tail.contains("address already in use") || tail.contains("bind:") {
            return .forwarding
        }
        if tail.contains("permission denied") || tail.contains("passphrase") || tail.contains("authentication failed") || tail.contains("publickey") || tail.contains("no supported authentication") {
            return .auth
        }
        if tail.contains("connection refused") || tail.contains("connection timed out") || tail.contains("could not resolve hostname") || tail.contains("network is unreachable") || tail.contains("no route to host") || tail.contains("port forward") {
            return .connect
        }
        return .unknown
    }
}

enum SSHTunnelLog {
    static let promptNote = "line hidden: credential prompt"
    static let noise = "TCP_NODELAY"

    static func withoutNoise(_ text: String) -> String {
        return text.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.contains(noise) }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func redacted(_ text: String, hiding secrets: [String]) -> String {
        var output = text
        for secret in secrets where !secret.isEmpty {
            output = output.replacingOccurrences(of: secret, with: "<redacted>")
        }
        return output
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let lower = line.lowercased()
                if lower.contains("passphrase") || lower.contains("enter password") || lower.contains("password:") {
                    return SSHTunnelLog.promptNote
                }
                return String(line)
            }
            .joined(separator: "\n")
    }
}

final class SSHTunnelSupervisor {
    enum SupervisorError: Error, CustomStringConvertible {
        case duplicate
        case spawn(String)

        var description: String {
            switch self {
            case .duplicate: return "the SSH tunnel is already supervised; one ssh process per remote session"
            case let .spawn(message): return "couldn't start the SSH tunnel process: \(message)"
            }
        }
    }

    enum Event {
        case failed(SSHTunnelReport)
        case reconnecting(delay: TimeInterval, attempt: Int)
    }

    static let maxBackoff: TimeInterval = 30
    static let stableAfter: TimeInterval = 30
    static let stderrKeepBytes = 8192
    static let stopGrace: TimeInterval = 2

    let target: SSHTunnelTarget
    let remoteAgentPort: Int
    let agentSocket: String
    let proxySocket: String
    let remoteBindPort: Int
    let pidFile: URL?
    var onEvent: ((Event) -> Void)?

    private let journal: Journal
    private let lock = NSLock()
    private var process: Process?
    private var stderrBuffer = Data()
    private var stopRequested = false
    private var attempt = 0
    private var startedAt: Date?
    private var hostKeyPolicy: String?
    private var writtenPIDRecord: String?

    init(target: SSHTunnelTarget, remoteAgentPort: Int, remoteBindPort: Int = Int(GuestScripts.proxyPort), agentSocket: String, proxySocket: String, pidFile: URL? = nil, journal: Journal) {
        self.target = target
        self.remoteAgentPort = remoteAgentPort
        self.remoteBindPort = remoteBindPort
        self.pidFile = pidFile
        self.agentSocket = agentSocket
        self.proxySocket = proxySocket
        self.journal = journal
    }

    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return process?.isRunning ?? false
    }

    func start() throws {
        lock.lock()
        guard process == nil, !stopRequested else {
            lock.unlock()
            throw SupervisorError.duplicate
        }
        lock.unlock()
        let tunnelArguments = SSHTunnelCommand.argv(for: target, agentSocket: agentSocket, remoteAgentPort: remoteAgentPort, proxySocket: proxySocket, remoteBindPort: remoteBindPort)
        let policy = try? SSHProfileResolver.resolve(arguments: tunnelArguments).strictHostKeyChecking
        lock.lock()
        hostKeyPolicy = policy == "ask" ? "accept-new" : nil
        lock.unlock()
        journal.log("tunnel", "the SSH tunnel forwards the agent API to \(agentSocket) and the Mac's proxy on the remote side 127.0.0.1:\(remoteBindPort)")
        try spawn()
    }

    func stop() {
        lock.lock()
        stopRequested = true
        let process = self.process
        lock.unlock()
        guard let process, process.isRunning else {
            return
        }
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + SSHTunnelSupervisor.stopGrace) {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
    }

    deinit {
        stop()
    }

    private func spawn() throws {
        lock.lock()
        defer { lock.unlock() }
        guard !stopRequested else {
            return
        }
        stderrBuffer = Data()
        let arguments = SSHTunnelCommand.argv(for: target, agentSocket: agentSocket, remoteAgentPort: remoteAgentPort, proxySocket: proxySocket, remoteBindPort: remoteBindPort, hostKeyPolicy: hostKeyPolicy)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: SSHPath.openSSH)
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            self?.record(stderr: data)
            if let line = String(decoding: data, as: UTF8.self).split(separator: "\n").first, !line.contains(SSHTunnelLog.noise) {
                self?.journal.log("tunnel", "ssh stderr: \(SSHTunnelLog.redacted(String(line), hiding: []))")
            }
        }
        process.terminationHandler = { [weak self] terminated in
            guard let self else { return }
            stderr.fileHandleForReading.readabilityHandler = nil
            let remaining = stderr.fileHandleForReading.readDataToEndOfFile()
            self.record(stderr: remaining)
            self.handleExit(of: terminated)
        }
        journal.log("tunnel", "starting the SSH tunnel: \(SSHTunnelLog.redacted(arguments.joined(separator: " "), hiding: []))")
        do {
            try process.run()
        } catch {
            stderr.fileHandleForReading.readabilityHandler = nil
            journal.log("tunnel", "spawning ssh failed: \(SSHTunnelLog.redacted(error.localizedDescription, hiding: []))")
            report(.failed(SSHTunnelReport(kind: .unknown, displayHost: target.displayHost, remoteBindPort: remoteBindPort, exitStatus: nil, detail: SSHTunnelLog.redacted(error.localizedDescription, hiding: []))))
            throw SupervisorError.spawn("\(error)")
        }
        self.process = process
        startedAt = Date()
        if let pidFile {
            let record = SSHTunnelSupervisor.pidRecord(process.processIdentifier)
            writtenPIDRecord = record
            try? Data(record.utf8).write(to: pidFile, options: .atomic)
        }
    }

    static func startTime(of pid: pid_t) -> UInt64? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    static func pidRecord(_ pid: pid_t) -> String {
        return "\(pid) \(startTime(of: pid) ?? 0)"
    }

    static func killStale(pidFile: URL) -> pid_t? {
        defer { try? FileManager.default.removeItem(at: pidFile) }
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8) else {
            return nil
        }
        let fields = text.split(whereSeparator: \.isWhitespace)
        guard fields.count == 2, let pid = pid_t(fields[0]), pid > 1, let started = UInt64(fields[1]), started > 0, startTime(of: pid) == started else {
            return nil
        }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0, String(cString: buffer) == SSHPath.openSSH else {
            return nil
        }
        kill(pid, SIGTERM)
        let deadline = Date().addingTimeInterval(stopGrace)
        while kill(pid, 0) == 0, Date() < deadline {
            usleep(50_000)
        }
        if kill(pid, 0) == 0 {
            kill(pid, SIGKILL)
        }
        return pid
    }

    private func record(stderr data: Data) {
        lock.lock()
        stderrBuffer.append(data)
        if stderrBuffer.count > SSHTunnelSupervisor.stderrKeepBytes {
            stderrBuffer.removeFirst(stderrBuffer.count - SSHTunnelSupervisor.stderrKeepBytes)
        }
        lock.unlock()
    }

    private func handleExit(of process: Process) {
        lock.lock()
        let tail = SSHTunnelLog.withoutNoise(String(decoding: stderrBuffer.suffix(2048), as: UTF8.self))
        let stopping = stopRequested
        if let startedAt, Date().timeIntervalSince(startedAt) > SSHTunnelSupervisor.stableAfter {
            attempt = 0
        }
        self.process = nil
        let ownRecord = writtenPIDRecord
        writtenPIDRecord = nil
        lock.unlock()
        if let pidFile, let ownRecord, (try? String(contentsOf: pidFile, encoding: .utf8)) == ownRecord {
            try? FileManager.default.removeItem(at: pidFile)
        }
        let kind = SSHTunnelFailureClassifier.classify(exitStatus: process.terminationStatus, stderrTail: tail)
        let detail = SSHTunnelLog.redacted(tail.isEmpty ? "no stderr" : tail, hiding: [])
        let reason = process.terminationReason == .uncaughtSignal ? " (uncaught signal \(process.terminationStatus & 0xFF))" : ""
        journal.log("tunnel", "the SSH tunnel process exited with \(process.terminationStatus)\(reason): \(detail)")
        guard !stopping else {
            return
        }
        report(.failed(SSHTunnelReport(kind: kind, displayHost: target.displayHost, remoteBindPort: remoteBindPort, exitStatus: process.terminationStatus, detail: detail)))
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        lock.lock()
        attempt += 1
        let attempt = self.attempt
        lock.unlock()
        let delay = min(TimeInterval(1 << min(attempt - 1, 5)), SSHTunnelSupervisor.maxBackoff)
        journal.log("tunnel", "reconnecting the SSH tunnel in \(Int(delay))s (attempt \(attempt))")
        report(.reconnecting(delay: delay, attempt: attempt))
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let skip = self.stopRequested || self.process != nil
            self.lock.unlock()
            guard !skip else {
                return
            }
            do {
                try self.spawn()
            } catch {
                self.scheduleReconnect()
            }
        }
    }

    private func report(_ event: Event) {
        onEvent?(event)
    }
}
