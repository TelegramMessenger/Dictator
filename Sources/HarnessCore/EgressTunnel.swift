import Foundation
import Network

final class EgressTunnel {
    static let connectWait: TimeInterval = 20
    static let noteInterval: TimeInterval = 300
    static let chunkSize = 65536

    private static let notes = TunnelNotes()

    private let host: String
    private let port: Int
    private let fd: Int32
    private let buffered: Data
    private let writer: SocketWriter
    private let log: (String) -> Void
    private let allowsLocalTargets: Bool
    private let state = TunnelState()
    private let queue = DispatchQueue(label: "agent-harness.egress-tunnel")
    private let guestQueue = DispatchQueue(label: "agent-harness.egress-tunnel.guest")

    init(host: String, port: Int, fd: Int32, buffered: Data, writer: SocketWriter, log: @escaping (String) -> Void, allowsLocalTargets: Bool) {
        self.host = host
        self.port = port
        self.fd = fd
        self.buffered = buffered
        self.writer = writer
        self.log = log
        self.allowsLocalTargets = allowsLocalTargets
    }

    static func isLocalAddress(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let address):
            return address.isLoopback || address == IPv4Address.any || address.isLinkLocal || address.isMulticast
        case .ipv6(let address):
            if let mapped = address.asIPv4 {
                return isLocalAddress(.ipv4(mapped))
            }
            return address.isLoopback || address == IPv6Address.any || address.isLinkLocal || address.isMulticast
        default:
            return false
        }
    }

    static func isPublicAddress(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let address):
            let bytes = [UInt8](address.rawValue)
            guard bytes.count == 4 else {
                return false
            }
            let (first, second, third) = (bytes[0], bytes[1], bytes[2])
            switch first {
            case 0, 10, 127:
                return false
            case 100 where second & 0xC0 == 64:
                return false
            case 169 where second == 254:
                return false
            case 172 where second & 0xF0 == 16:
                return false
            case 192 where second == 168 || (second == 0 && (third == 0 || third == 2)):
                return false
            case 198 where second & 0xFE == 18 || (second == 51 && third == 100):
                return false
            case 203 where second == 0 && third == 113:
                return false
            default:
                return first < 224
            }
        case .ipv6(let address):
            if let mapped = address.asIPv4 {
                return isPublicAddress(.ipv4(mapped))
            }
            let bytes = [UInt8](address.rawValue)
            guard bytes.count == 16, bytes[0] & 0xE0 == 0x20 else {
                return false
            }
            return !(bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8)
        default:
            return false
        }
    }

    static func isAddressLiteral(_ host: String) -> Bool {
        return IPv4Address(host) != nil || IPv6Address(host) != nil
    }

    static func refusal(host rawHost: String, port: Int, allowsLocalTargets: Bool = false) -> String? {
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        guard !host.isEmpty else {
            return "no host"
        }
        guard (1 ... 65535).contains(port) else {
            return "no such port"
        }
        guard !allowsLocalTargets else {
            return nil
        }
        if host == "localhost" || host.hasSuffix(".localhost") {
            return "that name is the Mac itself"
        }
        if let address = IPv4Address(host), isLocalAddress(.ipv4(address)) {
            return "that address is the Mac itself or a local-only address"
        }
        if let address = IPv6Address(host), isLocalAddress(.ipv6(address)) {
            return "that address is the Mac itself or a local-only address"
        }
        return nil
    }

    func run() {
        if let reason = EgressTunnel.refusal(host: host, port: port, allowsLocalTargets: allowsLocalTargets) {
            fail(reason)
            return
        }
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            fail("no such port")
            return
        }
        let parameters = NWParameters.tcp
        if !allowsLocalTargets {
            parameters.prohibitedInterfaceTypes = [.loopback]
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
        connection.stateUpdateHandler = { [state] update in
            switch update {
            case .ready:
                state.settleConnect(nil)
            case .waiting(let error):
                state.settleConnect("no route to it (\(error.localizedDescription))")
            case .failed(let error):
                state.settleConnect(error.localizedDescription)
            case .cancelled:
                state.settleConnect("cancelled")
            default:
                break
            }
        }
        connection.start(queue: queue)
        guard state.connected.wait(timeout: .now() + EgressTunnel.connectWait) == .success else {
            connection.cancel()
            fail("it didn't answer in \(Int(EgressTunnel.connectWait)) seconds")
            return
        }
        if let reason = state.connectFailure {
            connection.cancel()
            fail(reason)
            return
        }
        if !allowsLocalTargets, let path = connection.currentPath, case let .hostPort(remoteHost, _)? = path.remoteEndpoint, EgressTunnel.isLocalAddress(remoteHost) {
            connection.cancel()
            fail("that name leads to the Mac itself")
            return
        }
        if !allowsLocalTargets, !EgressTunnel.isAddressLiteral(host), let path = connection.currentPath, case let .hostPort(remoteHost, _)? = path.remoteEndpoint, !EgressTunnel.isPublicAddress(remoteHost) {
            connection.cancel()
            fail("that name resolves to a local network address")
            return
        }
        clearSocketTimeouts()
        writer.writeHead(status: 200, headers: [], contentLength: nil)
        if EgressTunnel.notes.shouldNote(host, interval: EgressTunnel.noteInterval) {
            log("the VM's connection to \(host):\(port) goes through the Mac because its own network didn't reach it")
        }
        splice(connection)
        connection.cancel()
    }

    private func fail(_ reason: String) {
        writer.respondJSON(status: 502, ["error": reason])
    }

    private func clearSocketTimeouts() {
        var none = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &none, socklen_t(MemoryLayout<timeval>.size))
    }

    private func splice(_ connection: NWConnection) {
        receive(from: connection)
        if !buffered.isEmpty, !send(buffered, on: connection) {
            stop(connection)
            return
        }
        let source = FileDescriptorSource(fd: fd)
        var chunk: [UInt8] = []
        var guestFinished = false
        while !state.isStopped {
            let count = source.read(into: &chunk, maxLength: EgressTunnel.chunkSize)
            if count < 0 {
                stop(connection)
                return
            }
            if count == 0 {
                guestFinished = true
                break
            }
            if !send(Data(chunk[0 ..< count]), on: connection) {
                stop(connection)
                return
            }
        }
        if guestFinished, !state.isStopped {
            finish(connection)
        }
        state.downstreamDone.wait()
    }

    private func receive(from connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: EgressTunnel.chunkSize) { [self] data, _, isComplete, error in
            guestQueue.async { [self] in
                if let data, !data.isEmpty {
                    writer.write(data)
                    if writer.failed {
                        stop(connection)
                        return
                    }
                }
                if error != nil {
                    stop(connection)
                    return
                }
                if isComplete {
                    Darwin.shutdown(fd, SHUT_WR)
                    state.finishDownstream()
                    return
                }
                receive(from: connection)
            }
        }
    }

    private func send(_ data: Data, on connection: NWConnection) -> Bool {
        let processed = DispatchSemaphore(value: 0)
        let failure = TunnelFlag()
        connection.send(content: data, completion: .contentProcessed { error in
            if error != nil {
                failure.raise()
            }
            processed.signal()
        })
        processed.wait()
        return !failure.isRaised
    }

    private func finish(_ connection: NWConnection) {
        let processed = DispatchSemaphore(value: 0)
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            processed.signal()
        })
        processed.wait()
    }

    private func stop(_ connection: NWConnection) {
        if state.markStopped() {
            Darwin.shutdown(fd, SHUT_RDWR)
            connection.cancel()
        }
        state.finishDownstream()
    }
}

