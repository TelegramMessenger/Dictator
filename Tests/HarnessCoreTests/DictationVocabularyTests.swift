import XCTest
@testable import HarnessCore

final class DictationVocabularyTests: XCTestCase {
    private func term(_ json: String) throws -> DictationTerm {
        DictationTerm(fields: try XCTUnwrap(try JSONDecoder().decode(DictationJSON.self, from: Data(json.utf8)).object))
    }

    func testTermKeepsUnknownFieldsAndReadsAccessors() throws {
        let source = "{\"written\":\"OlmaBek\",\"source\":\"manual\",\"uses\":3,\"extra\":{\"a\":true}}"
        let value = try JSONDecoder().decode(DictationJSON.self, from: Data(source.utf8))
        let again = try JSONDecoder().decode(DictationJSON.self, from: try JSONEncoder().encode(value))
        XCTAssertEqual(again, value)
        XCTAssertEqual(again.object?["uses"], .number(3))
        XCTAssertEqual(again.object?["extra"], .object(["a": .bool(true)]))
        let entry = try term(source)
        XCTAssertEqual(entry.written, "OlmaBek")
        XCTAssertEqual(entry.heard, [])
        XCTAssertEqual(entry.source, DictationTerm.manual)
        XCTAssertTrue(entry.isOwn)
        XCTAssertNil(entry.added)
        let noSource = try term("{\"written\":\"a\"}")
        XCTAssertEqual(noSource.source, DictationTerm.manual)
        XCTAssertTrue(noSource.isOwn)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let made = DictationTerm(written: "HLTB", heard: ["холом 2-бит"], source: DictationTerm.imported, added: date)
        XCTAssertEqual(made.added, date)
        XCTAssertEqual(made.fields["added"], .string("2027-01-15T08:00:00Z"))
        XCTAssertEqual(made.heard, ["холом 2-бит"])
    }

    func testTermToleratesBrokenFields() throws {
        let broken = try term("{\"written\":\"k\",\"heard\":\"not an array\"}")
        XCTAssertEqual(broken.heard, [])
        XCTAssertEqual(broken.fields["heard"], .string("not an array"))
        XCTAssertTrue(broken.isOwn)
        let mixed = try term("{\"written\":\"k\",\"heard\":[\"a\",1,\"b\"]}")
        XCTAssertEqual(mixed.heard, ["a", "b"])
        XCTAssertFalse(try term("{\"written\":\"a\",\"source\":5}").isOwn)
        XCTAssertNil(try term("{\"written\":\"a\",\"added\":\"x\"}").added)
        XCTAssertFalse(try term("{\"written\":\"a\",\"apps\":[\"x\"]}").isOwn)
        XCTAssertTrue(try term("{\"written\":\"a\",\"apps\":[]}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"a\",\"source\":\"learned\"}").isOwn)
        XCTAssertFalse(try term("{\"heard\":[\"x\"]}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"a->b\"}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"x\\ny\"}").isOwn)
        XCTAssertFalse(try term("{\"written\":\"k\",\"heard\":[\"p → q\"]}").isOwn)
        let plain = DictationTerm(written: "Lanivor", heard: [], source: DictationTerm.manual, added: nil)
        let data = try JSONEncoder().encode(DictationJSON.object(plain.fields))
        XCTAssertEqual(try JSONDecoder().decode(DictationJSON.self, from: data), .object(["written": .string("Lanivor"), "source": .string("manual")]))
    }
}
