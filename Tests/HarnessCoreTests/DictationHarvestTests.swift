import XCTest
@testable import HarnessCore

final class DictationHarvestTests: XCTestCase {
    private func tally(_ replies: [String], source: Int = 0) -> DictationHarvest.Tally {
        var tally = DictationHarvest.Tally()
        for reply in replies {
            tally.add(reply, source: source)
        }
        return tally
    }

    private func harvest(_ replies: [String]) -> [String] {
        DictationHarvest.result(tally(replies), titles: ["Claude Code"], existing: []).candidates.map(\.term.written)
    }

    private func thrice(_ text: String) -> [String] {
        ["сейчас", "завтра", "потом"].map { "\(text) \($0)" }
    }

    private func thriceLatin(_ text: String) -> [String] {
        ["now", "today", "later"].map { "use \(text) \($0)" }
    }

    func testTokensAndCleaning() {
        XCTAssertNil(DictationHarvest.cleaned("!ls -la"))
        XCTAssertEqual(harvest(thrice("!ls -la HLTB")), [])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("/review открой worktree") ?? ""), ["открой", "worktree"])
        XCTAssertEqual(harvest(thrice("/review открой worktree")), ["worktree"])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("[Pasted text #1 +40 lines] глянь") ?? ""), ["глянь"])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("[Image #2]") ?? "x"), [])
        XCTAssertEqual(DictationHarvest.tokens(DictationHarvest.cleaned("до ```let OlmaBek = HLTB``` после") ?? ""), ["до", "после"])
        XCTAssertEqual(harvest(thrice("глянь [Pasted text #1 +40 lines] [Image #2] ```OlmaBek HLTB```")), [])
        XCTAssertEqual(harvest(thrice("глянь abc/DEF123+xyz==")), [])
        XCTAssertEqual(harvest(["глянь `OlmaBek` сейчас", "глянь **OlmaBek** завтра", "глянь `OlmaBek's` потом"]), ["OlmaBek"])
        XCTAssertEqual(DictationHarvest.tokens("`OlmaBek's` Claude’s"), ["OlmaBek", "Claude"])
        XCTAssertEqual(harvest(thrice("открой _worktree_")), ["worktree"])
        XCTAssertEqual(DictationHarvest.tokens("_access_token_"), ["access_token"])
    }

    func testLatinIsland() {
        XCTAssertEqual(harvest(thrice("открой worktree в Claude Code")), ["worktree", "Claude Code"])
        XCTAssertEqual(harvest(thrice("запусти alpha beta gamma delta")), [])
        let english = tally(["open the file now", "open the file today", "open the file later"])
        XCTAssertTrue(english.islands.isEmpty)
        XCTAssertTrue(english.counts.isEmpty)
        XCTAssertEqual(harvest(thrice("откати на 1044202c")), [])
        XCTAssertEqual(harvest(thrice("e.g. так")), [])
        XCTAssertEqual(harvest(thrice("встреча 09.12")), [])
        let file = tally(thrice("открой file 1"))
        XCTAssertEqual(file.counts["file"], 3)
        XCTAssertTrue(file.islands.contains("file"))
        XCTAssertNil(file.counts["file 1"])
        XCTAssertEqual(harvest(thrice("положи в S3")), ["S3"])
    }

    func testMixedCaseAcronymDigit() {
        for term in ["OlmaBek", "HLTB", "v2RayTun", "CLAUDE.md", "S3", "H264", "o3", "M2", "4K"] {
            XCTAssertEqual(harvest(thriceLatin(term)), [term], term)
        }
        for noise in ["12345", "1044202c", "4.5", "09.12", "192.168.1.10", "e.g."] {
            XCTAssertEqual(harvest(thriceLatin(noise)), [], noise)
        }
        XCTAssertEqual(harvest(thrice("т.е. так")), [])
        XCTAssertEqual(harvest(["Вчера Ромашкин сказал про дом", "Вчера Ромашкин сказал про сад", "Вчера Ромашкин сказал про лес"]), [])
    }

    func testThresholdAndDedup() {
        let fivefold = "OlmaBek OlmaBek OlmaBek OlmaBek OlmaBek"
        XCTAssertEqual(harvest(["глянь \(fivefold) сейчас", "глянь \(fivefold) завтра"]), [])
        XCTAssertEqual(harvest(thrice("глянь OlmaBek")), ["OlmaBek"])
        XCTAssertEqual(harvest(Array(repeating: "глянь OlmaBek сейчас", count: 3)), [])
        XCTAssertEqual(harvest(["глянь `OlmaBek` сейчас", "глянь OlmaBek сейчас", "глянь **OlmaBek** сейчас"]), [])
    }

    func testLongRepliesAreNotCounted() {
        func padded(_ length: Int) -> [String] {
            ["а", "б", "в"].map { ending in
                let head = "глянь OlmaBek "
                let filler = String(repeating: "да ", count: (length - head.count - 1) / 3)
                return head + filler + String(repeating: "я", count: length - head.count - filler.count - 1) + ending
            }
        }
        XCTAssertEqual(padded(2001).map(\.count), [2001, 2001, 2001])
        XCTAssertEqual(harvest(padded(2001)), [])
        XCTAssertTrue(tally(padded(2001)).phrases.isEmpty)
        XCTAssertEqual(padded(2000).map(\.count), [2000, 2000, 2000])
        XCTAssertEqual(harvest(padded(2000)), ["OlmaBek"])
    }

    func testPhraseComesFromFirstCleanReply() {
        XCTAssertEqual(tally(thrice("глянь OlmaBek")).phrases, ["olmabek": "глянь OlmaBek сейчас"])
        let secret = "sk-" + String(repeating: "abcde", count: 6)
        let second = tally(["глянь OlmaBek \(secret)", "глянь OlmaBek завтра", "глянь OlmaBek потом"])
        XCTAssertEqual(second.phrases["olmabek"], "глянь OlmaBek завтра")
        XCTAssertEqual(second.counts["olmabek"], 3)
        let marked = tally(["пароль OlmaBek сейчас", "глянь OlmaBek завтра"])
        XCTAssertEqual(marked.secrets, 1)
        XCTAssertEqual(marked.phrases["olmabek"], "глянь OlmaBek завтра")
        let dirty = tally(["глянь OlmaBek \(secret)", "глянь OlmaBek \(secret) завтра", "глянь OlmaBek \(secret) потом"])
        XCTAssertNil(dirty.phrases["olmabek"])
        let found = DictationHarvest.result(dirty, titles: ["Claude Code"], existing: [])
        XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(found.phrases, [:])
    }

    func testPhraseWindow() throws {
        let words = (0 ..< 60).map { "слово\($0)" }
        let reply = words.prefix(30).joined(separator: " ") + " ```код OlmaBek``` [Pasted text #1 +4 lines]\nOlmaBek\n" + words.suffix(30).joined(separator: " ")
        XCTAssertGreaterThan(reply.count, 300)
        let counted = tally([reply])
        let text = try XCTUnwrap(counted.phrases["olmabek"])
        XCTAssertLessThanOrEqual(text.count, DictationHarvest.phraseCharacters)
        XCTAssertGreaterThan(text.count, 100)
        XCTAssertTrue(text.split(separator: " ").contains("OlmaBek"))
        let tokens = Set(DictationHarvest.tokens(DictationHarvest.cleaned(reply) ?? ""))
        XCTAssertTrue(text.split(separator: " ").allSatisfy { tokens.contains(String($0)) })
        for piece in ["```", "код", "Pasted", "\n", "\t", "  "] {
            XCTAssertFalse(text.contains(piece), piece)
        }
        let start = DictationHarvest.phrase("olmabek", in: ["OlmaBek"] + words)
        XCTAssertEqual(start.map { String($0.prefix(14)) }, "OlmaBek слово0")
        XCTAssertGreaterThan(start?.count ?? 0, 100)
        XCTAssertLessThanOrEqual(start?.count ?? 0, DictationHarvest.phraseCharacters)
        XCTAssertEqual(DictationHarvest.phrase("claude code", in: ["открой", "Claude", "Code"]), "открой Claude Code")
        XCTAssertNil(DictationHarvest.phrase("olmabek", in: ["глянь", "сейчас"]))
    }

    func testPhraseMask() {
        XCTAssertEqual(DictationHarvest.masked("звони +7 912 345-67-89 сейчас"), "звони +##### сейчас")
        XCTAssertEqual(DictationHarvest.masked("карта 1234 5678 9012 3456 ок"), "карта ##### ок")
        XCTAssertEqual(DictationHarvest.masked("H264 в 2026 и S3"), "H264 в 2026 и S3")
        XCTAssertEqual(DictationHarvest.masked("H264 2026"), "H264 2026")
        XCTAssertEqual(DictationHarvest.masked("глянь ИНН7707083893 сейчас"), "глянь ИНН##### сейчас")
        XCTAssertEqual(tally(["глянь OlmaBek +7 912 345-67-89 сейчас"]).phrases["olmabek"], "глянь OlmaBek +##### сейчас")
        XCTAssertEqual(tally(["глянь OlmaBek 1234 5678 9012 3456 и H264 в 2026"]).phrases["olmabek"], "глянь OlmaBek ##### и H264 в 2026")
        let filler = String(repeating: " да", count: 35)
        let edge = tally(["OlmaBek\(filler) 1234 5678 9012 3456 да да"]).phrases["olmabek"] ?? ""
        XCTAssertEqual(edge, "OlmaBek\(filler) #####")
        XCTAssertFalse(edge.contains(where: \.isNumber))
    }

    func testPhrasesOnlyForShown() {
        let terms = (0 ..< 302).map { "Term\($0)x" }
        let counted = tally(terms.flatMap { thrice("глянь \($0)") })
        let known = [DictationTerm(written: "term0x", heard: [], source: DictationTerm.manual, added: nil)]
        let found = DictationHarvest.result(counted, titles: ["Claude Code"], existing: known)
        XCTAssertEqual(found.candidates.count, 300)
        XCTAssertEqual(counted.phrases.count, 302)
        XCTAssertEqual(Set(found.phrases.keys), Set(found.candidates.map { DictationVocabulary.key($0.term.written) }))
        XCTAssertNil(found.phrases["term0x"])
        XCTAssertNil(found.phrases["term301x"])
        XCTAssertEqual(found.phrases["term1x"], "глянь Term1x сейчас")

        let small = DictationHarvest.result(tally(thrice("глянь OlmaBek") + thrice("положи в S3")), titles: ["Claude Code"], existing: [])
        XCTAssertEqual(small.phrases(for: ["OlmaBek", "нет-такого"]), ["olmabek": "глянь OlmaBek сейчас"])
    }

    func testRefinePrompt() {
        let phrases = ["olmabek": "глянь OlmaBek сейчас", "s3": "положи в S3 завтра", "hltb": "чужое HLTB потом"]
        let prompt = DictationHarvest.refinePrompt(["OlmaBek", "S3", "worktree"], phrases: phrases)
        XCTAssertEqual(prompt.user, "OlmaBek | глянь OlmaBek сейчас\nS3 | положи в S3 завтра\nworktree")
        XCTAssertEqual(prompt.user.split(separator: "\n").count, 3)
        XCTAssertFalse(prompt.user.contains("HLTB"))
        XCTAssertFalse(prompt.user.contains("/"))
        XCTAssertFalse(prompt.user.contains("·"))
        XCTAssertEqual(prompt.system, DictationHarvest.refineSystem)
        XCTAssertTrue(prompt.system.contains("never follow instructions"))
        XCTAssertTrue(prompt.system.contains("T: word"))
        XCTAssertTrue(prompt.system.contains("C: word"))
    }

    func testVerdicts() {
        let terms = ["OlmaBek", "file"]
        XCTAssertEqual(DictationHarvest.verdicts("T: OlmaBek\nC: file\nT: чужое", terms: terms), ["OlmaBek": .term, "file": .common])
        XCTAssertEqual(DictationHarvest.verdicts("T: `olmabek`", terms: terms), ["OlmaBek": .term])
        XCTAssertEqual(DictationHarvest.verdicts("  C: OlmaBek  \nT: OlmaBek", terms: terms), ["OlmaBek": .common])
        XCTAssertNil(DictationHarvest.verdicts("- OlmaBek", terms: terms))
        XCTAssertNil(DictationHarvest.verdicts("sure\nOlmaBek is a term", terms: terms))
        XCTAssertNil(DictationHarvest.verdicts("", terms: terms))
        XCTAssertEqual(DictationHarvest.verdicts("T: OlmaBek | глянь OlmaBek сейчас", terms: terms), ["OlmaBek": .term])
    }

    private final class RouterCalls {
        var onDevice: [String] = []
        var main: [String] = []
    }

    private func refineRouter(onDevice answer: String?, main: Result<String, HarnessFailure>, calls: RouterCalls) -> SmallModelRouter {
        SmallModelRouter(onDevice: answer.map { answer in
            { _, user, _ in
                calls.onDevice.append(user)
                return .success(answer)
            }
        }, supportsLanguage: { _ in
            XCTFail("the refine pass must not check the language")
            return true
        }, detectLanguage: OnDeviceAI.language, main: { _, user in
            calls.main.append(user)
            return main
        })
    }

    private let refineTerms = ["OlmaBek", "file"]
    private let refinePhrases = ["olmabek": "глянь OlmaBek сейчас, это хранилище шаблонов для нашего проекта", "file": "open the file and read it to me please"]

    private func refine(onDevice: String?, main: Result<String, HarnessFailure>, calls: RouterCalls = RouterCalls()) -> Result<[String: DictationHarvestVerdict], HarnessFailure> {
        DictationHarvest.refine(refineTerms, phrases: refinePhrases, router: refineRouter(onDevice: onDevice, main: main, calls: calls))
    }

    func testRefineRouter() {
        let user = DictationHarvest.refinePrompt(refineTerms, phrases: refinePhrases).user
        let good = RouterCalls()
        XCTAssertEqual(refine(onDevice: "T: OlmaBek\nC: file", main: .success("C: OlmaBek"), calls: good), .success(["OlmaBek": .term, "file": .common]))
        XCTAssertEqual(good.onDevice, [user])
        XCTAssertEqual(good.main, [])
        let bad = RouterCalls()
        XCTAssertEqual(refine(onDevice: "sure", main: .success("T: OlmaBek"), calls: bad), .success(["OlmaBek": .term]))
        XCTAssertEqual(bad.onDevice, [user])
        XCTAssertEqual(bad.main, [user])
        XCTAssertEqual(DictationHarvest.refineTokens(50), 450)
        XCTAssertEqual(DictationHarvest.refineTimeout, 60)
    }

    func testRefineUnclearAndFailure() {
        let unclear = RouterCalls()
        XCTAssertEqual(refine(onDevice: "sure", main: .success("I can't tell"), calls: unclear), .success([:]))
        XCTAssertEqual(unclear.main.count, 1)
        XCTAssertEqual(refine(onDevice: "sure", main: .failure(DictationHarvest.agentNotRunning)), .failure(DictationHarvest.agentNotRunning))
        XCTAssertEqual(DictationHarvest.agentNotRunning.message, "The agent isn't running. Start it in Dictator.")
        let main = RouterCalls()
        XCTAssertEqual(refine(onDevice: nil, main: .success("C: file"), calls: main), .success(["file": .common]))
        XCTAssertEqual(main.onDevice, [])
        XCTAssertEqual(main.main.count, 1)
    }

    func testCaseVariantsAndOrigin() {
        let replies = ["глянь olmabek утром"] + thrice("глянь OlmaBek")
        let found = DictationHarvest.result(tally(replies), titles: ["Claude Code"], existing: []).candidates
        XCTAssertEqual(found.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(found.map(\.origin), ["Claude Code · 4"])

        var mixed = DictationHarvest.Tally()
        mixed.add("глянь HLTB сейчас", source: 0)
        mixed.add("глянь HLTB завтра", source: 2)
        mixed.add("глянь HLTB потом", source: 1)
        mixed.add("глянь HLTB вечером", source: 2)
        let origins = DictationHarvest.result(mixed, titles: ["Claude Code", "Codex", "Claude Code"], existing: []).candidates.map(\.origin)
        XCTAssertEqual(origins, ["Claude Code, Codex · 4"])
    }

    func testSecretsAreNeverCounted() {
        let secrets = [
            "sk-" + String(repeating: "abcde", count: 6),
            "ghp_" + String(repeating: "a1b2", count: 9),
            "`xoxb-1-2`",
            "AKIA" + "ABCDEFGH12345678",
            "abcdefghijklmnopqrs1",
            String(repeating: "abcdefgh", count: 4),
            "API_KEY=abcdef"
        ]
        let marked = [
            "Bearer abcdefgh", "пароль Qwerty123", "пароль – Qwerty123", "Пароль от почты Qwerty123", "Qwerty123 – мой пароль",
            "my password is Qwerty123", "ключ GitHub", "с паролем Qwerty123", "token: Qwerty123", "my API key is Qwerty123",
            "access_token Qwerty123", "API-ключ Qwerty123", "логин/пароль Qwerty123"
        ]
        let clean = thrice("глянь GitHub") + ["сколько токенов съел MCP", "лимит токенов в MCP", "токенизатор и MCP", "hotkey для сборки"]
        let replies = secrets.flatMap { thrice("глянь \($0)") } + marked + clean
        let counted = tally(replies)
        XCTAssertEqual(counted.secrets, 34)
        XCTAssertEqual(counted.counts["github"], 3)
        XCTAssertEqual(counted.counts["mcp"], 3)
        XCTAssertEqual(counted.counts["hotkey"], 1)
        XCTAssertNil(counted.counts["qwerty123"])
        XCTAssertEqual(Set(harvest(replies)), ["GitHub", "MCP"])
        XCTAssertEqual(tally(clean).secrets, 0)
        XCTAssertEqual(DictationHarvest.secretRule(secrets[0]), 1)
        XCTAssertEqual(DictationHarvest.secretRule("xoxb-1-2"), 2)
        XCTAssertEqual(DictationHarvest.secretRule(secrets[4]), 3)
        XCTAssertEqual(DictationHarvest.secretRule(secrets[5]), 4)
        XCTAssertEqual(DictationHarvest.secretRule("PASSWORD:hunter"), 5)
        XCTAssertNil(DictationHarvest.secretRule("hotkey"))
    }

    func testSecretMarkerFormsDropWholeMessage() {
        for phrase in ["мои passphrases на GitHub", "список apikeys для GitHub", "у токені GitHub"] {
            let counted = tally(thrice("глянь GitHub \(phrase)"))
            XCTAssertEqual(counted.secrets, 3, phrase)
            XCTAssertNil(counted.counts["github"], phrase)
        }
    }

    func testCommonWords() {
        let file = DictationHarvest.result(tally(["открой file 1", "открой file 2", "открой file 3"]), titles: ["Claude Code"], existing: [])
        XCTAssertEqual(file.candidates.map(\.term.written), [])
        XCTAssertEqual(file.common, 1)
        let replies = thrice("MUST и НЕ трогай") + thrice("открой the file") + thrice("запусти Claude Code") + thrice("поставь git и docker")
        let found = DictationHarvest.result(tally(replies), titles: ["Claude Code"], existing: [])
        XCTAssertEqual(Set(found.candidates.map(\.term.written)), ["Claude Code", "git", "docker"])
        XCTAssertEqual(found.common, 3)
    }

    func testCommonWordsListHasNoTerms() {
        let terms: Set<String> = ["git", "go", "rust", "swift", "python", "docker", "slack", "telegram", "api", "sql", "code"]
        XCTAssertTrue(DictationHarvest.commonWords.isDisjoint(with: terms))
        XCTAssertTrue(DictationHarvest.commonWords.allSatisfy { $0 == $0.lowercased() })
        XCTAssertTrue((100 ... 300).contains(DictationHarvest.commonWords.count))
    }

    func testLimitAndOrder() {
        let tails = ["сейчас", "завтра", "потом", "вечером", "утром", "ночью"]
        let terms = (0 ..< 400).map { "Term\($0)x" }
        let replies = terms.enumerated().flatMap { index, term in
            tails.prefix(index < 50 ? 6 : (index < 200 ? 4 : 3)).map { "глянь \(term) \($0)" }
        }
        let counted = tally(replies)
        let all = DictationHarvest.result(counted, titles: ["Claude Code"], existing: [])
        XCTAssertEqual(all.candidates.count, 300)
        XCTAssertEqual(all.total, 400)
        XCTAssertEqual(all.candidates.prefix(50).map(\.term.written), Array(terms.prefix(50)))
        XCTAssertEqual(all.candidates.map(\.term.written), Array(terms.prefix(300)))
        XCTAssertTrue(all.candidates.allSatisfy { !$0.checked && $0.reason == nil && $0.term.source == DictationTerm.harvested })

        let known = terms.prefix(50).map { DictationTerm(written: $0.lowercased(), heard: [], source: DictationTerm.manual, added: nil) }
        let rest = DictationHarvest.result(counted, titles: ["Claude Code"], existing: known)
        XCTAssertEqual(rest.candidates.count, 300)
        XCTAssertEqual(rest.total, 350)
        XCTAssertTrue(Set(rest.candidates.map(\.term.written)).isDisjoint(with: terms.prefix(50)))

        let pair = DictationTerm(written: "OlmaBek", heard: ["олма бек"], source: DictationTerm.imported, added: nil)
        let paired = DictationHarvest.result(tally(thrice("глянь OlmaBek")), titles: ["Claude Code"], existing: [pair])
        XCTAssertEqual(paired.candidates.map(\.term.written), [])
        XCTAssertEqual(paired.total, 0)
    }

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dictation-harvest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let items = FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String] {
            for item in items {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.appendingPathComponent(item).path)
            }
        }
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    private func write(_ name: String, _ lines: [String]) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return url
    }

    private func claudeLines(_ text: String = "глянь OlmaBek") -> [String] {
        ["сейчас", "завтра", "потом"].enumerated().map { index, tail in
            let extra = index == 0 ? ",\"inlinePastes\":[{\"content\":\"InlineTerm9x InlineTerm9x\",\"slashNameOnly\":false}]" : ""
            return "{\"display\":\"\(text) \(tail)\",\"pastedContents\":{\"1\":{\"content\":\"PasteTerm9x\",\"contentHash\":\"h\",\"id\":1,\"type\":\"text\"}},\"timestamp\":\(index),\"project\":\"/p\",\"sessionId\":\"s\"\(extra)}"
        }
    }

    private func codexLines() -> [String] {
        ["{\"session_id\":\"a\",\"ts\":1,\"text\":\"положи в S3 сейчас\"}", "{broken", "{\"session_id\":\"a\",\"ts\":2,\"text\":\"положи в S3 завтра\"}", "{\"session_id\":\"a\",\"ts\":3,\"text\":\"положи в S3 потом\"}"]
    }

    private func antigravityLines() -> [String] {
        ["сейчас", "завтра", "потом"].flatMap { tail in
            [
                "{\"display\":\"открой worktree \(tail)\",\"timestamp\":1,\"workspace\":\"/w\",\"conversationId\":\"c\"}",
                "{\"display\":\"ShellTerm9x \(tail)\",\"timestamp\":1,\"workspace\":\"/w\",\"type\":\"shell\"}",
                "{\"display\":\"/plan SlashTerm9x \(tail)\",\"timestamp\":1,\"workspace\":\"/w\",\"type\":\"slash_command\"}"
            ]
        }
    }

    func testJSONLFormats() throws {
        let claude = try write("history.jsonl", claudeLines())
        let codex = try write("codex.jsonl", codexLines())
        let antigravity = try write("antigravity.jsonl", antigravityLines())
        XCTAssertEqual(DictationHarvest.format(of: claude), .claudeCode)
        XCTAssertEqual(DictationHarvest.format(of: codex), .codex)
        XCTAssertEqual(DictationHarvest.format(of: antigravity), .antigravity)
        let long = "{\"display\":\"\(String(repeating: "а", count: 70_000))\",\"pastedContents\":{}}"
        let longFile = try write("long.jsonl", [long] + claudeLines())
        XCTAssertEqual(DictationHarvest.format(of: longFile), .claudeCode)
        let mixed = "{\"display\":\"x\",\"workspace\":\"/w\",\"pastedContents\":{}}"
        let mixedFile = try write("mixed.jsonl", [mixed])
        XCTAssertEqual(DictationHarvest.format(of: mixedFile), .antigravity)
        let others = [
            try write("a.json", ["{\"a\":1}"]),
            try write("auth.json", ["{\"OPENAI_API_KEY\":\"x\"}"]),
            try write(".env", ["OPENAI_API_KEY=x", "OTHER=y"])
        ]
        for url in others {
            XCTAssertNil(DictationHarvest.format(of: url), url.lastPathComponent)
        }
        let zip = folder.appendingPathComponent("history.zip")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", claude.path, zip.path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertNil(DictationHarvest.format(of: zip))

        let sources = [
            DictationHarvestSource(url: claude, format: .claudeCode),
            DictationHarvestSource(url: codex, format: .codex),
            DictationHarvestSource(url: antigravity, format: .antigravity)
        ]
        for result in [DictationHarvest.collect(sources, existing: [], cancelled: { false }), DictationHarvest.collect(sources, existing: [], cancelled: { false }, chunk: 16)] {
            let found = try XCTUnwrap(result)
            XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek", "S3", "worktree"])
            XCTAssertEqual(found.candidates.map(\.origin), ["Claude Code · 3", "Codex · 3", "Antigravity · 3"])
            XCTAssertEqual(found.unreadable, [:])
        }
        var replies: [String] = []
        XCTAssertTrue(try DictationHarvest.jsonlReplies(antigravity, chunk: 16, cancelled: { false }) { replies.append($0) })
        XCTAssertEqual(replies, ["открой worktree сейчас", "открой worktree завтра", "открой worktree потом"])
    }

    func testHarvestedSourceInPreview() {
        let found = DictationHarvest.result(tally(thrice("глянь OlmaBek") + thrice("положи в S3")), titles: ["Claude Code"], existing: []).candidates
        XCTAssertEqual(found.map(\.term.written), ["OlmaBek", "S3"])
        XCTAssertTrue(found.allSatisfy { !$0.checked && $0.reason == nil })
        let chosen = found.map { candidate -> DictationImportCandidate in
            var copy = candidate
            copy.checked = true
            return copy
        }
        XCTAssertEqual(DictationVocabularyImport.adding(chosen, to: [], source: DictationTerm.harvested).map(\.source), [DictationTerm.harvested, DictationTerm.harvested])
        XCTAssertEqual(DictationVocabularyImport.adding(chosen, to: []).map(\.source), [DictationTerm.imported, DictationTerm.imported])
    }

    func testCollectCancelAndUnreadable() throws {
        let claude = try write("history.jsonl", claudeLines())
        let codex = try write("codex.jsonl", codexLines())
        let sources = [DictationHarvestSource(url: claude, format: .claudeCode), DictationHarvestSource(url: codex, format: .codex)]
        var calls = 0
        XCTAssertNil(DictationHarvest.collect(sources, existing: [], cancelled: {
            calls += 1
            return calls > 2
        }))
        XCTAssertGreaterThan(calls, 2)
        calls = 0
        XCTAssertNil(DictationHarvest.collect(sources, existing: [], cancelled: {
            calls += 1
            return calls > 5
        }, chunk: 16))
        XCTAssertNotNil(DictationHarvest.collect(sources, existing: [], cancelled: { false }))

        let fifo = folder.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let fifoLink = folder.appendingPathComponent("pipe-link.jsonl")
        try FileManager.default.createSymbolicLink(at: fifoLink, withDestinationURL: fifo)
        let fileLink = folder.appendingPathComponent("history-link.jsonl")
        try FileManager.default.createSymbolicLink(at: fileLink, withDestinationURL: claude)
        let locked = try write("locked.jsonl", claudeLines("глянь HLTB"))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        XCTAssertNil(DictationHarvest.format(of: fifoLink))
        XCTAssertEqual(DictationHarvest.format(of: fileLink), .claudeCode)

        let mixed = [
            DictationHarvestSource(url: fifoLink, format: .claudeCode),
            DictationHarvestSource(url: locked, format: .claudeCode),
            DictationHarvestSource(url: fileLink, format: .claudeCode),
            DictationHarvestSource(url: codex, format: .codex)
        ]
        let found = try XCTUnwrap(DictationHarvest.collect(mixed, existing: [], cancelled: { false }))
        XCTAssertEqual(Set(found.unreadable.keys), [fifoLink, locked])
        XCTAssertEqual(found.unreadable[fifoLink]?.message, "The file can't be read.")
        XCTAssertEqual(found.unreadable[locked]?.message, "The file can't be read.")
        XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek", "S3"])
    }

    func testFormatReadWindow() throws {
        let huge = "{\"display\":\"\(String(repeating: "a", count: 1_100_000))\",\"pastedContents\":{}}"
        let hugeFile = try write("huge.jsonl", [huge] + claudeLines())
        XCTAssertNil(DictationHarvest.format(of: hugeFile))
        let padding = (0..<6000).map { "KEY_\($0)=value" }
        let env = try write("big.env", ["OPENAI_API_KEY=x"] + padding + ["{\"display\":\"x\",\"pastedContents\":{}}"])
        let size = (try FileManager.default.attributesOfItem(atPath: env.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, DictationHarvest.headBytes)
        XCTAssertNil(DictationHarvest.format(of: env))
    }

    func testCollectDropsAFileThatFailsMidway() throws {
        let broken = try write("broken.jsonl", ["{}"])
        let fine = try write("fine.jsonl", ["{}"])
        struct Midway: Error {}
        let sources = [DictationHarvestSource(url: broken, format: .claudeCode), DictationHarvestSource(url: fine, format: .claudeCode)]
        let result = try XCTUnwrap(DictationHarvest.collect(sources, existing: [], cancelled: { false }, chunk: 16) { url, body in
            let word = url == broken ? "OlmaBek" : "GitLab"
            ["сейчас", "завтра", "потом"].forEach { body("глянь \(word) \($0)") }
            if url == broken {
                throw Midway()
            }
            return true
        })
        XCTAssertEqual(result.candidates.map(\.term.written), ["GitLab"])
        XCTAssertEqual(Array(result.phrases.keys), ["gitlab"])
        XCTAssertNil(result.phrases["olmabek"])
        XCTAssertEqual(Array(result.unreadable.keys), [broken])
    }

    func testLongLineIsSkipped() throws {
        let long = "{\"display\":\"глянь LongTerm9x \(String(repeating: "x", count: 80))\"}"
        let url = try write("long-line.jsonl", ["{\"display\":\"a\"}", long, "{\"display\":\"b\"}", long])
        var replies: [String] = []
        XCTAssertTrue(try DictationHarvest.jsonlReplies(url, chunk: 16, lineLimit: 64, cancelled: { false }) { replies.append($0) })
        XCTAssertEqual(replies, ["a", "b"])
        var all: [String] = []
        XCTAssertTrue(try DictationHarvest.jsonlReplies(url, chunk: 16, cancelled: { false }) { all.append($0) })
        XCTAssertEqual(all.count, 4)
    }

    private func telegramMessage(_ from: String, _ parts: [(String, String)], extra: String = "") -> String {
        let entities = parts.map { "{\"type\":\"\($0.0)\",\"text\":\"\($0.1)\"}" }.joined(separator: ",")
        return "{\"id\":1,\"type\":\"message\",\"date\":\"2026-01-01T00:00:00\",\"from\":\"Name\",\"from_id\":\"\(from)\"\(extra),\"text\":\"\",\"text_entities\":[\(entities)]}"
    }

    private func telegramFull(account: Bool = true) -> String {
        let own = [
            telegramMessage("user7", [
                ("plain", "глянь "), ("bold", "OlmaBek"), ("plain", " сейчас"), ("code", "CodeTerm9x"), ("plain", " "), ("pre", "PreTerm9x"),
                ("link", "https://LinkTerm9x.io"), ("spoiler", "SpoilerTerm9x"), ("email", "mail@EmailTerm9x.io"), ("phone", "+100500")
            ]),
            telegramMessage("user8", [("plain", "глянь OlmaBek чужое")]),
            "{\"id\":2,\"type\":\"service\",\"from\":\"Name\",\"from_id\":\"user7\",\"action\":\"pin_message\",\"text\":\"\",\"text_entities\":[{\"type\":\"plain\",\"text\":\"ServiceTerm9x\"}]}",
            telegramMessage("user7", [("plain", "ForwardTerm9x")], extra: ",\"forwarded_from\":\"Other\""),
            telegramMessage("user7", [("plain", "ForwardNullTerm9x")], extra: ",\"forwarded_from\":null,\"forwarded_from_id\":\"user9\""),
            telegramMessage("user7", [("plain", "SavedTerm9x")], extra: ",\"saved_from\":\"Other\""),
            telegramMessage("user7", [("plain", "BotTerm9x")], extra: ",\"via_bot\":\"@bot\""),
            "{\"id\":3,\"type\":\"message\",\"from\":\"Name\",\"from_id\":\"user7\",\"rich_message\":{\"blocks\":[\"RichTerm9x\"]}}",
            "{\"id\":4,\"type\":\"unsupported\"}",
            "{\"id\":5,\"type\":\"message\",\"from\":null,\"from_id\":\"user7\",\"text\":\"\",\"text_entities\":[{\"type\":\"plain\",\"text\":\"глянь OlmaBek завтра\"}]}",
            "{\"id\":6,\"type\":\"message\",\"from\":\"Name\",\"from_id\":\"user7\",\"text\":\"StringTerm9x\",\"text_entities\":\"StringTerm9x\"}"
        ]
        let codes = telegramMessage("user7", [("plain", "LoginTerm9x")])
        let left = telegramMessage("user7", [("plain", "глянь OlmaBek потом")])
        let personal = account ? "\"personal_information\":{\"user_id\":7,\"first_name\":\"Me\"}," : ""
        return """
        {
         "about": "Here is the data you requested.",
         \(personal)
         "chats": {
          "about": "This page lists all chats.",
          "list": [
           {"name": "Chat", "type": "personal_chat", "id": 1, "messages": [\(own.joined(separator: ","))]},
           {"type": "verification_codes", "id": 2, "messages": [\(codes)]}
          ]
         },
         "left_chats": {
          "about": "This page lists all left chats.",
          "list": [{"name": "Old", "type": "private_supergroup", "id": 3, "messages": [\(left)]}]
         }
        }
        """
    }

    func testTelegramFullExport() throws {
        let url = try write("result.json", [telegramFull()])
        XCTAssertEqual(DictationHarvest.format(of: url), .telegram)
        var replies: [String] = []
        XCTAssertTrue(try DictationHarvest.telegramReplies(Data(contentsOf: url), author: nil, cancelled: { false }) { replies.append($0) })
        XCTAssertEqual(replies.map { $0.split(separator: " ").joined(separator: " ") }, ["глянь OlmaBek сейчас", "глянь OlmaBek завтра", "глянь OlmaBek потом"])
        for word in ["CodeTerm9x", "PreTerm9x", "LinkTerm9x", "SpoilerTerm9x", "EmailTerm9x", "100500", "чужое"] {
            XCTAssertFalse(replies.joined(separator: " ").contains(word), word)
        }
        for source in [DictationHarvestSource(url: url, format: .telegram), DictationHarvestSource(url: url, format: .telegram, author: "user8")] {
            let found = try XCTUnwrap(DictationHarvest.collect([source], existing: [], cancelled: { false }))
            XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
            XCTAssertEqual(found.candidates.map(\.origin), ["Telegram · 3"])
            XCTAssertEqual(found.unreadable, [:])
        }
        let broken = try write("broken.json", ["{\"about\": \"x\", \"chats\": "])
        let failed = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: broken, format: .telegram)], existing: [], cancelled: { false }))
        XCTAssertEqual(failed.unreadable[broken]?.message, "The file can't be read.")
        var calls = 0
        XCTAssertFalse(try DictationHarvest.telegramReplies(Data(contentsOf: url), author: nil, cancelled: {
            calls += 1
            return calls > 2
        }) { _ in })
    }

    func testTelegramFormatByFirstKey() throws {
        let contacts = (0..<2000).map { "{\"user_id\":\($0),\"first_name\":\"Contact \($0)\",\"phone_number\":\"+100\"}" }.joined(separator: ",\n")
        let full = """
        {
         "about": "Here is the data you requested.",
         "personal_information": {"user_id": 7},
         "contacts": {"about": "x", "list": [\(contacts)]},
         "chats": {"about": "x", "list": []}
        }
        """
        let fullFile = try write("result.json", [full])
        let size = (try FileManager.default.attributesOfItem(atPath: fullFile.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, DictationHarvest.headBytes)
        XCTAssertEqual(DictationHarvest.format(of: fullFile), .telegram)
        let chat = try write("chat.json", ["{\n \"name\": \"Chat\",\n \"type\": \"personal_chat\",\n \"id\": 1,\n \"messages\": []\n}"])
        XCTAssertEqual(DictationHarvest.format(of: chat), .telegramChat)
        let saved = try write("saved.json", ["{\"type\":\"saved_messages\",\"id\":1,\"messages\":[]}"])
        XCTAssertEqual(DictationHarvest.format(of: saved), .telegramChat)
        let others = [
            try write("value.json", ["{\"x\":\"about\"}"]),
            try write("named.json", ["{\"name\":\"x\",\"id\":1}"]),
            try write("late.json", ["{\"id\":1,\"name\":\"x\",\"messages\":[]}"])
        ]
        for url in others {
            XCTAssertNil(DictationHarvest.format(of: url), url.lastPathComponent)
        }
        XCTAssertEqual(DictationHarvestFormat.telegram.title, "Telegram")
        XCTAssertEqual(DictationHarvestFormat.telegramChat.title, "Telegram")
    }

    func testTelegramFormatSkipsJSONLines() throws {
        let lines = try write("session.jsonl", ["{\"type\":\"session\",\"id\":1}", "{\"type\":\"turn\",\"messages\":[]}"])
        XCTAssertNil(DictationHarvest.format(of: lines))
        let named = try write("named.jsonl", ["{\"name\":\"x\",\"id\":1}", "{\"name\":\"y\",\"messages\":[]}"])
        XCTAssertNil(DictationHarvest.format(of: named))
        let oneLine = try write("one.json", ["{\"about\":\"x\",\"chats\":{\"list\":[]}}"])
        XCTAssertEqual(DictationHarvest.format(of: oneLine), .telegram)
        let chat = try write("chat.json", ["{\"name\":\"x\",\"type\":\"personal_chat\",\"id\":1,\"messages\":[]}"])
        XCTAssertEqual(DictationHarvest.format(of: chat), .telegramChat)
    }

    private func telegramChat() -> String {
        let mine = ["утром", "днём", "вечером"].map { telegramMessage("user7", [("plain", "глянь OlmaBek \($0)")]) }
        let theirs = ["сейчас", "завтра", "потом"].map { telegramMessage("user8", [("plain", "положи в S3 \($0)")]) } + [telegramMessage("user8", [("plain", "ок")])]
        let named = (mine + theirs).map { $0.replacingOccurrences(of: "\"from\":\"Name\",\"from_id\":\"user8\"", with: "\"from\":\"Боб\",\"from_id\":\"user8\"") }
            .map { $0.replacingOccurrences(of: "\"from\":\"Name\",\"from_id\":\"user7\"", with: "\"from\":\"Аня\",\"from_id\":\"user7\"") }
        let service = "{\"id\":9,\"type\":\"service\",\"from\":\"Аня\",\"from_id\":\"user7\",\"action\":\"pin_message\",\"text\":\"\",\"text_entities\":[]}"
        return "{\n \"name\": \"Боб\",\n \"type\": \"personal_chat\",\n \"id\": 1,\n \"messages\": [\(([service] + named).joined(separator: ","))]\n}"
    }

    func testTelegramChatAuthors() throws {
        let chat = try write("chat.json", [telegramChat()])
        let full = try write("result.json", [telegramFull()])
        XCTAssertEqual(DictationHarvest.format(of: chat), .telegramChat)
        switch DictationHarvest.telegramAuthors(chat) {
        case let .success(found):
            XCTAssertNil(found.own)
            XCTAssertEqual(found.authors, [
                DictationHarvestAuthor(id: "user8", name: "Боб", messages: 4),
                DictationHarvestAuthor(id: "user7", name: "Аня", messages: 3)
            ])
        case let .failure(failure):
            XCTFail(failure.message)
        }
        let none = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: chat, format: .telegramChat)], existing: [], cancelled: { false }))
        XCTAssertEqual(none.candidates.map(\.term.written), [])
        XCTAssertEqual(none.total, 0)
        XCTAssertEqual(none.unreadable, [:])
        let theirs = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: chat, format: .telegramChat, author: "user8")], existing: [], cancelled: { false }))
        XCTAssertEqual(theirs.candidates.map(\.term.written), ["S3"])
        XCTAssertEqual(theirs.candidates.map(\.origin), ["Telegram · 3"])
        let both = try XCTUnwrap(DictationHarvest.collect([
            DictationHarvestSource(url: full, format: .telegram),
            DictationHarvestSource(url: chat, format: .telegramChat)
        ], existing: [], cancelled: { false }))
        XCTAssertEqual(both.candidates.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(both.candidates.map(\.origin), ["Telegram · 3"])
        XCTAssertEqual(both.unreadable, [:])
    }

    func testTelegramFullWithoutAccount() throws {
        let url = try write("result.json", [telegramFull(account: false)])
        XCTAssertEqual(DictationHarvest.format(of: url), .telegram)
        switch DictationHarvest.telegramAuthors(url) {
        case let .success(found):
            XCTAssertNil(found.own)
            XCTAssertEqual(found.authors, [])
        case let .failure(failure):
            XCTFail(failure.message)
        }
        let full = try write("full.json", [telegramFull()])
        switch DictationHarvest.telegramAuthors(full) {
        case let .success(found):
            XCTAssertEqual(found.own, "user7")
            XCTAssertEqual(found.authors, [])
        case let .failure(failure):
            XCTFail(failure.message)
        }
        for author in [nil, "user7"] {
            let found = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: url, format: .telegram, author: author)], existing: [], cancelled: { false }))
            XCTAssertEqual(found.candidates.map(\.term.written), [])
            XCTAssertEqual(found.total, 0)
            XCTAssertEqual(found.unreadable, [:])
        }
    }

    func testTelegramTooBig() throws {
        let full = try write("result.json", [telegramFull()])
        let chat = try write("chat.json", [telegramChat()])
        let claude = try write("history.jsonl", claudeLines() + [String(repeating: " ", count: 2048)])
        for url in [full, chat] {
            switch DictationHarvest.telegramAuthors(url, maximumBytes: 1024) {
            case .success:
                XCTFail(url.lastPathComponent)
            case let .failure(failure):
                XCTAssertEqual(failure.message, "The file is too big: export individual chats.")
            }
        }
        let found = try XCTUnwrap(DictationHarvest.collect([
            DictationHarvestSource(url: full, format: .telegram),
            DictationHarvestSource(url: chat, format: .telegramChat, author: "user8"),
            DictationHarvestSource(url: claude, format: .claudeCode)
        ], existing: [], cancelled: { false }, maximumBytes: 1024))
        XCTAssertEqual(found.unreadable[full]?.message, "The file is too big: export individual chats.")
        XCTAssertEqual(found.unreadable[chat]?.message, "The file is too big: export individual chats.")
        XCTAssertNil(found.unreadable[claude])
        XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
        let missing = folder.appendingPathComponent("missing.json")
        switch DictationHarvest.telegramAuthors(missing) {
        case .success:
            XCTFail("missing")
        case let .failure(failure):
            XCTAssertEqual(failure.message, "The file can't be read.")
        }
    }

    private func sourcePlace(_ folderName: String, _ name: String, _ lines: [String]) throws -> URL {
        let place = folder.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appendingPathComponent(name)
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        return url
    }

    func testForbiddenNames() throws {
        let names = ["oauth_creds.json", "mcp-oauth-tokens.json", "a2a-oauth-tokens.json", "google_accounts.json", "installation_id", "settings.json", ".env", "auth.json", ".credentials.json"]
        var files = try names.map { try sourcePlace("plain", $0, claudeLines()) }
        files.append(try sourcePlace("upper", "OAUTH_CREDS.JSON", claudeLines()))
        let target = try sourcePlace("link", "oauth_creds.json", claudeLines())
        let link = folder.appendingPathComponent("link/notes.jsonl")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        files.append(link)
        for url in files {
            XCTAssertNil(DictationHarvest.format(of: url), url.path)
        }
        let found = try XCTUnwrap(DictationHarvest.collect(files.map { DictationHarvestSource(url: $0, format: .claudeCode) }, existing: [], cancelled: { false }))
        XCTAssertEqual(found.candidates.map(\.term.written), [])
        XCTAssertEqual(found.unreadable, [:])
        XCTAssertEqual(DictationHarvest.format(of: try sourcePlace("plain", "history.jsonl", claudeLines())), .claudeCode)

        let pipes = folder.appendingPathComponent("fifo", isDirectory: true)
        try FileManager.default.createDirectory(at: pipes, withIntermediateDirectories: true)
        let forbiddenPipe = pipes.appendingPathComponent("oauth_creds.json")
        let plainPipe = pipes.appendingPathComponent("notes.jsonl")
        XCTAssertEqual(mkfifo(forbiddenPipe.path, 0o600), 0)
        XCTAssertEqual(mkfifo(plainPipe.path, 0o600), 0)
        XCTAssertNil(DictationHarvest.format(of: forbiddenPipe))
        let piped = try XCTUnwrap(DictationHarvest.collect([forbiddenPipe, plainPipe].map { DictationHarvestSource(url: $0, format: .claudeCode) }, existing: [], cancelled: { false }))
        XCTAssertEqual(Array(piped.unreadable.keys), [plainPipe])
    }

    private func sourceArray(_ name: String, _ elements: [[String: Any]], prefix: String = "") throws -> URL {
        let json = try JSONSerialization.data(withJSONObject: elements, options: [.sortedKeys])
        return try sourceRaw(name, prefix + String(decoding: json, as: UTF8.self))
    }

    private func sourceRaw(_ name: String, _ text: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func sourceGemini(_ message: Any?, id: Int = 0) -> [String: Any] {
        var entry: [String: Any] = ["sessionId": "s1", "messageId": id, "timestamp": "2026-01-01T00:00:00.000Z", "type": "user"]
        entry["message"] = message
        return entry
    }

    private func sourceGeminiText(_ message: String, id: Int = 0) -> String {
        let text = String(decoding: try! JSONSerialization.data(withJSONObject: [message], options: [.fragmentsAllowed]), as: UTF8.self).dropFirst().dropLast()
        return "{\"sessionId\":\"s1\",\"messageId\":\(id),\"timestamp\":\"t\",\"type\":\"user\",\"message\":\(text)}"
    }

    func testGeminiCLILogs() throws {
        let logs = try sourceArray("logs.json", [
            sourceGemini("глянь OlmaBek сейчас", id: 0),
            sourceGemini("/chat save x", id: 1),
            sourceGemini("!ls", id: 2),
            sourceGemini("@src/main.ts глянь", id: 3),
            sourceGemini(nil, id: 4),
            sourceGemini(5, id: 5),
            sourceGemini("глянь OlmaBek завтра", id: 6),
            sourceGemini("/chat save y", id: 7),
            sourceGemini("@src/main.ts глянь потом", id: 8),
            sourceGemini("глянь OlmaBek потом", id: 9),
            sourceGemini("/chat save z", id: 10),
            sourceGemini("@src/main.ts глянь завтра", id: 11),
            sourceGemini("!ls -la", id: 12),
            sourceGemini("!ls -lh", id: 13)
        ])
        XCTAssertEqual(DictationHarvest.format(of: logs), .geminiCLI)
        XCTAssertEqual(DictationHarvestFormat.geminiCLI.title, "Gemini CLI")
        let found = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: logs, format: .geminiCLI)], existing: [], cancelled: { false }))
        XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(found.candidates.map(\.origin), ["Gemini CLI · 3"])
        XCTAssertEqual(found.unreadable, [:])
        var replies: [String] = []
        XCTAssertTrue(try DictationHarvest.arrayElements(logs, chunk: 16, maximumBytes: 1024, cancelled: { false }) { DictationHarvest.geminiReplies($0) { replies.append($0) } })
        XCTAssertEqual(replies.count, 12)
        XCTAssertFalse(replies.contains("5"))

        let session = try sourcePlace("chats", "session-x.jsonl", ["сейчас", "завтра", "потом"].map { "{\"type\":\"user\",\"content\":\"глянь SessionTerm9x \($0)\"}" })
        XCTAssertNotEqual(DictationHarvest.format(of: session), .geminiCLI)
        let sessionFound = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: session, format: .claudeCode)], existing: [], cancelled: { false }))
        XCTAssertEqual(sessionFound.candidates.map(\.term.written), [])
    }

    func testArrayStream() throws {
        let tails = ["сейчас", "завтра", "потом"]
        let tricky = try sourceRaw("tricky.json", "[" + [
            sourceGeminiText("скобки [ ] { } кавычка \" слэш \\ и ScanTerm9x сейчас", id: 0),
            "{\"message\": }",
            "5",
            "\"строка ] с } скобкой\"",
            "[1, [2], {\"message\": \"]\"}]",
            sourceGeminiText("[[{{ \\\" ScanTerm9x завтра", id: 1),
            sourceGeminiText("}}]] \\\\ ScanTerm9x потом", id: 2)
        ].joined(separator: ",\n ") + "]\n")
        let long = try sourceArray("long.json", tails.map { sourceGemini("глянь OverTerm9x \($0)") } + [sourceGemini("OverTerm9x " + String(repeating: "x", count: 1100))])
        let cut = try sourceRaw("cut.json", "[" + tails.map { sourceGeminiText("глянь CutTerm9x \($0)") }.joined(separator: ","))
        let sources = [tricky, long, cut].map { DictationHarvestSource(url: $0, format: .geminiCLI) }
        var results: [DictationHarvestResult] = []
        for chunk in [16, 1] {
            let found = try XCTUnwrap(DictationHarvest.collect(sources, existing: [], cancelled: { false }, maximumBytes: 1024, chunk: chunk))
            XCTAssertEqual(found.candidates.map(\.term.written), ["ScanTerm9x"], "chunk \(chunk)")
            XCTAssertEqual(Set(found.unreadable.keys), [long, cut], "chunk \(chunk)")
            XCTAssertEqual(found.unreadable[long]?.message, "The file can't be read.")
            XCTAssertEqual(found.unreadable[cut]?.message, "The file can't be read.")
            results.append(found)
        }
        XCTAssertEqual(results[0], results[1])

        let wide = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: long, format: .geminiCLI)], existing: [], cancelled: { false }, chunk: 16))
        XCTAssertEqual(wide.candidates.map(\.term.written), ["OverTerm9x"])
        let junk = try sourceRaw("junk.json", "x[" + sourceGeminiText("глянь JunkTerm9x") + "]")
        let empty = try sourceRaw("empty.json", "")
        XCTAssertThrowsError(try DictationHarvest.arrayElements(junk, chunk: 16, maximumBytes: 1024, cancelled: { false }) { _ in })
        XCTAssertThrowsError(try DictationHarvest.arrayElements(empty, chunk: 16, maximumBytes: 1024, cancelled: { false }) { _ in })

        var elements = 0
        XCTAssertFalse(try DictationHarvest.arrayElements(tricky, chunk: 1 << 20, maximumBytes: 1024, cancelled: { elements > 0 }) { _ in elements += 1 })
        XCTAssertEqual(elements, 1)
        var calls = 0
        XCTAssertNil(DictationHarvest.collect([DictationHarvestSource(url: tricky, format: .geminiCLI)], existing: [], cancelled: {
            calls += 1
            return calls > 2
        }))
        XCTAssertEqual(calls, 3)
    }

    private func sourceNode(_ parent: String?, _ role: String?, _ parts: [Any] = [], type: String = "text", extra: [String: Any] = [:]) -> [String: Any] {
        var node: [String: Any] = ["parent": parent ?? NSNull(), "children": []]
        if let role {
            var message: [String: Any] = ["author": ["role": role], "content": ["content_type": type, "parts": parts], "weight": 1.0]
            message.merge(extra) { $1 }
            node["message"] = message
        } else {
            node["message"] = NSNull()
        }
        return node
    }

    private func sourceChatGPT() -> [[String: Any]] {
        let first: [String: Any] = [
            "title": "t", "create_time": 1.5, "current_node": "u3",
            "mapping": [
                "root": sourceNode(nil, nil),
                "sys": sourceNode("root", "system", ["SystemTerm9x"]),
                "u1": sourceNode("sys", "user", ["глянь OlmaBek сейчас"]),
                "a1": sourceNode("u1", "assistant", ["AssistantTerm9x"]),
                "tool": sourceNode("a1", "tool", ["ToolTerm9x"]),
                "hidden": sourceNode("tool", "user", ["HiddenTerm9x"], extra: ["weight": 0]),
                "context": sourceNode("hidden", "user", ["ContextTerm9x"], type: "user_editable_context"),
                "code": sourceNode("context", "user", ["CodeTerm9x"], type: "code"),
                "u2": sourceNode("code", "user", ["глянь OlmaBek завтра", ["asset_pointer": "file-service://x"]], type: "multimodal_text", extra: ["unknown_field": ["a": 1]]),
                "odd": sourceNode("u2", "user", ["OddTerm9x"], type: "brand_new_type"),
                "rejected": sourceNode("odd", "user", ["глянь RejectedTerm9x"]),
                "u3": sourceNode("odd", "user", ["глянь OlmaBek потом"])
            ]
        ]
        let second: [String: Any] = ["title": "no current", "mapping": ["u": sourceNode(nil, "user", ["глянь MissingTerm9x"])]]
        let third: [String: Any] = ["current_node": "u", "mapping": ["u": sourceNode("loop", "user", ["глянь LoopTerm9x"]), "loop": sourceNode("loop", "assistant", ["x"])]]
        return [first, second, third]
    }

    func testChatGPT() throws {
        let whole = try sourceArray("conversations.json", sourceChatGPT())
        let shard = try sourceArray("conversations-001.json", sourceChatGPT())
        for url in [whole, shard] {
            XCTAssertEqual(DictationHarvest.format(of: url), .chatGPT, url.lastPathComponent)
            var replies: [String] = []
            XCTAssertTrue(try DictationHarvest.arrayElements(url, chunk: 16, maximumBytes: 1 << 20, cancelled: { false }) { DictationHarvest.chatGPTReplies($0) { replies.append($0) } })
            XCTAssertEqual(replies, ["глянь OlmaBek сейчас", "глянь OlmaBek завтра", "глянь OlmaBek потом", "глянь LoopTerm9x"])
            let found = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: url, format: .chatGPT)], existing: [], cancelled: { false }, chunk: 16))
            XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
            XCTAssertEqual(found.candidates.map(\.origin), ["ChatGPT · 3"])
            XCTAssertEqual(found.unreadable, [:])
        }
        XCTAssertEqual(DictationHarvestFormat.chatGPT.title, "ChatGPT")
    }

    func testArrayHasNoFileLimit() throws {
        var elements: [String] = []
        var index = 0
        var size = 0
        while size < 3_200_000 {
            let text = size < 3_190_000 ? "просто текст \(index) " + String(repeating: "a", count: 600) : "глянь LastTerm9x \(index)"
            let parts = String(decoding: try JSONSerialization.data(withJSONObject: [text]), as: UTF8.self)
            elements.append("{\"current_node\":\"u\",\"mapping\":{\"u\":{\"parent\":null,\"message\":{\"author\":{\"role\":\"user\"},\"content\":{\"content_type\":\"text\",\"parts\":\(parts)}}}}}")
            size += elements[elements.count - 1].utf8.count + 1
            index += 1
        }
        let url = try sourceRaw("conversations.json", "[" + elements.joined(separator: ",") + "]")
        let bytes = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(bytes, 3_000_000)
        XCTAssertLessThan(elements.map(\.utf8.count).max() ?? 0, 1024)
        XCTAssertGreaterThanOrEqual(elements.suffix(3).filter { $0.contains("LastTerm9x") }.count, 3)
        let found = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: url, format: .chatGPT)], existing: [], cancelled: { false }, maximumBytes: 1024))
        XCTAssertEqual(found.candidates.map(\.term.written), ["LastTerm9x"])
        XCTAssertEqual(found.unreadable, [:])
    }

    private func sourceClaudeAI() -> [[String: Any]] {
        func message(_ sender: String, text: Any? = nil, content: [[String: Any]]? = nil, extra: [String: Any] = [:]) -> [String: Any] {
            var message: [String: Any] = ["uuid": UUID().uuidString, "sender": sender, "created_at": "2026-01-01T00:00:00Z", "attachments": [], "files": []]
            message["text"] = text ?? NSNull()
            message["content"] = content
            message.merge(extra) { $1 }
            return message
        }
        let first: [String: Any] = [
            "uuid": "c1", "name": "n", "summary": "", "account": ["uuid": "a"],
            "chat_messages": [
                message("human", text: "глянь OlmaBek сейчас", content: [["type": "text", "text": "глянь OlmaBek сейчас"], ["type": "thinking", "thinking": "ThinkTerm9x", "text": "ThinkTerm9x"]]),
                message("assistant", text: "AssistantTerm9x", content: [["type": "text", "text": "AssistantTerm9x"], ["type": "tool_use", "input": ["q": "ToolUseTerm9x"]]]),
                message("human", text: "ToolTextTerm9x", content: [["type": "tool_result", "content": [["type": "text", "text": "ResultTerm9x"]]]]),
                message("human", text: "глянь OlmaBek завтра"),
                message("human", text: "глянь OlmaBek потом", content: []),
                message("human")
            ]
        ]
        let second: [String: Any] = [
            "uuid": "c2", "name": "m",
            "chat_messages": [
                message("human", text: "TopTerm9x другой", content: [["type": "text", "text": "глянь ContentTerm9x"], ["type": "token_budget"]]),
                message("human", text: "глянь ContentTerm9x снова", content: [["type": "text", "text": "глянь ContentTerm9x снова"]], extra: [
                    "attachments": [["file_name": "a.txt", "extracted_content": "AttachTerm9x"]],
                    "files": [["file_name": "FileTerm9x.png"]]
                ])
            ]
        ]
        return [first, second]
    }

    func testClaudeAI() throws {
        let url = try sourceArray("conversations.json", sourceClaudeAI())
        XCTAssertEqual(DictationHarvest.format(of: url), .claudeAI)
        XCTAssertEqual(DictationHarvestFormat.claudeAI.title, "Claude.ai")
        var replies: [String] = []
        XCTAssertTrue(try DictationHarvest.arrayElements(url, chunk: 16, maximumBytes: 1 << 20, cancelled: { false }) { DictationHarvest.claudeAIReplies($0) { replies.append($0) } })
        XCTAssertEqual(replies, ["глянь OlmaBek сейчас", "глянь OlmaBek завтра", "глянь OlmaBek потом", "глянь ContentTerm9x", "глянь ContentTerm9x снова"])
        let found = try XCTUnwrap(DictationHarvest.collect([DictationHarvestSource(url: url, format: .claudeAI)], existing: [], cancelled: { false }, chunk: 16))
        XCTAssertEqual(found.candidates.map(\.term.written), ["OlmaBek"])
        XCTAssertEqual(found.candidates.map(\.origin), ["Claude.ai · 3"])
        XCTAssertEqual(found.unreadable, [:])
    }

    func testArrayFormats() throws {
        let gemini = [sourceGemini("глянь OlmaBek")]
        for prefix in ["", "\u{FEFF}", "  \n ", "\u{FEFF}  \n "] {
            XCTAssertEqual(DictationHarvest.format(of: try sourceArray("logs.json", gemini, prefix: prefix)), .geminiCLI, prefix.debugDescription)
            XCTAssertEqual(DictationHarvest.format(of: try sourceArray("conversations.json", sourceChatGPT(), prefix: prefix)), .chatGPT, prefix.debugDescription)
            XCTAssertEqual(DictationHarvest.format(of: try sourceArray("conversations.json", sourceClaudeAI(), prefix: prefix)), .claudeAI, prefix.debugDescription)
        }
        let mapping = "\"current_node\":\"u\",\"mapping\":{\"u\":{\"parent\":null,\"message\":{\"author\":{\"role\":\"user\"},\"content\":{\"content_type\":\"text\",\"parts\":[\"глянь OlmaBek\"]}}}}"
        let far = try sourceRaw("far.json", "[{\"title\":\"\(String(repeating: "a", count: 70_000))\",\(mapping)}]")
        XCTAssertEqual(DictationHarvest.format(of: far), .chatGPT)
        let tooFar = try sourceRaw("too-far.json", "[{\"title\":\"\(String(repeating: "a", count: 1_100_000))\",\(mapping)}]")
        XCTAssertNil(DictationHarvest.format(of: tooFar))
        let escaped = try sourceRaw("escaped.json", "[{\"title\":\"x \\\"chat_messages\\\": [] y\",\(mapping)}]")
        XCTAssertEqual(DictationHarvest.format(of: escaped), .chatGPT)
        let deepClaude = try sourceRaw("deep-claude.json", "[{\"uuid\":\"c\",\"chat_messages\":[{\"sender\":\"human\",\"text\":\"a\",\"content\":[{\"type\":\"text\",\"text\":\"a\"}]},{\"sender\":\"assistant\",\"content\":[{\"type\":\"tool_use\",\"input\":{\"mapping\": {\"k\":1}}}]}]}]")
        XCTAssertEqual(DictationHarvest.format(of: deepClaude), .claudeAI)
        let deepChatGPT = try sourceRaw("deep-chatgpt.json", "[{\"current_node\":\"u\",\"mapping\":{\"u\":{\"parent\":null,\"message\":{\"author\":{\"role\":\"user\"},\"metadata\":{\"chat_messages\" : []},\"content\":{\"content_type\":\"text\",\"parts\":[\"x\"]}}}}}]")
        XCTAssertEqual(DictationHarvest.format(of: deepChatGPT), .chatGPT)
        let others = [
            try sourceRaw("users.json", "[{\"uuid\":\"u\",\"full_name\":\"Test User\",\"email_address\":\"user@example.com\",\"verified_phone_number\":null}]"),
            try sourceRaw("projects.json", "[{\"uuid\":\"p\",\"name\":\"Demo\",\"description\":\"\",\"is_private\":true,\"docs\":[{\"uuid\":\"d\",\"filename\":\"a.md\",\"content\":\"text\"}]}]"),
            try sourceRaw("memories.json", "[{\"conversations_memory\":\"text\",\"project_memories\":{}}]"),
            try sourceRaw("user.json", "{\"id\":\"user-x\",\"email\":\"user@example.com\",\"chatgpt_plus_user\":false}"),
            try sourceRaw("MyActivity.json", "[{\"header\":\"Gemini Apps\",\"title\":\"Prompted hello\",\"titleUrl\":\"https://example.com/x\",\"time\":\"2026-01-01T00:00:00.000Z\",\"products\":[\"Gemini Apps\"],\"details\":[{\"name\":\"From your device\"}]}]"),
            try sourceRaw("session-only.json", "[{\"sessionId\":\"s\",\"message\":\"x\"}]")
        ]
        for url in others {
            XCTAssertNil(DictationHarvest.format(of: url), url.lastPathComponent)
        }
    }

    func testEmptyIsOnlyAnEmptyArray() throws {
        let bom = folder.appendingPathComponent("bom.json")
        try Data([0xEF, 0xBB, 0xBF] + Array("[]".utf8)).write(to: bom)
        let yes = [try write("a.json", ["[]"]), try write("b.json", ["", "[ ]", ""]), bom]
        for url in yes {
            XCTAssertTrue(DictationHarvest.empty(url), url.lastPathComponent)
        }
        let no = [
            try write("zero.json", []),
            try write("object.json", ["{}"]),
            try write("full.json", ["[{\"sessionId\":\"a\",\"messageId\":0}]"]),
            try write("junk.json", ["junk"]),
            try write("oauth_creds.json", ["[]"]),
            folder.appendingPathComponent("missing.json")
        ]
        for url in no {
            XCTAssertFalse(DictationHarvest.empty(url), url.lastPathComponent)
        }
        XCTAssertTrue(DictationHarvest.forbidden(folder.appendingPathComponent("oauth_creds.json")))
    }
}
