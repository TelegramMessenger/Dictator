import Foundation

enum TestTCP {
    static func freePort() -> Int {
        guard let socket = SocketPort(tcpPort: 0) else {
            return 9
        }
        defer { socket.invalidate() }
        let address = [UInt8](socket.address)
        guard address.count > 3 else {
            return 9
        }
        return Int(address[2]) << 8 | Int(address[3])
    }

    static func connects(_ port: Int) -> Bool {
        var input: InputStream?
        var output: OutputStream?
        Stream.getStreamsToHost(withName: "127.0.0.1", port: port, inputStream: &input, outputStream: &output)
        guard let output else {
            return false
        }
        output.schedule(in: .current, forMode: .default)
        output.open()
        defer {
            output.close()
            input?.close()
        }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            switch output.streamStatus {
            case .open, .writing:
                return true
            case .error, .closed, .atEnd:
                return false
            default:
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
        }
        return false
    }

    static func status(port: Int, path: String, token: String?) -> Int? {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!, timeoutInterval: 5)
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let done = DispatchSemaphore(value: 0)
        var status: Int?
        URLSession(configuration: .ephemeral).dataTask(with: request) { _, response, _ in
            status = (response as? HTTPURLResponse)?.statusCode
            done.signal()
        }.resume()
        done.wait()
        return status
    }
}
