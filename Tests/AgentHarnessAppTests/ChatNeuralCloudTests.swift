import Foundation
import XCTest
@testable import AgentHarnessApp

private struct Frame {
    let counts: [Int]
    let rows: [SIMD4<Float>]

    init(_ bytes: [UInt8]) {
        let words = stride(from: 0, to: bytes.count, by: 4).map { start in
            (0 ..< 4).reduce(UInt32(0)) { $0 | UInt32(bytes[start + $1]) << ($1 * 8) }
        }
        let numbers = words.dropFirst(13).map { Float(bitPattern: $0) }
        counts = words.prefix(13).map { Int($0) }
        rows = stride(from: 0, to: numbers.count, by: 4).map { SIMD4(numbers[$0], numbers[$0 + 1], numbers[$0 + 2], numbers[$0 + 3]) }
    }

    private func section(_ index: Int) -> [SIMD4<Float>] {
        let start = counts.prefix(index).reduce(0, +)
        return Array(rows[start ..< start + counts[index]])
    }

    var particles: [SIMD4<Float>] { section(0) }
    var segments: [SIMD4<Float>] { section(1) }
    var core: SIMD4<Float> { section(8)[0] }

    static func bytes(core: SIMD4<Float>? = nil) -> [UInt8] {
        let counts = (0 ..< 13).map { UInt32($0 == 8 && core != nil ? 1 : 0) }
        let row = core.map { core in core.indices.map { core[$0].bitPattern } } ?? []
        return (counts + row).flatMap { word in (0 ..< 4).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } }
    }
}

final class ChatNeuralCloudTests: XCTestCase {
    private let size = CGSize(width: 200, height: 120)

    private func frame(_ cloud: ChatNeuralCloud, from start: Double = 0, to end: Double) -> Frame {
        var time = start
        while time < end {
            cloud.step(to: time, size: size)
            time += 1.0 / 60
        }
        cloud.step(to: end, size: size)
        return Frame(cloud.frame(time: end, size: size))
    }

    private func assertFinite(_ frame: Frame, line: UInt = #line) {
        XCTAssertFalse(frame.rows.isEmpty, line: line)
        XCTAssertTrue(frame.rows.allSatisfy { ($0.x + $0.y + $0.z + $0.w).isFinite }, line: line)
        XCTAssertEqual(frame.counts[1], frame.counts[2], line: line)
        XCTAssertEqual(frame.counts[3], frame.counts[4], line: line)
        XCTAssertEqual(frame.counts[5], frame.counts[6], line: line)
    }

    func testTheSameSeedGivesTheSameFrames() {
        let first = frame(ChatNeuralCloud(seed: 7), to: 3), second = frame(ChatNeuralCloud(seed: 7), to: 3), other = frame(ChatNeuralCloud(seed: 8), to: 3)
        XCTAssertEqual(first.particles, second.particles)
        XCTAssertEqual(first.segments, second.segments)
        XCTAssertNotEqual(first.segments, other.segments)
        assertFinite(first)
    }

    func testAnIdleCloudStaysInsideItsView() {
        let cloud = ChatNeuralCloud(seed: 1)
        let frame = frame(cloud, to: 5)
        XCTAssertFalse(frame.particles.isEmpty)
        XCTAssertTrue(frame.particles.allSatisfy { $0.x > 0 && $0.x < 200 && $0.y > 0 && $0.y < 120 })
        XCTAssertEqual(frame.core.x, 100)
        XCTAssertEqual(frame.core.y, 60)
        XCTAssertFalse(cloud.engaged)
    }

    func testTheAnchorMovesTheCloud() {
        let cloud = ChatNeuralCloud(seed: 1)
        cloud.anchor = CGPoint(x: 30, y: 40)
        let frame = frame(cloud, to: 1)
        XCTAssertEqual(frame.core.x, 30)
        XCTAssertEqual(frame.core.y, 40)
    }

