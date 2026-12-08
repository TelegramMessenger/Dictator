import Foundation

public enum DictationJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([DictationJSON])
    case object([String: DictationJSON])

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([DictationJSON].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: DictationJSON].self) {
            self = .object(value)
        } else if container.decodeNil() {
            self = .null
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    var object: [String: DictationJSON]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var text: String? {
        if case .string(let value) = self { return value }
        return nil
    }
}

public struct DictationTerm: Equatable, Sendable {
    public static let manual = "manual"
    public static let imported = "imported"
    public static let harvested = "harvested"
    static let own: Set<String> = [manual, imported, harvested]

    public var fields: [String: DictationJSON]
    var opaque: DictationJSON?

    public init(fields: [String: DictationJSON]) {
        self.fields = fields
    }

    public init(written: String, heard: [String], source: String, added: Date?) {
        fields = [:]
        self.written = written
        self.heard = heard
        self.source = source
        self.added = added
    }

    init(opaque: DictationJSON) {
        fields = [:]
        self.opaque = opaque
    }

    var json: DictationJSON {
        opaque ?? .object(fields)
    }

    public var written: String {
        get { fields["written"]?.text ?? "" }
        set { fields["written"] = .string(newValue) }
    }

    public var heard: [String] {
        get {
            guard case .array(let items)? = fields["heard"] else { return [] }
            return items.compactMap(\.text)
        }
        set { fields["heard"] = newValue.isEmpty ? nil : .array(newValue.map { .string($0) }) }
    }

    public var source: String {
        get {
            guard let value = fields["source"] else { return Self.manual }
            return value.text ?? ""
        }
        set { fields["source"] = .string(newValue) }
    }

    public var added: Date? {
        get { fields["added"]?.text.flatMap { ISO8601DateFormatter().date(from: $0) } }
        set { fields["added"] = newValue.map { .string(ISO8601DateFormatter().string(from: $0)) } }
    }

    public var isOwn: Bool {
        guard opaque == nil, Self.own.contains(source), !written.isEmpty else { return false }
        switch fields["apps"] {
        case nil, .array([])?: break
        default: return false
        }
        return !Self.hasArrowOrBreak(written) && !heard.contains(where: Self.hasArrowOrBreak)
    }

    static func hasArrowOrBreak(_ text: String) -> Bool {
        text.contains("->") || text.contains("→") || text.rangeOfCharacter(from: .newlines) != nil
    }
}
