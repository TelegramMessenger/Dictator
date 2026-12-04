import Foundation

final class RemoteProxyListener {
    let path: String
    private let proxy: ProxyServer
    private let token: String
    private let lock = NSLock()
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?

    init(proxy: ProxyServer, token: String, path: String) throws {
        self.proxy = proxy
        self.token = token
        self.path = path
        let fd = try ClientServer.listen(path: path)
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK)
        self.fd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue.global(qos: .userInitiated))
        source.setEventHandler { [weak self] in
            self?.drain()
        }
        source.resume()
        self.source = source
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        let source = self.source
        let fd = self.fd
        self.source = nil
        self.fd = -1
        lock.unlock()
        source?.cancel()
        if fd >= 0 {
            close(fd)
            unlink(path)
        }
    }

    private func drain() {
        while true {
            lock.lock()
            let fd = self.fd
            lock.unlock()
            guard fd >= 0 else {
                return
            }
            let accepted = accept(fd, nil, nil)
            guard accepted >= 0 else {
                return
            }
            var noSignal: Int32 = 1
            setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(accepted, F_SETFL, fcntl(accepted, F_GETFL, 0) & ~O_NONBLOCK)
            proxy.accept(fd: accepted, remoteToken: token)
        }
    }
}

enum RemoteAgentTransport {
    static func connect(path: String) throws -> Int32 {
        let fd = try UnixSocketClient.connect(path: path)
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }
}
