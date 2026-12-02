import XCTest
@testable import HarnessCore

final class DuckRigTests: XCTestCase {
    func testMatrixInterpolationPreservesAxesAndClampsSamples() throws {
        let metadata: [String: Any] = [
            "version": 1,
            "samples": 2,
            "meshes": [[
                "vertices": 3,
                "indices": 3,
                "keys": [String](),
                "positions": 0,
                "normals": 18,
                "index": 36,
                "submeshes": [["material": "sample", "start": 0, "count": 3]]
            ]],
            "poses": [[
                "name": "sample",
                "projection": Array(repeating: 0.0, count: 16),
                "parts": [["object": "sample", "mesh": 0, "matrices": 42]]
            ]]
        ]
        let header = try JSONSerialization.data(withJSONObject: metadata)
        var data = Data("DUCK".utf8)
        var headerSize = UInt32(header.count).littleEndian
        withUnsafeBytes(of: &headerSize) { data.append(contentsOf: $0) }
        data.append(header)
        data.append(Data(count: (16 - data.count % 16) % 16))
        data.append(Data(count: 42))
        let samples: [Float16] = [
            1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
            3, 6, 9, 12, 15, 18, 21, 24, 27, 30, 33, 36
        ]
        for sample in samples {
            var bits = sample.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
        }

        let rig = try XCTUnwrap(DuckRig.parse(data))
        let part = try XCTUnwrap(rig.poses.first?.parts.first)
        let midpoint = rig.matrix(part, at: 0.5)
        XCTAssertEqual(midpoint.columns.0, SIMD4<Float>(2, 10, 18, 0))
        XCTAssertEqual(midpoint.columns.1, SIMD4<Float>(4, 12, 20, 0))
        XCTAssertEqual(midpoint.columns.2, SIMD4<Float>(6, 14, 22, 0))
        XCTAssertEqual(midpoint.columns.3, SIMD4<Float>(8, 16, 24, 1))
        XCTAssertEqual(rig.matrix(part, at: -1).columns.3, SIMD4<Float>(4, 8, 12, 1))
        XCTAssertEqual(rig.matrix(part, at: 3).columns.3, SIMD4<Float>(12, 24, 36, 1))
    }
}
