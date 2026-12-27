@testable import IsolatedXPC
import LoomCompilerServer
@testable import LoomWidgetKit
import PlatformServices
import XCTest

class WidgetCompilerTestCase: XCTestCase {
    private final class Delegate: NSObject, NSXPCListenerDelegate {
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            XPCIsolatedHelper(.loomCompile, exit: {}) { request, _ in LoomCompileService.answer(request) }.listener(listener, shouldAcceptNewConnection: connection)
        }
    }

    private static let delegate = Delegate()
    private static let listener: NSXPCListener = {
        let listener = NSXPCListener.anonymous()
        listener.delegate = delegate
        listener.resume()
        return listener
    }()

    func useHeadlessWidgetCompiler() {
        let previous = LoomWidget.compiler
        let service = HeadlessIsolatedHelpers.service(.loomCompile) { request, _ in
            LoomCompileService.answer(request)
        }
        LoomWidget.compiler = .init(service: { service })
        addTeardownBlock { LoomWidget.compiler = previous }
    }

    override class func setUp() {
        super.setUp()
        let endpoint = listener.endpoint
        LoomWidget.compiler = LoomWidget.makeCompiler { NSXPCConnection(listenerEndpoint: endpoint) }
    }
}