private final class TunnelFlag {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool {
        lock.lock()
        defer { lock.unlock() }
        return raised
    }

    func raise() {
        lock.lock()
        raised = true
        lock.unlock()
    }
}

private final class TunnelState {
    let connected = DispatchSemaphore(value: 0)
    let downstreamDone = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var failure: String?
    private var connectSettled = false
    private var stopped = false
    private var downstreamFinished = false

    var connectFailure: String? {
        lock.lock()
        defer { lock.unlock() }
        return failure
    }

    var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func settleConnect(_ reason: String?) {
        lock.lock()
        let first = !connectSettled
        connectSettled = true
        if first {
            failure = reason
        }
        lock.unlock()
        if first {
            connected.signal()
        }
    }

    func markStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let first = !stopped
        stopped = true
        return first
    }

    func finishDownstream() {
        lock.lock()
        let first = !downstreamFinished
        downstreamFinished = true
        lock.unlock()
        if first {
            downstreamDone.signal()
        }
    }
}

private final class TunnelNotes {
    private let lock = NSLock()
    private var noted: [String: Date] = [:]

    func shouldNote(_ host: String, interval: TimeInterval) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = Date()
        let key = host.lowercased()
        if let last = noted[key], now.timeIntervalSince(last) < interval {
            return false
        }
        if noted.count > 256 {
            noted = noted.filter { now.timeIntervalSince($0.value) < interval }
        }
        noted[key] = now
        return true
    }
}
