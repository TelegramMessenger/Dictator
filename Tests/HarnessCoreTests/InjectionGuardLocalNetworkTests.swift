import XCTest
@testable import HarnessCore

final class InjectionGuardLocalNetworkTests: XCTestCase {
    func testLocalNetworkAddressesAreRecognizedInEveryRange() {
        for host in ["0.0.0.0", "0.255.255.255", "10.0.0.5", "10.255.255.255", "100.64.0.1", "100.127.255.255", "127.0.0.1", "127.8.9.10", "169.254.169.254", "172.16.0.1", "172.31.255.255", "192.0.0.1", "192.168.64.1", "192.168.0.1", "198.18.0.1", "198.19.255.255", "224.0.0.1", "239.255.255.250", "240.0.0.1", "255.255.255.255", "::", "::1", "fc00::1", "fd12:3456::1", "fe80::1", "febf::1", "ff02::1", "::ffff:10.0.0.5", "::ffff:192.168.64.1", "::ffff:169.254.169.254", "::ffff:127.0.0.1", "::ffff:a00:5"] {
            XCTAssertTrue(InjectionGuard.isLocalNetworkAddress(host), host)
        }
    }

    func testPublicAddressesAndNamesAreNotLocalNetworkAddresses() {
        for host in ["8.8.8.8", "93.184.216.34", "9.255.255.255", "11.0.0.1", "100.63.255.255", "100.128.0.1", "172.15.255.255", "172.32.0.1", "192.0.1.1", "192.167.0.1", "192.169.0.1", "198.17.255.255", "198.20.0.1", "223.255.255.255", "2606:4700::1111", "fec0::1", "::ffff:8.8.8.8", "::ffff:93.184.216.34", "example.com", "localhost", "1.2.3", "1.2.3.4.5", "256.1.1.1", "1.2.3.-4", "", "10.0.0.5.example.com"] {
            XCTAssertFalse(InjectionGuard.isLocalNetworkAddress(host), host)
        }
    }

    func makeGuardian() -> (guardian: InjectionGuard, asked: () -> [String]) {
        let guardian = InjectionGuard()
        let lock = NSLock()
        var asked: [String] = []
        guardian.ask = { approval in
            lock.withLock { asked.append(approval.kind + ":" + approval.key) }
            return false
        }
        return (guardian, { lock.withLock { asked } })
    }

    func testLocalNetworkHostsAskEvenWhenNothingIsRunningOrTainted() {
        let (guardian, asked) = makeGuardian()
        for host in ["192.168.64.1", "10.0.0.5", "169.254.169.254", "100.64.0.1", "fe80::1", "::ffff:10.0.0.5"] {
            XCTAssertFalse(guardian.egress(host: host, port: 443, dns: false, running: []), host)
        }
        XCTAssertEqual(asked(), ["network:192.168.64.1", "network:10.0.0.5", "network:169.254.169.254", "network:100.64.0.1", "network:fe80::1", "network:::ffff:10.0.0.5"])
    }

    func testLocalNetworkHostsAskForTheOnlyRunningSession() {
        let (guardian, asked) = makeGuardian()
        XCTAssertFalse(guardian.egress(host: "192.168.64.1", port: 80, dns: false, running: ["owner-chat"]))
        XCTAssertFalse(guardian.egress(host: "10.0.0.5", port: 80, dns: false, running: ["owner-chat"], process: EgressProcess(window: "", label: "curl")))
        XCTAssertEqual(asked(), ["network:192.168.64.1", "network:10.0.0.5"])
    }

    func testAnApprovedLocalNetworkHostIsAllowed() {
        let guardian = InjectionGuard()
        var asked: [String] = []
        guardian.ask = { approval in
            asked.append(approval.key)
            return true
        }
        XCTAssertTrue(guardian.egress(host: "192.168.64.1", port: 443, dns: false, running: []))
        XCTAssertEqual(asked, ["192.168.64.1"])
    }

    func testPublicHostsAreStillAllowedWithoutAskingWhenNothingIsTainted() {
        let (guardian, asked) = makeGuardian()
        XCTAssertTrue(guardian.egress(host: "example.com", port: 443, dns: false, running: []))
        XCTAssertTrue(guardian.egress(host: "93.184.216.34", port: 443, dns: false, running: []))
        XCTAssertTrue(guardian.egress(host: "127.0.0.1", port: 8080, dns: false, running: []))
        XCTAssertEqual(asked(), [])
    }
}
