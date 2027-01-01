import Foundation
import TelegramRust

final class ChatNeuralCloud {
    private enum Change: Double { case step = 0, excite = 1, grab = 3, drag = 4, calm = 5, release = 6 }

    private let object: NeuralObject
    private(set) var bursts = 0
    private(set) var tears = 0
    private(set) var landings = 0
    private(set) var engaged = false
    private(set) var resting = true
    var quiet = false
    var side: CGFloat?
    var reach: CGFloat?
    var anchor: CGPoint?

    init(seed: UInt64) {
        var input: [UInt8] = []
        input.append(littleEndian: seed)
        object = NeuralObject(telegram_neural_cloud(0, input, input.count))
    }

    private var settings: [Double] {
        [quiet ? 1 : 0] + [side, reach, anchor?.x, anchor?.y].map { $0.map { Double($0) } ?? .nan }
    }

    @discardableResult
    private func change(_ change: Change, at time: Double = 0, size: CGSize = .zero, _ point: CGPoint = .zero) -> Double {
        let input = [UInt8](settings + [change.rawValue, time, Double(size.width), Double(size.height), Double(point.x), Double(point.y)])
        guard let state = filled(48, { telegram_neural_change(object.id, input, input.count, &$0, $0.count) })?.numbers else { return .nan }
        (bursts, tears, landings) = (Int(state[0]), Int(state[1]), Int(state[2]))
        (engaged, resting) = (state[3] == 1, state[4] == 1)
        return state[5]
    }

    func step(to time: Double, size: CGSize) { change(.step, at: time, size: size) }
    func excite(at time: Double) { change(.excite, at: time) }
    func grab(at point: CGPoint, time: Double, size: CGSize) -> Bool { change(.grab, at: time, size: size, point) == 1 }
    func calm() { change(.calm) }
    func release(at time: Double) { change(.release, at: time) }

    func drag(to point: CGPoint, size: CGSize) -> Float? {
        let pull = change(.drag, size: size, point)
        return pull.isNaN ? nil : Float(pull)
    }

    func frame(time: Double, size: CGSize) -> [UInt8] {
        let input = [UInt8](settings + [time, Double(size.width), Double(size.height)])
        return telegram_neural_frame(object.id, input, input.count).bytes ?? []
    }
}

struct ChatNeuralPicture {
    let pixels: [UInt8]?
    let width: Int
    let height: Int
    let rect: CGRect
}

final class ChatNeuralPainter {
    private let object = NeuralObject(telegram_neural_painter(0, [], 0))

    func draw(_ frame: [UInt8], components: [Double], size: CGSize, scale: CGFloat) -> ChatNeuralPicture {
        let input = [UInt8]([Double(size.width), Double(size.height), Double(scale)] + components + components + [0]) + frame
        let picture = filled(56) { telegram_neural_raster(object.id, input, input.count, &$0, $0.count) }?.numbers ?? [Double](repeating: 0, count: 7)
        let width = Int(picture[0]), height = Int(picture[1])
        let pixels = width > 0 && height > 0 ? filled(width * height * 4) { telegram_neural_pixels(object.id, [], 0, &$0, $0.count) } : nil
        return ChatNeuralPicture(pixels: pixels, width: width, height: height, rect: CGRect(x: picture[3], y: picture[4], width: picture[5], height: picture[6]))
    }
}

private final class NeuralObject {
    let id: UInt64

    init(_ answer: TelegramRustAnswer) {
        id = answer.object ?? 0
    }

    deinit {
        loom_bridge_free(id)
    }
}

private func filled(_ count: Int, _ work: (inout [UInt8]) -> UInt32) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: count)
    return work(&bytes) == TELEGRAM_RUST_DONE ? bytes : nil
}

private extension [UInt8] {
    init(_ numbers: [Double]) {
        self.init()
        numbers.forEach { append(littleEndian: $0.bitPattern) }
    }

    var numbers: [Double] {
        stride(from: 0, to: count, by: 8).map { start in
            Double(bitPattern: (0 ..< 8).reduce(0) { $0 | UInt64(self[start + $1]) << ($1 * 8) })
        }
    }
}
