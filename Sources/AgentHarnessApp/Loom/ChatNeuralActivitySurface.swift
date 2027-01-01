import AppKit
import LoomUI
import PlatformServices

struct ChatNeuralTint {
    let components: [Double]
    let space: CGColorSpace

    init(_ color: CGColor, space: CGColorSpace) {
        if space.model == .rgb, let converted = Self.components(of: color, in: space) {
            components = converted
            self.space = space
        } else {
            components = Self.components(of: color, in: LoomRasterSpace.sRGB) ?? [0, 0, 0, 1]
            self.space = LoomRasterSpace.sRGB
        }
    }

    private static func components(of color: CGColor, in space: CGColorSpace) -> [Double]? {
        guard let values = color.converted(to: space, intent: .defaultIntent, options: nil)?.components, values.count == 4 else { return nil }
        return values.map { Double($0) }
    }
}

private final class ChatNeuralDriver {
    typealias Output = (image: CGImage?, rect: CGRect)

    private static let queue = DispatchQueue(label: "chat.neural.render", qos: .userInteractive)

    private let lock = NSLock()
    private let cloud = ChatNeuralCloud(seed: UInt64.random(in: 1 ... UInt64.max))
    private let painter = ChatNeuralPainter()
    private let started = PlatformClock.now - Double.random(in: 0 ... 10)
    private var tint: ChatNeuralTint?
    private var size = CGSize.zero
    private var scale: CGFloat = 2
    private var generation = 0
    private var skips = false
    private var holds = 0
    private var engaged = false
    private var pending: (output: Output, built: Int)?
    private var timer: DispatchSourceTimer?
    var isRunning: Bool { timer != nil }
    var show: ((Output) -> Void)?
    var settled: (() -> Void)?
    var burst: (() -> Void)?
    var tore: (() -> Void)?
    var landed: (() -> Void)?

    private var now: Double { PlatformClock.now - started }

    func configure(tint: ChatNeuralTint?, size: CGSize, scale: CGFloat) {
        lock.withLock {
            if tint != nil || size != self.size || scale != self.scale { generation += 1 }
            self.tint = tint ?? self.tint
            self.size = size
            self.scale = scale
        }
    }

    func setSide(_ value: CGFloat?) {
        lock.withLock { cloud.side = value.flatMap { $0 > 0 ? $0 : nil } }
    }

    func setReach(_ value: CGFloat?) {
        lock.withLock { cloud.reach = value.flatMap { $0 > 0 ? $0 : nil } }
    }

    func setAnchor(_ value: CGPoint?) {
        lock.withLock {
            cloud.anchor = value
            generation += 1
            holds = 2
        }
    }

    func setQuiet(_ value: Bool) {
        lock.withLock { cloud.quiet = value }
    }

    func excite() {
        lock.withLock { cloud.excite(at: now) }
    }

    func grab(at point: CGPoint) -> Bool {
        lock.withLock {
            let grabbed = cloud.grab(at: point, time: now, size: size)
            if grabbed { engaged = true }
            return grabbed
        }
    }

    func drag(to point: CGPoint) -> Float? {
        lock.withLock { cloud.drag(to: point, size: size) }
    }

    func release() -> Bool {
        lock.withLock {
            cloud.release(at: now)
            engaged = cloud.engaged
            return engaged
        }
    }

    func calm() {
        lock.withLock {
            cloud.calm()
            engaged = false
        }
    }

