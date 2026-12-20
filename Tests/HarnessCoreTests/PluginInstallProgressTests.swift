import XCTest
@testable import HarnessCore

final class PluginInstallProgressTests: XCTestCase {
    func testMarkerParsing() {
        let marker = PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=model bytes=42000000 total=148000000")
        XCTAssertEqual(marker, PluginInstallProgress.Marker(stage: .model, bytes: 42_000_000, total: 148_000_000))
        XCTAssertEqual(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=pip"), PluginInstallProgress.Marker(stage: .pip, bytes: nil, total: nil))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: downloading the speech model"))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS stage=unknown bytes=1"))
        XCTAssertNil(PluginInstallProgress.marker(in: "plugin whisper: HARNESS_PROGRESS bytes=1"))
    }

    func testWhisperInstallRunsThroughEveryStageToDone() {
        let start = Date(timeIntervalSince1970: 1000)
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper", startedAt: start, stage: .stopping)
        XCTAssertEqual(progress.label, "Stopping the agent…")
        progress.apply(.preparing(disk: 1, disks: 2))
        XCTAssertEqual(progress.stage, .preparing)
        XCTAssertEqual(progress.step, "Step 1 of 2: the clean VM snapshot")
        progress.apply(.booting)
        progress.apply(.guest("plugin whisper: waiting for the network"))
        XCTAssertEqual(progress.stage, .network)
        progress.apply(.guest("plugin whisper: installing python packages"))
        XCTAssertEqual(progress.stage, .installing)
        XCTAssertEqual(progress.label, "Installing python packages…")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=environment"))
        XCTAssertEqual(progress.stage, .environment)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip"))
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip bytes=120000000"))
        XCTAssertEqual(progress.label, "Installing faster-whisper (120 MB so far)…")
        XCTAssertNil(progress.fraction)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=0 total=148000000"))
        XCTAssertEqual(progress.bytes, 0)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=74000000 total=148000000"))
        XCTAssertEqual(progress.fraction ?? 0, 0.5, accuracy: 0.001)
        XCTAssertEqual(progress.label, "Downloading the speech model (74 of 148 MB)…")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=60000000 total=148000000"))
        XCTAssertEqual(progress.bytes, 74_000_000)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=model bytes=160000000 total=148000000"))
        XCTAssertEqual(progress.fraction ?? 0, 0.99, accuracy: 0.001)
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=service"))
        XCTAssertNil(progress.bytes)
        progress.apply(.preparing(disk: 2, disks: 2))
        XCTAssertEqual(progress.step, "Step 2 of 2: the agent's current disk")
        progress.apply(.finished, at: start.addingTimeInterval(95))
        XCTAssertEqual(progress.stage, .done)
        XCTAssertFalse(progress.isActive)
        XCTAssertEqual(progress.elapsed(at: start.addingTimeInterval(500)), 95)
        XCTAssertFalse(progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip")))
        XCTAssertEqual(progress.stage, .done)
    }

    func testFailureKeepsTheGuestLogForShowLog() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=pip"))
        progress.apply(.guest("ERROR: Could not find a version that satisfies the requirement ctranslate2"))
        progress.apply(.guest("plugin whisper: failed: pip install faster-whisper"))
        progress.apply(.failed("The guest stopped without reporting a result"))
        XCTAssertEqual(progress.stage, .failed)
        XCTAssertEqual(progress.label, "The guest stopped without reporting a result")
        XCTAssertEqual(progress.log.first, "ERROR: Could not find a version that satisfies the requirement ctranslate2")
        XCTAssertFalse(progress.log.contains { $0.contains(PluginInstallProgress.marker) })
        XCTAssertFalse(progress.canCancel)
        XCTAssertFalse(progress.apply(.finished))
    }

    func testLateBootingDoesNotMoveBack() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: waiting for the network"))
        progress.apply(.booting)
        XCTAssertEqual(progress.stage, .network)
    }

    func testLogIsBounded() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        for index in 0..<100 {
            progress.apply(.guest("line \(index)"))
        }
        XCTAssertEqual(progress.log.count, PluginInstallProgress.logLimit)
        XCTAssertEqual(progress.log.last, "line 99")
    }

    func testCancelFromWaitingAndOtherPluginsLinesAreIgnored() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper", stage: .waiting)
        XCTAssertTrue(progress.canCancel)
        progress.apply(.guest("plugin memory: installing"))
        XCTAssertEqual(progress.stage, .waiting)
        progress.apply(.cancelled)
        XCTAssertEqual(progress.stage, .cancelled)
        XCTAssertEqual(progress.label, "Install cancelled")
        XCTAssertFalse(progress.apply(.booting))
    }

    func testRestartingCannotBeCancelledAndMarkersCannotFakeTerminalStages() {
        var progress = PluginInstallProgress(plugin: "whisper", name: "Whisper")
        progress.apply(.guest("plugin whisper: HARNESS_PROGRESS stage=done"))
        XCTAssertTrue(progress.isActive)
        progress.apply(.restarting)
        XCTAssertFalse(progress.canCancel)
    }

    func testWhisperVariantsDownloadAndRunTheSameModelOffline() {
        var signatures = Set<String>()
        for model in WhisperModel.allCases {
            let plugin = HarnessPlugins.whisper(model: model)
            let script = plugin.installScript
            XCTAssertTrue(signatures.insert(HarnessPlugins.signature(plugin)).inserted)
            let repository = model == .turbo ? "mobiuslabsgmbh/faster-whisper-large-v3-turbo" : "Systran/faster-whisper-\(model.rawValue)"
            XCTAssertTrue(script.contains("snapshot_download(\"\(repository)\""))
            XCTAssertTrue(script.contains("download_model(\"\(repository)\""))
            XCTAssertTrue(script.contains("WhisperModel(str(path),"))
            XCTAssertTrue(script.contains("Environment=WHISPER_MODEL=\(model.rawValue)"))
            XCTAssertTrue(script.contains("Environment=HF_HUB_OFFLINE=1"))
            XCTAssertTrue(script.contains("MemoryMax=\(model.serviceMemoryMB)M"))
            XCTAssertTrue(script.contains("stage=model bytes=0 total=\(model.modelMB * 1_000_000)"))
            XCTAssertTrue(script.contains("systemctl restart harness-whisper.service"))
            XCTAssertGreaterThan(plugin.minimumMemoryMB, UInt64(model.serviceMemoryMB))
            XCTAssertTrue(model.fits(memoryMB: plugin.minimumMemoryMB))
            XCTAssertEqual(HarnessPlugins.isCurrent(plugin, installed: "8ce55fa3f039f313"), model == .base)
        }
        XCTAssertFalse(WhisperModel.large.fits(memoryMB: 4096))
        XCTAssertNil(WhisperModel(rawValue: "other/model"))
    }

    func testWhisperModelPersistsForTheNextMaintenanceBoot() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let harness = try Harness(paths: HarnessPaths(root: root), secrets: SecretStore(service: UUID().uuidString))
        var store = PluginStore()
        store.installed["whisper"] = PluginStore.Record(version: 3, installedAt: Date())
        try store.save(to: harness.paths.plugins)
        XCTAssertEqual(harness.plugins.whisperModel, .base)
        store.installed["whisper"]?.whisperModelID = WhisperModel.turbo.rawValue
        try store.save(to: harness.paths.plugins)
        XCTAssertEqual(harness.resolvedPlugin(id: "whisper")?.whisperModel, .turbo)
        XCTAssertEqual(harness.plugins.minimumMemoryMB, WhisperModel.turbo.minimumMemoryMB)
        XCTAssertEqual(harness.resolvedPlugin(id: "whisper", whisperModel: .small)?.whisperModel, .small)
        XCTAssertEqual(harness.plugins.whisperModel, .turbo)
        store.installed["whisper"]?.whisperModelID = "unsupported"
        XCTAssertEqual(store.whisperModel, .base)
    }

    func testInterruptedWhisperStagingKeepsBothOriginals() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base.raw")
        let current = root.appendingPathComponent("disk.raw")
        let prepared = root.appendingPathComponent("maintenance.raw")
        let plugins = [HarnessPlugins.whisper(model: .small)]
        try Data("base".utf8).write(to: base)
        try Data("current".utf8).write(to: current)
        try Data("prepared base".utf8).write(to: prepared)
        let checkpoint = PluginInstallCheckpoint(target: base, plugins: plugins)
        try WhisperInstall().stage(checkpoint, from: prepared)

        XCTAssertEqual(try Data(contentsOf: base), Data("base".utf8))
        XCTAssertEqual(try Data(contentsOf: current), Data("current".utf8))
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertFalse(files.contains { $0.contains(".whisper-") })
        let retry = PluginInstallCheckpoint(target: base, plugins: plugins)
        XCTAssertEqual(try Data(contentsOf: retry.resumeSource()), Data("prepared base".utf8))
        XCTAssertEqual(retry.resumeSource(), retry.disk)
    }

    func testWhisperSwitchStopsIfEitherDiskChangesWhileStaged() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("base.raw")
        let prepared = root.appendingPathComponent("maintenance.raw")
        for changeOriginal in [false, true] {
            try Data("base".utf8).write(to: target)
            try Data("prepared".utf8).write(to: prepared)
            let transaction = WhisperInstall()
            let checkpoint = PluginInstallCheckpoint(target: target, plugins: [HarnessPlugins.whisper])
            try transaction.stage(checkpoint, from: prepared)
            try Data("other".utf8).write(to: changeOriginal ? target : checkpoint.disk, options: .atomic)
            let result = transaction.commit {
                XCTFail("Registration requires both original and prepared disks")
                return .success(())
            }
            XCTAssertThrowsError(try result.get())
            XCTAssertEqual(try Data(contentsOf: target), Data((changeOriginal ? "other" : "base").utf8))
            XCTAssertEqual(PluginInstallCheckpoint(target: target, plugins: [HarnessPlugins.whisper]).resumeSource(), target)
        }
    }

    func testWhisperRollsBackOnDiskOrRegistrationFailure() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("base")
        let current = root.appendingPathComponent("current")
        let prepared = root.appendingPathComponent("prepared")
        try Data("base".utf8).write(to: base)
        try Data("current".utf8).write(to: current)
        let disks = [base, current].map { PluginInstallCheckpoint(target: $0, plugins: [HarnessPlugins.whisper]) }
        for failRegistration in [false, true] {
            let transaction = WhisperInstall()
            for disk in disks {
                try Data("new".utf8).write(to: prepared)
                try transaction.stage(disk, from: prepared)
            }
            if !failRegistration {
                try FileManager.default.removeItem(at: disks[1].disk)
            }
            var registered = false
            let result = transaction.commit {
                registered = true
                XCTAssertEqual(try? Data(contentsOf: base), Data("new".utf8))
                XCTAssertEqual(try? Data(contentsOf: current), Data("new".utf8))
                return .failure(PluginRegistrationFailed(underlying: HarnessFailure("write failed")))
            }
            XCTAssertThrowsError(try result.get())
            XCTAssertEqual(registered, failRegistration)
            XCTAssertEqual(try Data(contentsOf: base), Data("base".utf8))
            XCTAssertEqual(try Data(contentsOf: current), Data("current".utf8))
            XCTAssertEqual(try Data(contentsOf: disks[0].resumeSource()), Data("new".utf8))
        }
        let transaction = WhisperInstall()
        for disk in disks {
            try FileManager.default.copyItem(at: disk.resumeSource(), to: prepared)
            try transaction.stage(disk, from: prepared)
        }
        try transaction.commit { .success(()) }.get()
        XCTAssertEqual(try Data(contentsOf: base), Data("new".utf8))
        XCTAssertEqual(try Data(contentsOf: current), Data("new".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["base", "current"])
    }

    func testWhisperScriptReportsEveryStageAndStopsItsWatchers() {
        let script = HarnessPlugins.plugin(id: "whisper")!.installScript
        for stage in ["environment", "pip", "model", "service"] {
            XCTAssertTrue(script.contains("stage=\(stage)"), stage)
        }
        XCTAssertTrue(script.contains("total=\(HarnessPlugins.whisperModelBytes)"))
        XCTAssertEqual(script.components(separatedBy: "watch_size ").count - 1, 2)
        XCTAssertGreaterThanOrEqual(script.components(separatedBy: "stop_watch").count - 1, 5)
    }

    func testWhisperMaintenanceScriptIsValidBash() throws {
        let single = WhisperModel.allCases.map { HarnessPlugins.maintenanceScript(for: HarnessPlugins.whisper(model: $0)) }
        let together = HarnessPlugins.maintenanceScript(together: [HarnessPlugins.whisper, HarnessPlugins.plugin(id: HarnessPlugins.memoryId)!])
        for script in single + [together] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("whisper-\(UUID().uuidString).sh")
            try script.write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-n", url.path]
            let errors = Pipe()
            process.standardError = errors
            try process.run()
            process.waitUntilExit()
            let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTAssertEqual(process.terminationStatus, 0, message)
        }
    }

    func testProgressMarkersStayOutOfTheJournal() {
        XCTAssertNil(ProxyServer.guestLogLine("plugin whisper: HARNESS_PROGRESS stage=model bytes=1 total=2"))
        XCTAssertEqual(ProxyServer.guestLogLine("plugin whisper: downloading the speech model"), "plugin whisper: downloading the speech model")
    }
}