    func testGrabNeedsAViewAndAPointOnTheCloud() throws {
        let cloud = ChatNeuralCloud(seed: 3)
        _ = frame(cloud, to: 1)
        XCTAssertFalse(cloud.grab(at: CGPoint(x: 100, y: 60), time: 1, size: .zero))
        XCTAssertFalse(cloud.engaged)
        XCTAssertNil(cloud.drag(to: CGPoint(x: 120, y: 60), size: size))
        XCTAssertTrue(cloud.grab(at: CGPoint(x: 100, y: 60), time: 1, size: size))
        XCTAssertTrue(cloud.engaged)
        let short = cloud.drag(to: CGPoint(x: 105, y: 60), size: size), long = cloud.drag(to: CGPoint(x: 120, y: 60), size: size)
        XCTAssertLessThan(try XCTUnwrap(short), try XCTUnwrap(long))
    }

    func testPullingTooFarBurstsOnceAndTheCloudReturns() {
        let cloud = ChatNeuralCloud(seed: 3)
        _ = frame(cloud, to: 1)
        XCTAssertTrue(cloud.grab(at: CGPoint(x: 100, y: 60), time: 1, size: size))
        _ = cloud.drag(to: CGPoint(x: 4000, y: 60), size: size)
        assertFinite(frame(cloud, from: 1, to: 1.6))
        cloud.release(at: 1.6)
        assertFinite(frame(cloud, from: 1.6, to: 2.2))
        XCTAssertEqual(cloud.bursts, 1)
        assertFinite(frame(cloud, from: 2.2, to: 14))
        XCTAssertEqual(cloud.bursts, 1)
        XCTAssertFalse(cloud.engaged)
    }

    func testAPauseDoesNotBreakTheSimulation() {
        let cloud = ChatNeuralCloud(seed: 9)
        _ = frame(cloud, to: 1)
        cloud.step(to: 5000, size: size)
        assertFinite(Frame(cloud.frame(time: 5000, size: size)))
    }
}

final class ChatNeuralPainterTests: XCTestCase {
    private let color = [0.2, 0.4, 0.8, 0.5]

    func testEmptyFrameAndPremultipliedCorePixel() throws {
        let painter = ChatNeuralPainter()
        let size = CGSize(width: 1, height: 1)
        let empty = painter.draw(Frame.bytes(), components: color, size: size, scale: 1)
        XCTAssertEqual(empty.pixels, [0, 0, 0, 0])
        XCTAssertEqual(empty.rect, CGRect(origin: .zero, size: size))
        let largeEmpty = painter.draw(Frame.bytes(), components: color, size: CGSize(width: 200, height: 200), scale: 1)
        XCTAssertNil(largeEmpty.pixels)
        XCTAssertEqual(largeEmpty.rect, .zero)
        let core = painter.draw(Frame.bytes(core: SIMD4(0.5, 0.5, 1, 1)), components: color, size: size, scale: 1)
        XCTAssertEqual(core.pixels, [66, 33, 17, 83])
        XCTAssertEqual(core.rect, CGRect(origin: .zero, size: size))
    }

    func testBufferReuseDoesNotLeakPreviousFrame() throws {
        let painter = ChatNeuralPainter()
        let size = CGSize(width: 240, height: 160)
        let cloud = ChatNeuralCloud(seed: 71)
        cloud.step(to: 0, size: size)
        cloud.step(to: 1, size: size)
        let frame = cloud.frame(time: 1, size: size)
        let large = painter.draw(frame, components: color, size: size, scale: 2)
        XCTAssertNotNil(large.pixels)
        let small = Frame.bytes(core: SIMD4(12, 12, 3, 0.8)), little = CGSize(width: 24, height: 24)
        let actual = painter.draw(small, components: color, size: little, scale: 1)
        let expected = ChatNeuralPainter().draw(small, components: color, size: little, scale: 1)
        XCTAssertEqual(actual.rect, expected.rect)
        XCTAssertEqual(try XCTUnwrap(actual.pixels), try XCTUnwrap(expected.pixels))
        XCTAssertEqual(painter.draw(frame, components: color, size: size, scale: 2).pixels, large.pixels)
    }
}
