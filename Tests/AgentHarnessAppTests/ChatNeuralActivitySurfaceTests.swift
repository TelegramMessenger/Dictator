import AppKit
import PlatformServices
import XCTest
@testable import AgentHarnessApp

final class ChatNeuralWindowVisibilityTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let first = FakeWindow(), second = FakeWindow()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        Platform.install(Platform.headless(windows: windows))
        for window in [first, second] {
            windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        }
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    func testAnimationFollowsOcclusionAndIgnoresFocus() {
        let surface = ChatNeuralActivitySurface()
        XCTAssertFalse(surface.isAnimating)
        surface.setPlaying(true, in: first)
        XCTAssertTrue(surface.isAnimating)

        var trace: [Bool] = []
        func step(_ change: (inout PlatformWindowState) -> Void) {
            windows.update(first, change)
            trace.append(surface.isAnimating)
        }
        step { $0.isKey = false }
        step { $0.isMinimized = true; $0.isVisible = false }
        step { $0.isMinimized = false }
        step { $0.isVisible = true }
        XCTAssertEqual(trace, [true, false, false, true])

        surface.setPlaying(false, in: first)
        XCTAssertFalse(surface.isAnimating)
        step { $0.isVisible = false }
        step { $0.isVisible = true }
        XCTAssertEqual(trace.suffix(2), [false, false])
    }

    func testRebindingAndDetachingIgnoreTheOldWindow() {
        let surface = ChatNeuralActivitySurface()
        surface.setPlaying(true, in: first)
        surface.setPlaying(true, in: first)
        XCTAssertEqual(windows.observationCount, 1)

        surface.setPlaying(true, in: second)
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(windows.observationCount(of: second), 1)
        windows.update(first) { $0.isVisible = false }
        XCTAssertTrue(surface.isAnimating)
        windows.update(second) { $0.isVisible = false }
        XCTAssertFalse(surface.isAnimating)
        windows.update(first) { $0.isVisible = true }
        XCTAssertFalse(surface.isAnimating)

        surface.setPlaying(true, in: nil)
        surface.setPlaying(true, in: nil)
        windows.update(second) { $0.isVisible = true }
        XCTAssertFalse(surface.isAnimating)
        XCTAssertEqual(windows.observationCount, 0)
    }

    func testClosingAndReleasingLeaveNoObservation() {
        var surface: ChatNeuralActivitySurface? = ChatNeuralActivitySurface()
        surface?.setPlaying(true, in: first)
        windows.close(first)
        XCTAssertEqual(surface?.isAnimating, false)
        surface = nil
        XCTAssertEqual(windows.observationCount, 0)
    }
}

final class ChatNeuralRenderingTests: XCTestCase {
    func testTheAppLinksTheMacServices() {
        XCTAssertFalse(Platform.isHeadless)
    }

    func testAWideGamutTintKeepsItsSpace() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let tint = ChatNeuralTint(try XCTUnwrap(CGColor(colorSpace: space, components: [0.5, 0.25, 0.125, 0.5])), space: space)
        XCTAssertEqual(tint.space, space)
        XCTAssertEqual(tint.components, [0.5, 0.25, 0.125, 0.5])
    }

    func testActivityPublishesTheCurrentCropAndScaleOnResize() throws {
        let surface = ChatNeuralActivitySurface()
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let color = try XCTUnwrap(CGColor(colorSpace: space, components: [0.25, 0.5, 1, 1]))
        for size in [CGSize(width: 32, height: 20), CGSize(width: 24, height: 32)] {
            surface.update(size: size, scale: 2, tint: color, space: space)
            surface.canvas.contents = nil
            surface.flush()
            let image = try XCTUnwrap(surface.canvas.contents.map { $0 as! CGImage })
            XCTAssertEqual(image.width, Int(size.width) * 2)
            XCTAssertEqual(image.height, Int(size.height) * 2)
            XCTAssertEqual(surface.canvas.frame, CGRect(origin: .zero, size: size))
            XCTAssertEqual(surface.canvas.contentsScale, 2)
        }
    }
}
