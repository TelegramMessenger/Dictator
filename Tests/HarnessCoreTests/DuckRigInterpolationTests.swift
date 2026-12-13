import Foundation
import simd
import XCTest
@testable import HarnessCore

final class DuckRigInterpolationTests: XCTestCase {
    private func fixture() throws -> DuckRig {
        var data = Data("DUCK".utf8)
        func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
            for shift in stride(from: 0, to: T.bitWidth, by: 8) {
                data.append(UInt8(truncatingIfNeeded: value >> shift))
            }
        }

        let mesh: [String: Any] = [
            "vertices": 1, "indices": 3, "positions": 0, "normals": 6, "index": 12,
            "keys": [String](),
            "submeshes": [["material": "fixture", "start": 0, "count": 3]]
        ]
        let metadata: [String: Any] = [
            "version": 1, "samples": 2, "meshes": [mesh],
            "poses": [[
                "name": "fixture",
                "projection": (0 ..< 16).map { $0.isMultiple(of: 5) ? 1 : 0 },
                "parts": [["object": "sample", "mesh": 0, "matrices": 18]]
            ]]
        ]
        let header = try JSONSerialization.data(withJSONObject: metadata)
        append(UInt32(header.count), to: &data)
        data.append(header)
        while data.count % 16 != 0 {
            data.append(0)
        }

        data.append(Data(repeating: 0, count: 18))
        let matrices: [UInt16] = [
            0x3c00, 0x0001, 0, 0x4000,
            0x7e00, 0x4000, 0, 0xc000,
            0, 0, 0x4200, 0,
            0x4200, 0x0001, 0, 0x4600,
            0x7c00, 0x4400, 0, 0x4000,
            0, 0, 0x4500, 0xc400
        ]
        for value in matrices {
            append(value, to: &data)
        }
        return try XCTUnwrap(DuckRig.parse(data))
    }

    func testInterpolatedRowsKeepTheExpectedOrderAndSpecialHalfValues() throws {
        let rig = try fixture()
        let part = rig.poses[0].parts[0]
        let middle = rig.matrix(part, at: 0.5)
        XCTAssertEqual(middle.columns.0, SIMD4(2, 0, 0, 0))
        XCTAssertEqual(middle.columns.1, SIMD4(Float(1) / 16_777_216, 3, 0, 0))
        XCTAssertEqual(middle.columns.2, SIMD4(0, 0, 4, 0))
        XCTAssertEqual(middle.columns.3, SIMD4(4, 0, -2, 1))
        XCTAssertEqual(rig.matrix(part, at: -10).columns.3, SIMD4(2, -2, 0, 1))
        XCTAssertEqual(rig.matrix(part, at: 10).columns.3, SIMD4(6, 2, -4, 1))
    }
}
