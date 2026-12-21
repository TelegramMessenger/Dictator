import AppKit
import HarnessCore
import LoomCore
import LoomUI
import XCTest
@testable import AgentHarnessApp

@MainActor
final class ModelLoomPageTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try SettingsPagesTests.prepareAssets()
        SettingsTheme.apply()
        DictatorLoomCatalog.clearCache()
    }

    func testOnlyTheLatestModelLoadUpdatesThePicker() {
        let controller = HarnessController.preview()
        let page = ModelLoomPage(controller: controller, invalidate: {})
        var options: [String] = []
        page.showModelPicker = { _, models, _, _, _ in
            options = models.map(\.id)
        }
        let earlier = controller.beginModelLoad()
        let latest = controller.beginModelLoad()
        latest(.success(["current"]), nil)
        earlier(.failure(HarnessFailure("Earlier failure")), ("Earlier suggestion", "previous"))
        page.handle(event: "pickModel", args: [])
        XCTAssertEqual(options, ["current"])
        XCTAssertNil(controller.modelsError)
        XCTAssertNil(controller.modelAddressSuggestion)

        let slow = controller.beginModelLoad()
        let retry = controller.beginModelLoad()
        retry(.failure(HarnessFailure("Current failure")), ("Current suggestion", "next"))
        slow(.success(["outdated"]), nil)
        XCTAssertTrue(controller.models.isEmpty)
        XCTAssertNotNil(controller.modelsError)
        XCTAssertEqual(controller.modelAddressSuggestion?.address, "next")
    }

    func testModelDocumentCompiles() throws {
        let document = try DictatorLoomCatalog.document(id: "model")
        XCTAssertFalse(document.nodes.isEmpty)

        let slotNames = Set(document.state.map(\.name))
        let expected: Set<String> = [
            "accounts",
            "showsMoreAccounts",
            "showsAllAccounts",
            "hiddenAccountsSubtitle",
            "accountErrors",
            "formName",
            "formAddress",
            "formApiIndex",
            "formApiTitles",
            "formSendsEffort",
            "formModel",
            "formAutomaticContext",
            "formContext",
            "formKey",
            "hasModelKey",
            "hasModels",
            "modelSubtitle",
            "hasModelAddressSuggestion",
            "selectedModelTitle",
            "autoSpeed",
            "isChatGPTProvider",
            "priority",
            "fastModelTitle",
            "internet",
            "autoApprove",
            "reviewReports",
            "dailyLimitOver",
            "dailyLimitSubtitle",
            "dailyLimitTitle"
        ]
        XCTAssertTrue(expected.isSubset(of: slotNames))

        if let keySlot = document.slot(named: "formKey") {
            XCTAssertTrue(document.secretSlots.contains(keySlot))
        } else {
            XCTFail("Expected formKey state slot")
        }
    }

    func testRendersAndSyncsAcrossAllPreviewStates() throws {
        for (name, previewState) in SettingsPagesTests.states {
            let controller = HarnessController.preview(previewState)
            let page = ModelLoomPage(controller: controller, invalidate: {})
            let view = try DictatorLoomPageView(page: page, frame: NSMakeRect(0, 0, 720, 600))

            view.layoutSubtreeIfNeeded()
            view.loomView.updateNow()
            view.syncState()
            view.updateTheme()

            XCTAssertEqual(view.page.screenID, "model", name)
            XCTAssertEqual(view.loomView.runtime.value(of: "hasModelKey"), .bool(controller.hasModelKey), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "isChatGPTProvider"), .bool(controller.provider == "chatgpt"), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "autoSpeed"), .bool(controller.autoSpeed), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "priority"), .bool(controller.priority), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "internet"), .bool(controller.internet), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "autoApprove"), .bool(controller.autoApprove), name)
            XCTAssertEqual(view.loomView.runtime.value(of: "reviewReports"), .bool(controller.reviewReports), name)
            XCTAssertEqual(
                view.loomView.runtime.value(of: "dailyLimitSubtitle"),
                .string(L10n.tr("modelPage.used.today.resets.at.midnight", L10n.argument(controller.requestsToday))),
                name
            )
            let expectedModelTitle = controller.model.isEmpty
                ? L10n.tr("modelPage.choose.a.model")
                : controller.model
            XCTAssertEqual(view.loomView.runtime.value(of: "selectedModelTitle"), .string(expectedModelTitle), name)
        }
    }

    func testAccountsOrderingFoldingAndReveal() throws {
        var preview = HarnessController.PreviewState()
        preview.hasModelKey = true
        preview.provider = "chatgpt"
        preview.model = "gpt-6"
        preview.accounts = LLMProviders.all.map { provider in
            if provider.id == "chatgpt" {
                return Harness.ModelAccount(provider: provider, connected: true, active: true, model: "gpt-6", detail: "user@example.com")
            }
            if provider.id == "openrouter" {
                return Harness.ModelAccount(provider: provider, connected: true, active: false, model: "claude", detail: nil)
            }
            return Harness.ModelAccount(provider: provider, connected: false, active: false, model: nil, detail: nil)
        }

        let controller = HarnessController.preview(preview)
        var invalidations = 0
        let page = ModelLoomPage(controller: controller, invalidate: { invalidations += 1 })
        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        XCTAssertEqual(view.loomView.runtime.value(of: "showsMoreAccounts"), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "showsAllAccounts"), .bool(false))
        XCTAssertEqual(accountIDs(in: view), ["chatgpt", "openrouter"])
        XCTAssertEqual(accountField("accessoryKind", for: "chatgpt", in: view), .string("mark"))
        XCTAssertEqual(accountField("accessoryKind", for: "openrouter", in: view), .string("connected"))

        page.handle(event: "toggleShowAllAccounts", args: [])
        XCTAssertEqual(invalidations, 1)
        view.syncState()

        XCTAssertEqual(view.loomView.runtime.value(of: "showsAllAccounts"), .bool(true))
        XCTAssertEqual(accountIDs(in: view).count, LLMProviders.all.count)

        page.handle(event: "toggleShowAllAccounts", args: [])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "showsAllAccounts"), .bool(false))
        XCTAssertEqual(accountIDs(in: view), ["chatgpt", "openrouter"])

        view.reveal("model.ollama")
        XCTAssertEqual(view.loomView.runtime.value(of: "showsAllAccounts"), .bool(true))
        XCTAssertTrue(accountIDs(in: view).contains("ollama"))
    }

    func testFinishingAnotherAccountSaveKeepsTheCurrentForm() throws {
        let custom = LLMProviders.customTemplate
        let local = try XCTUnwrap(LLMProviders.all.first { $0.isLocal })
        let providers = LLMProviders.all.filter { !$0.signIn && !$0.isLocal && !$0.isCustom }
        let first = try XCTUnwrap(providers.first)
        let second = try XCTUnwrap(providers.dropFirst().first)
        var preview = HarnessController.PreviewState()
        preview.accounts = [custom, local, first, second].map {
            Harness.ModelAccount(provider: $0, connected: false, active: false, model: nil, detail: nil)
        }
        let controller = HarnessController.preview(preview)
        let page = ModelLoomPage(controller: controller, invalidate: {})
        let view = try DictatorLoomPageView(page: page)
        var finish: ((String?) -> Void)?
        var reloads = 0
        page.refreshAccounts = {}
        page.loadModels = { reloads += 1 }
        page.saveCredentials = { _, _, _, done in finish = done }
        page.saveCustom = { _, _, _, _, _, _, _, _, done in finish = done }
        for (provider, event) in [(custom, "saveCustomAccount"), (local, "saveLocalAccount"), (first, "saveKeyAccount")] {
            finish = nil
            page.handle(event: "toggleAccount", args: [.string(provider.id)])
            view.syncState()
            page.handle(event: event, args: [.string(provider.id), .string("test"), .string("example.invalid")])
            page.handle(event: "toggleAccount", args: [.string(second.id)])
            view.syncState()
            view.loomView.runtime.set("formKey", .string("draft"))
            let complete = try XCTUnwrap(finish)
            complete(nil)
            view.syncState()
            XCTAssertEqual(accountField("expanded", for: second.id, in: view), .bool(true), event)
            XCTAssertEqual(view.loomView.runtime.value(of: "formKey"), .string("draft"), event)
            XCTAssertEqual(accountField("working", for: provider.id, in: view), .bool(false), event)
        }
        XCTAssertEqual(reloads, 3)
    }

    func testAccountFormsSaveValidationAndActions() throws {
        let customProvider = LLMProviders.customTemplate
        let localProvider = try XCTUnwrap(LLMProviders.all.first { $0.isLocal })
        let keyProvider = try XCTUnwrap(LLMProviders.all.first { !$0.signIn && !$0.isLocal && !$0.isCustom })

        var preview = HarnessController.PreviewState()
        preview.accounts.append(Harness.ModelAccount(provider: customProvider, connected: false, active: false, model: nil, detail: nil))
        let controller = HarnessController.preview(preview)
        var invalidations = 0
        let page = ModelLoomPage(controller: controller, invalidate: { invalidations += 1 })

        var openedURLs: [URL] = []
        var savedCustomCalls: [(String, String, String, String, String, String, CustomLLMEndpoint.API, Bool)] = []
        var savedCredCalls: [(String, String, String)] = []
        var usedProviders: [String] = []
        var confirmedRemovals: [String] = []
        var removedIDs: [String] = []
        var loadModelsCount = 0
        var refreshAccountsCount = 0

        page.openURL = { openedURLs.append($0) }
        page.loadModels = { loadModelsCount += 1 }
        page.refreshAccounts = { refreshAccountsCount += 1 }
        page.saveCustom = { id, name, baseURL, model, context, key, api, effort, done in
            savedCustomCalls.append((id, name, baseURL, model, context, key, api, effort))
            done(nil)
        }
        page.saveCredentials = { provider, key, baseURL, done in
            savedCredCalls.append((provider.id, key, baseURL))
            done(nil)
        }
        page.useAccount = { provider, done in
            usedProviders.append(provider.id)
            done("Sign-in cancelled")
        }
        page.confirmRemoveAccount = { provider, accept in
            confirmedRemovals.append(provider.id)
            accept()
        }
        page.removeAccount = { removedIDs.append($0) }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        // Expand custom provider and toggle API, effort, and manual context.
        page.handle(event: "toggleAccount", args: [.string(customProvider.id)])
        view.syncState()
        XCTAssertEqual(accountField("expanded", for: customProvider.id, in: view), .bool(true))
        XCTAssertEqual(view.loomView.runtime.value(of: "formAddress"), .string(customProvider.baseURL))
        let customRow = try XCTUnwrap(view.loomView.element(id: "custom-location-row-\(customProvider.id)"))
        let nameField = try XCTUnwrap(view.loomView.element(id: "custom-name-\(customProvider.id)"))
        let addressField = try XCTUnwrap(view.loomView.element(id: "custom-address-\(customProvider.id)"))
        let customFrame = view.loomView.rect(of: customRow)
        let nameFrame = view.loomView.rect(of: nameField)
        let addressFrame = view.loomView.rect(of: addressField)
        XCTAssertEqual(customFrame.height, 44)
        XCTAssertEqual(nameFrame.size, CGSize(width: 200, height: 18))
        XCTAssertEqual(nameFrame.midY, customFrame.midY, accuracy: 0.5)
        XCTAssertEqual(addressFrame.midY, customFrame.midY, accuracy: 0.5)
        XCTAssertEqual(addressFrame.minX - nameFrame.maxX, 24.5, accuracy: 0.5)

        page.handle(event: "setFormApi", args: [.int(2)])
        page.handle(event: "setFormSendsEffort", args: [.bool(false)])
        page.handle(event: "setFormAutomaticContext", args: [.bool(false)])
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "formApiIndex"), .int(2))
        XCTAssertEqual(view.loomView.runtime.value(of: "formSendsEffort"), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "formAutomaticContext"), .bool(false))

        // Manual context with empty value reports invalidContext without invoking saveCustom.
        page.handle(event: "saveCustomAccount", args: [
            .string(customProvider.id),
            .string("My Gateway"),
            .string("https://api.example.com/v1"),
            .string("llama-3"),
            .string("   "),
            .string("sk-custom")
        ])
        view.syncState()
        XCTAssertTrue(savedCustomCalls.isEmpty)
        XCTAssertEqual(errorMessage(for: customProvider.id, in: view), CoreL10n.tr("modelConnection.invalidContext"))

        // Valid custom save clears secret key, collapses form, updates message, and loads models.
        page.handle(event: "saveCustomAccount", args: [
            .string(customProvider.id),
            .string("My Gateway"),
            .string("https://api.example.com/v1"),
            .string("llama-3"),
            .string("131072"),
            .string("sk-custom")
        ])
        view.syncState()
        XCTAssertEqual(savedCustomCalls.count, 1)
        XCTAssertEqual(savedCustomCalls[0].0, customProvider.id)
        XCTAssertEqual(savedCustomCalls[0].1, "My Gateway")
        XCTAssertEqual(savedCustomCalls[0].2, "https://api.example.com/v1")
        XCTAssertEqual(savedCustomCalls[0].3, "llama-3")
        XCTAssertEqual(savedCustomCalls[0].4, "131072")
        XCTAssertEqual(savedCustomCalls[0].5, "sk-custom")
        XCTAssertEqual(savedCustomCalls[0].6, .responses)
        XCTAssertEqual(savedCustomCalls[0].7, false)
        XCTAssertEqual(accountField("expanded", for: customProvider.id, in: view), .bool(false))
        XCTAssertEqual(view.loomView.runtime.value(of: "formKey"), .string(""))
        XCTAssertEqual(controller.message, L10n.tr("modelPage.now.using", L10n.argument("My Gateway")))
        XCTAssertEqual(loadModelsCount, 1)
        XCTAssertGreaterThanOrEqual(refreshAccountsCount, 2)

        page.handle(event: "toggleAccount", args: [.string(keyProvider.id)])
        view.syncState()
        let keyRow = try XCTUnwrap(view.loomView.element(id: "key-form-row-\(keyProvider.id)"))
        let keyField = try XCTUnwrap(view.loomView.element(id: "key-input-\(keyProvider.id)"))
        let keyButton = try XCTUnwrap(view.loomView.element(id: "key-connect-\(keyProvider.id)"))
        let keyFrame = view.loomView.rect(of: keyRow)
        XCTAssertEqual(keyFrame.height, 44)
        XCTAssertTrue(keyField.style.secure)
        XCTAssertEqual(view.loomView.rect(of: keyField).midY, keyFrame.midY, accuracy: 0.5)
        XCTAssertEqual(view.loomView.rect(of: keyButton).midY, keyFrame.midY, accuracy: 0.5)
        XCTAssertFalse(keyButton.style.disabled)
        let submit = try XCTUnwrap(keyButton.style.onTap)
        view.loomView.runtime.perform(action: submit, on: keyButton, arguments: [])
        XCTAssertTrue(savedCredCalls.isEmpty)

        page.handle(event: "saveKeyAccount", args: [.string(keyProvider.id), .string("sk-test-key")])
        view.syncState()
        XCTAssertEqual(savedCredCalls.count, 1)
        XCTAssertEqual(savedCredCalls[0].0, keyProvider.id)
        XCTAssertEqual(savedCredCalls[0].1, "sk-test-key")
        XCTAssertEqual(savedCredCalls[0].2, "")
        XCTAssertEqual(controller.message, L10n.tr("harnessController.now.using", L10n.argument(keyProvider.title)))
        XCTAssertEqual(loadModelsCount, 2)

        // Save local provider.
        page.handle(event: "toggleAccount", args: [.string(localProvider.id)])
        page.handle(event: "saveLocalAccount", args: [.string(localProvider.id), .string("http://127.0.0.1:11434/v1")])
        view.syncState()
        XCTAssertEqual(savedCredCalls.count, 2)
        XCTAssertEqual(savedCredCalls[1].0, localProvider.id)
        XCTAssertEqual(savedCredCalls[1].1, "")
        XCTAssertEqual(savedCredCalls[1].2, "http://127.0.0.1:11434/v1")

        // Open key page.
        page.handle(event: "openKeyPage", args: [.string(keyProvider.id)])
        XCTAssertEqual(openedURLs.map(\.absoluteString), [keyProvider.keyPage])

        // Use account records error when completion returns an error string.
        page.handle(event: "useAccount", args: [.string("chatgpt")])
        view.syncState()
        XCTAssertEqual(usedProviders, ["chatgpt"])
        XCTAssertEqual(errorMessage(for: "chatgpt", in: view), "Sign-in cancelled")

        // Remove account confirms before removing.
        page.handle(event: "removeAccount", args: [.string(keyProvider.id)])
        XCTAssertEqual(confirmedRemovals, [keyProvider.id])
        XCTAssertEqual(removedIDs, [keyProvider.id])
        XCTAssertGreaterThan(invalidations, 0)
    }

    func testModelAndBehaviorEventsInvokeExpectedActions() throws {
        var preview = HarnessController.PreviewState()
        preview.hasModelKey = true
        preview.provider = "chatgpt"
        preview.model = "gpt-6"
        preview.requestsToday = 250

        let controller = HarnessController.preview(preview)
        var invalidations = 0
        let page = ModelLoomPage(controller: controller, invalidate: { invalidations += 1 })

        var reloaded = 0
        var chosenModels: [String] = []
        var fastModels: [String] = []
        var autoSpeeds: [Bool] = []
        var priorities: [Bool] = []
        var internets: [Bool] = []
        var autoApproves: [Bool] = []
        var reviewReports: [Bool] = []
        var pickerTitles: [String] = []
        var menuLimits: [Int] = []

        page.loadModels = { reloaded += 1 }
        page.chooseModel = { chosenModels.append($0) }
        page.setFastModel = { fastModels.append($0) }
        page.setAutoSpeed = { autoSpeeds.append($0) }
        page.setPriority = { priorities.append($0) }
        page.setInternet = { internets.append($0) }
        page.setAutoApprove = { autoApproves.append($0) }
        page.setReviewReports = { reviewReports.append($0) }
        page.showModelPicker = { title, _, _, _, choose in
            pickerTitles.append(title)
            choose("gpt-6-mini")
        }
        page.presentDailyLimitMenu = { limits, _, choose in
            menuLimits = limits
            choose(200)
        }

        let view = try DictatorLoomPageView(page: page)
        view.layoutSubtreeIfNeeded()
        view.loomView.updateNow()

        page.handle(event: "reloadModels", args: [])
        XCTAssertEqual(reloaded, 1)

        page.handle(event: "pickModel", args: [])
        XCTAssertEqual(chosenModels, ["gpt-6-mini"])

        page.handle(event: "pickFastModel", args: [])
        XCTAssertEqual(fastModels, ["gpt-6-mini"])
        XCTAssertEqual(pickerTitles, [L10n.tr("homePage.model"), L10n.tr("modelPage.fast.model")])

        page.handle(event: "setAutoSpeed", args: [.bool(false)])
        page.handle(event: "setPriority", args: [.bool(true)])
        page.handle(event: "setInternet", args: [.bool(false)])
        page.handle(event: "setAutoApprove", args: [.bool(false)])
        page.handle(event: "setReviewReports", args: [.bool(false)])

        XCTAssertEqual(autoSpeeds, [false])
        XCTAssertEqual(priorities, [true])
        XCTAssertEqual(internets, [false])
        XCTAssertEqual(autoApproves, [false])
        XCTAssertEqual(reviewReports, [false])

        // Opening daily limit menu updates controller.dailyLimit (works in preview mode) and flips dailyLimitOver.
        page.handle(event: "openDailyLimitMenu", args: [])
        XCTAssertEqual(menuLimits, ModelLoomPage.dailyLimits(current: HarnessConfig.default.dailyRequestLimit))
        XCTAssertEqual(controller.dailyLimit, 200)
        view.syncState()
        XCTAssertEqual(view.loomView.runtime.value(of: "dailyLimitTitle"), .string(200.formatted()))
        XCTAssertEqual(view.loomView.runtime.value(of: "dailyLimitOver"), .bool(true))

        // Direct setDailyLimit to unlimited clears dailyLimitOver, and invalid limit is ignored.
        page.handle(event: "setDailyLimit", args: [.int(UsageCounter.unlimited)])
        view.syncState()
        XCTAssertEqual(controller.dailyLimit, UsageCounter.unlimited)
        XCTAssertEqual(view.loomView.runtime.value(of: "dailyLimitTitle"), .string(L10n.tr("modelPage.unlimited")))
        XCTAssertEqual(view.loomView.runtime.value(of: "dailyLimitOver"), .bool(false))

        let countBeforeInvalid = invalidations
        page.handle(event: "setDailyLimit", args: [.int(999999)])
        page.handle(event: "unknownEvent", args: [])
        XCTAssertEqual(controller.dailyLimit, UsageCounter.unlimited)
        XCTAssertEqual(invalidations, countBeforeInvalid)
    }

    private func accountIDs(in view: DictatorLoomPageView) -> [String] {
        guard case let .list(items)? = view.loomView.runtime.value(of: "accounts") else {
            return []
        }
        return items.compactMap { item in
            guard case let .record(record) = item else { return nil }
            return record["id"]?.asString
        }
    }

    private func accountField(_ key: String, for id: String, in view: DictatorLoomPageView) -> Value? {
        guard case let .list(items)? = view.loomView.runtime.value(of: "accounts") else {
            return nil
        }
        for item in items {
            guard case let .record(record) = item, record["id"] == .string(id) else {
                continue
            }
            return record[key]
        }
        return nil
    }

    private func errorMessage(for id: String, in view: DictatorLoomPageView) -> String? {
        guard case let .list(items)? = view.loomView.runtime.value(of: "accountErrors") else {
            return nil
        }
        for item in items {
            guard case let .record(record) = item, record["id"] == .string(id) else {
                continue
            }
            return record["message"]?.asString
        }
        return nil
    }
}