    func setRunning(_ running: Bool) {
        guard running else {
            timer?.cancel()
            timer = nil
            return
        }
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: Self.queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.draw(step: true)
        }
        timer.resume()
        self.timer = timer
    }

    func redraw() {
        Self.queue.async { [weak self] in
            self?.draw(step: false)
        }
    }

    func flush() -> Output? {
        Self.queue.sync { draw(step: false, synced: true) }
    }

    @discardableResult
    private func draw(step: Bool, synced: Bool = false) -> Output? {
        lock.lock()
        let time = now
        if synced {
            holds = 2
        }
        if step {
            let tears = cloud.tears
            let bursts = cloud.bursts
            let landings = cloud.landings
            cloud.step(to: time, size: size)
            if cloud.tears != tears, let tore {
                DispatchQueue.main.async(execute: tore)
            }
            if cloud.bursts != bursts, let burst {
                DispatchQueue.main.async(execute: burst)
            }
            if cloud.landings != landings, let landed {
                DispatchQueue.main.async(execute: landed)
            }
            if engaged, !cloud.engaged {
                engaged = false
                if let settled {
                    DispatchQueue.main.async(execute: settled)
                }
            }
            if holds > 0 {
                holds -= 1
                lock.unlock()
                return nil
            }
            if cloud.quiet, cloud.resting {
                skips.toggle()
                if skips {
                    lock.unlock()
                    return nil
                }
            }
        }
        let size = self.size
        let built = generation
        let frame = cloud.frame(time: time, size: size)
        let tint = self.tint, scale = self.scale
        lock.unlock()
        guard let tint, size.width > 0, size.height > 0 else {
            return nil
        }
        let picture = painter.draw(frame, components: tint.components, size: size, scale: scale)
        let image = picture.pixels.flatMap { LoomBitmap.image($0, width: picture.width, height: picture.height, bytesPerRow: picture.width * 4, space: tint.space) }
        let output = (image: image, rect: picture.rect)
        if synced {
            return output
        }
        deliver(output, built: built)
        return nil
    }

    private func deliver(_ output: Output, built: Int) {
        lock.lock()
        let schedule = pending == nil
        pending = (output, built)
        lock.unlock()
        if schedule {
            DispatchQueue.main.async { [weak self] in
                self?.apply()
            }
        }
    }

    private func apply() {
        lock.lock()
        let item = pending
        pending = nil
        let current = generation
        lock.unlock()
        guard let item, item.built == current else {
            return
        }
        show?(item.output)
    }

    deinit {
        timer?.cancel()
    }
}

final class ChatNeuralActivitySurface {
    let layer = SimpleLayer()
    let canvas = SimpleLayer()

    private let driver = ChatNeuralDriver()
    private var size = CGSize.zero
    private var scale: CGFloat = 2
    private var color: CGColor?
    private var space: CGColorSpace?
    private var ink: CGRect?
    private var playing = false
    private lazy var windowWatch = PlatformWindowWatch([.occlusion]) { [weak self] _ in self?.updateTimer() }
    var isAnimating: Bool { driver.isRunning }

    init() {
        layer.addSublayer(canvas)
        driver.show = { [weak self] output in
            self?.show(output)
        }
    }

    var cloudSide: CGFloat? {
        didSet {
            driver.setSide(cloudSide)
        }
    }

    var settled: (() -> Void)? {
        get { driver.settled }
        set { driver.settled = newValue }
    }

    var burst: (() -> Void)? {
        get { driver.burst }
        set { driver.burst = newValue }
    }

    var tore: (() -> Void)? {
        get { driver.tore }
        set { driver.tore = newValue }
    }

    var landed: (() -> Void)? {
        get { driver.landed }
        set { driver.landed = newValue }
    }

    func setQuiet(_ quiet: Bool) { driver.setQuiet(quiet) }
    func excite() { driver.excite() }
    func setReach(_ reach: CGFloat?) { driver.setReach(reach) }
    func setAnchor(_ center: CGPoint?) { driver.setAnchor(center) }
    func grab(at point: CGPoint) -> Bool { driver.grab(at: point) }
    func drag(to point: CGPoint) -> Float? { driver.drag(to: point) }
    func release() -> Bool { driver.release() }
    func calm() { driver.calm() }

    func flush() {
        if let output = driver.flush() {
            show(output)
        }
    }

    func setPlaying(_ playing: Bool, in window: AnyObject?) {
        self.playing = playing
        windowWatch.watch(window)
        updateTimer()
    }

    private func updateTimer() {
        driver.setRunning(playing && windowWatch.state.isVisible)
    }

    func update(size: CGSize, scale: CGFloat, tint: CGColor, space: CGColorSpace) {
        let oldSize = self.size
        let changedColor = color != tint || self.space != space
        guard oldSize != size || self.scale != scale || changedColor else { return }
        color = tint
        self.space = space
        self.size = size
        self.scale = scale
        driver.configure(tint: changedColor ? ChatNeuralTint(tint, space: space) : nil, size: size, scale: scale)
        canvas.contentsScale = scale
        if var ink {
            if let cloudSide, cloudSide > 0 {
                ink = ink.offsetBy(dx: (size.width - oldSize.width) / 2, dy: (size.height - oldSize.height) / 2)
            } else if ink == CGRect(origin: .zero, size: oldSize) {
                ink.size = size
            }
            self.ink = ink
            place(ink)
        }
        driver.redraw()
    }

    private func show(_ output: ChatNeuralDriver.Output) {
        canvas.contents = output.image
        ink = output.image == nil ? nil : output.rect
        place(output.rect)
    }

    private func place(_ rect: CGRect) {
        let y = layer.contentsAreFlipped() ? rect.minY : size.height - rect.maxY
        canvas.frame = CGRect(x: rect.minX, y: y, width: rect.width, height: rect.height)
    }
}
