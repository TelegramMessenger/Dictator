import XCTest
@testable import HarnessCore

final class SpeechVoiceDownloadTests: XCTestCase {
    static let driver = #"""
import hashlib, http.server, importlib.util, json, os, socket, sys, tempfile, threading

spec = importlib.util.spec_from_file_location("speak", sys.argv[1])
speak = importlib.util.module_from_spec(spec)
spec.loader.exec_module(speak)
mode = sys.argv[2]
payload = bytes((index * 7) % 251 for index in range(300000))
digest = hashlib.sha256(payload).hexdigest()
seen = []


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *arguments):
        pass

    def do_GET(self):
        if self.path == "/resolve/voice.onnx":
            self.send_response(302)
            self.send_header("Location", "/cdn/voice.onnx")
            self.send_header("X-Linked-Size", str(len(payload)))
            self.send_header("X-Linked-ETag", '"%s"' % digest)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if mode == "limited":
            seen.append(None)
            self.send_response(429)
            self.send_header("Retry-After", "17")
            self.end_headers()
            return
        if self.path == "/resolve/missing.onnx":
            seen.append(None)
            self.send_error(404)
            return
        ranged = self.headers.get("Range")
        seen.append(ranged)
        start = int(ranged[len("bytes="):-1]) if ranged else 0
        body = payload[start:]
        if mode == "corrupt" and len(seen) == 2:
            body = bytes(len(body))
        if ranged:
            self.send_response(206)
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, len(payload) - 1, len(payload)))
        else:
            self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if len(seen) == 1:
            self.wfile.write(body[: int(len(body) * 0.998)])
            self.wfile.flush()
            self.connection.shutdown(socket.SHUT_RDWR)
            self.close_connection = True
            return
        self.wfile.write(body)


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = "http://127.0.0.1:%d/resolve/" % server.server_address[1]
folder = tempfile.mkdtemp()
pauses = []
result = {"ok": False}
try:
    if mode == "missing":
        speak.fetch(base + "missing.onnx", os.path.join(folder, "missing.onnx"), sleep=pauses.append)
    else:
        target = speak.fetch(base + "voice.onnx", os.path.join(folder, "voice.onnx"), sleep=pauses.append)
        with open(target, "rb") as handle:
            result["ok"] = handle.read() == payload
        result["leftover"] = os.path.exists(target + ".part")
except Exception as error:
    result["error"] = str(error)
result["ranges"] = seen
result["pauses"] = pauses
result["first"] = int(len(payload) * 0.998)
print(json.dumps(result))
server.shutdown()
"""#

    private func run(_ mode: String) throws -> [String: Any] {
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("speech-download-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let script = folder.appendingPathComponent("speak.py")
        let driver = folder.appendingPathComponent("driver.py")
        try HarnessPlugins.speakScript.replacingOccurrences(of: "{__VOICES__}", with: "{}").write(to: script, atomically: true, encoding: .utf8)
        try Self.driver.write(to: driver, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = ["-I", driver.path, script.path, mode]
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], String(decoding: data, as: UTF8.self))
    }

    func testATruncatedVoiceDownloadResumesFromTheBytesItGot() throws {
        let result = try run("resume")
        XCTAssertEqual(result["ok"] as? Bool, true, "\(result)")
        XCTAssertEqual(result["leftover"] as? Bool, false)
        let first = try XCTUnwrap(result["first"] as? Int)
        XCTAssertEqual(result["ranges"] as? [NSObject], [NSNull(), "bytes=\(first)-" as NSString])
        XCTAssertEqual((result["pauses"] as? [Double])?.count, 1)
    }

    func testAResumeThatDoesNotMatchTheChecksumStartsOver() throws {
        let result = try run("corrupt")
        XCTAssertEqual(result["ok"] as? Bool, true, "\(result)")
        let first = try XCTUnwrap(result["first"] as? Int)
        XCTAssertEqual(result["ranges"] as? [NSObject], [NSNull(), "bytes=\(first)-" as NSString, NSNull()])
        XCTAssertEqual(result["pauses"] as? [Double], [2, 4])
    }

    func testAMissingVoiceFailsWithoutRetrying() throws {
        let result = try run("missing")
        XCTAssertEqual(result["error"] as? String, "HTTP 404 from 127.0.0.1")
        XCTAssertEqual((result["ranges"] as? [Any])?.count, 1)
        XCTAssertEqual((result["pauses"] as? [Double])?.count, 0)
    }

    func testVoiceRateLimitHonorsRetryAfterAndReportsTheStatus() throws {
        let result = try run("limited")
        XCTAssertEqual(result["error"] as? String, "HTTP 429 from 127.0.0.1 after 6 attempts")
        XCTAssertEqual(result["pauses"] as? [Double], [17, 17, 17, 17, 30])
    }

    func testTheInstallScriptUsesTheResumingDownload() {
        let script = HarnessPlugins.speech.installScript
        XCTAssertFalse(script.contains("urlretrieve"))
        XCTAssertTrue(script.contains("fetch(url + suffix, target)"))
        XCTAssertTrue(HarnessPlugins.speech.previousSignatures.contains("e50d2011943f6a96"))
    }
}
