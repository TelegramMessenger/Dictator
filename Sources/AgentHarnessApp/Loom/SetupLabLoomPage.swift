import AppKit
import Foundation
import LoomCore

@MainActor
final class SetupLabLoomPage: DictatorLoomPage {
    let screenID = "setup_lab"

    let rehearsal: SetupRehearsal
    private let invalidate: () -> Void
    private(set) var selectedScene: SetupRehearsal.Scene?
    private(set) var selectedTrouble: SetupRehearsal.Trouble?
    private var lastTake: Int
    private(set) var homePageView: DictatorLoomPageView?

    lazy var homePage: HomeLoomPage = {
        let rehearsal = self.rehearsal
        let outerInvalidate = self.invalidate
        return HomeLoomPage(
            controller: rehearsal.controller,
            state: rehearsal.home,
            embedded: true,
            openSection: { section, _ in
                if section == .model {
                    rehearsal.chooseModel()
                }
            },
            invalidate: { [weak self] in
                self?.homePageView?.syncState()
                outerInvalidate()
            }
        )
    }()

    init(rehearsal: SetupRehearsal, invalidate: @escaping () -> Void) {
        self.rehearsal = rehearsal
        self.invalidate = invalidate
        self.lastTake = rehearsal.take
    }

    func celebrateLink() {
        homePage.celebrateLink(in: homePageView)
    }

    func celebrateReady() {
        homePage.celebrateReady(in: homePageView)
    }

    func updateTheme() {
        homePageView?.updateTheme()
    }

    func makeMedia(name: String) -> NSView? {
        guard name == "setup-lab-home" else { return nil }
        if let existing = homePageView {
            existing.syncState()
            return existing
        }
        guard let view = try? DictatorLoomPageView(
            page: homePage,
            frame: NSRect(x: 0, y: 0, width: SettingsTheme.contentWidth, height: 540)
        ) else {
            return nil
        }
        homePageView = view
        let outerInvalidate = self.invalidate
        DispatchQueue.main.async {
            outerInvalidate()
        }
        return view
    }

    private func measuredHomeHeight() -> Int {
        guard let view = homePageView else { return 540 }
        let width = max(320, view.bounds.width > 0 ? view.bounds.width : SettingsTheme.contentWidth)
        view.loomView.layoutEngine.layout(view.loomView.runtime.root, in: CGSize(width: width, height: .infinity))
        let natural = view.loomView.runtime.root.frame.height
        guard natural.isFinite, natural > 0 else { return 540 }
        let measured = max(240, min(20000, Int(ceil(natural))))
        if abs(view.frame.height - CGFloat(measured)) > 1 {
            view.setFrameSize(NSSize(width: width, height: CGFloat(measured)))
            view.loomView.updateNow()
        }
        return measured
    }

    func makeState() -> [String: Value] {
        if rehearsal.take != lastTake {
            selectedScene = nil
            selectedTrouble = nil
            lastTake = rehearsal.take
        }
        homePageView?.syncState()

        let playing = rehearsal.playing
        let speedTitle = SetupRehearsal.speedTitles.indices.contains(rehearsal.speed)
            ? SetupRehearsal.speedTitles[rehearsal.speed]
            : SetupRehearsal.speedTitles[0]
        let status = playing
            ? L10n.tr("setupLab.playing.at", L10n.argument(speedTitle))
            : rehearsal.finished
                ? L10n.tr("setupLab.finished")
                : L10n.tr("setupLab.paused")
        let playTitle = playing
            ? L10n.tr("setupLab.pause")
            : rehearsal.finished
                ? L10n.tr("setupLab.play.again")
                : L10n.tr("setupLab.play")

        let scenes: [Value] = SetupRehearsal.Scene.allCases.map { scene in
            .record([
                "id": .string(scene.rawValue),
                "title": .string(scene.title),
                "symbol": .string(scene.symbol),
                "help": .string(scene.help),
                "selected": .bool(selectedScene == scene)
            ])
        }

        let troubles: [Value] = SetupRehearsal.Trouble.allCases.map { trouble in
            .record([
                "id": .string(trouble.rawValue),
                "title": .string(trouble.title),
                "symbol": .string(trouble.symbol),
                "help": .string(trouble.help),
                "selected": .bool(selectedTrouble == trouble)
            ])
        }

        return [
            "transportIcon": .string(playing ? "icon:play.fill:accent" : "icon:pause.fill:accent"),
            "transportTitle": .string("\(rehearsal.clock) · \(rehearsal.stage)"),
            "transportSubtitle": .string(status),
            "speedIndex": .int(rehearsal.speed),
            "playButtonTitle": .string(playTitle),
            "hands": .bool(rehearsal.hands),
            "scenes": .list(scenes),
            "troubles": .list(troubles),
            "homeHeight": .int(measuredHomeHeight())
        ]
    }

    func handle(event: String, args: [Value]) {
        switch event {
        case "setSpeed":
            guard let index = Self.intArg(args.first) else { return }
            rehearsal.setSpeed(index)
            invalidate()

        case "restart":
            rehearsal.restart()
            selectedScene = nil
            selectedTrouble = nil
            lastTake = rehearsal.take
            invalidate()

        case "togglePlay":
            rehearsal.toggle()
            if rehearsal.take != lastTake {
                selectedScene = nil
                selectedTrouble = nil
                lastTake = rehearsal.take
            }
            invalidate()

        case "setHands":
            let enabled = Self.boolArg(args.first) ?? !rehearsal.hands
            rehearsal.setHands(enabled)
            invalidate()

        case "jumpScene":
            guard let raw = Self.stringArg(args.first),
                  let scene = SetupRehearsal.Scene(rawValue: raw) else {
                return
            }
            rehearsal.jump(to: scene)
            selectedScene = scene
            selectedTrouble = nil
            lastTake = rehearsal.take
            invalidate()

        case "triggerTrouble":
            guard let raw = Self.stringArg(args.first),
                  let trouble = SetupRehearsal.Trouble(rawValue: raw) else {
                return
            }
            rehearsal.raise(trouble)
            selectedScene = nil
            selectedTrouble = trouble
            lastTake = rehearsal.take
            invalidate()

        default:
            break
        }
    }

    private static func intArg(_ value: Value?) -> Int? {
        switch value {
        case let .int(index):
            return index
        case let .double(number):
            return Int(number)
        default:
            return nil
        }
    }

    private static func boolArg(_ value: Value?) -> Bool? {
        if case let .bool(flag) = value {
            return flag
        }
        return nil
    }

    private static func stringArg(_ value: Value?) -> String? {
        if case let .string(text) = value {
            return text
        }
        return nil
    }
}
