import Foundation

/// Turns values into bytes and back, many times as fast as JSON. It's for what
/// this device keeps for itself, and what other versions of the app needn't
/// read.
///
/// Each field comes with its name, so a value from before a field was added or
/// removed isn't taken for something else: reading it throws, or leaves an
/// optional field `nil`. It does what the compiler makes for a `Codable` type,
/// and not more.
enum CompactCoding {
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = CompactEncoder()
        try encoder.write(value)
        return Data(encoder.out.bytes)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) throws -> Value {
        try data.withUnsafeBytes { try CompactDecoder($0).read(type) }
    }

    /// The bytes are of something else.
    struct Mismatch: Error {}

    /// Ends a list of fields or elements.
    fileprivate static let end: UInt8 = 0
    /// Is before each element of a list.
    fileprivate static let element: UInt8 = 1
}

/// A dictionary by text is a list of its pairs. As something with fields, one
/// would have to know all of them before reading the first. A set of texts is a
/// list, too. Both are in the order of the alphabet, so that the same value
/// always becomes the same bytes.
private protocol Pairs {
    func write(to encoder: CompactEncoder) throws
    static func read(from decoder: CompactDecoder) throws -> any Pairs
}

extension Dictionary: Pairs where Key == String, Value: Codable {
    fileprivate func write(to encoder: CompactEncoder) throws {
        encoder.out.write(count: count)
        for (key, value) in sorted(by: { $0.key < $1.key }) {
            encoder.out.write(text: key)
            try encoder.write(value)
        }
    }

    fileprivate static func read(from decoder: CompactDecoder) throws -> any Pairs {
        let count = try decoder.bytes.count()
        var result = Self(minimumCapacity: count)
        for _ in 0..<count {
            let key = try decoder.bytes.text()
            result[key] = try decoder.read(Value.self)
        }
        return result
    }
}

extension Set: Pairs where Element == String {
    fileprivate func write(to encoder: CompactEncoder) throws {
        encoder.out.write(count: count)
        for text in sorted() { encoder.out.write(text: text) }
    }

    fileprivate static func read(from decoder: CompactDecoder) throws -> any Pairs {
        var result = Self()
        for _ in 0..<(try decoder.bytes.count()) { result.insert(try decoder.bytes.text()) }
        return result
    }
}

/// Which types aren't written the way they say themselves: dates, data,
/// dictionaries by text and sets of texts. To ask Swift each time takes longer
/// than to read most values.
private struct OwnWays {
    private var known: [ObjectIdentifier: Bool] = [ObjectIdentifier(Date.self): true, ObjectIdentifier(Data.self): true]

    mutating func has(_ type: Any.Type) -> Bool {
        if let answer = known[ObjectIdentifier(type)] { return answer }
        let answer = type is any Pairs.Type
        known[ObjectIdentifier(type)] = answer
        return answer
    }
}

// MARK: Writing

private final class CompactEncoder: Encoder {
    var out = ByteWriter()
    /// The names of the fields so far. Each is written out once.
    private var names: [String: Int] = [:]
    private var ownWays = OwnWays()
    /// Whether the value that is being written is a list, which has to end.
    private var isList = false

    var codingPath: [any CodingKey] { [] }
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedEncodingContainer<Key> {
        isList = true
        return KeyedEncodingContainer(Fields(encoder: self))
    }

    func unkeyedContainer() -> any UnkeyedEncodingContainer {
        isList = true
        return Elements(encoder: self)
    }

    func singleValueContainer() -> any SingleValueEncodingContainer { Single(encoder: self) }

    /// 0 ends the fields, 1 brings a new name, and more is a known one.
    func write(name: String) {
        if let known = names[name] { return out.write(count: known + 2) }
        names[name] = names.count
        out.write(number: 1)
        out.write(text: name)
    }

    func write<Value: Encodable>(_ value: Value) throws {
        if ownWays.has(Value.self) { return try writeOwnWay(value) }
        let outer = isList
        isList = false
        defer { isList = outer }
        try value.encode(to: self)
        if isList { out.write(byte: CompactCoding.end) }
    }

    private func writeOwnWay(_ value: Any) throws {
        switch value {
        case let value as Date: out.write(date: value)
        case let value as Data: out.write(data: value)
        case let value as any Pairs: try value.write(to: self)
        default: throw CompactCoding.Mismatch()
        }
    }

    struct Fields<Key: CodingKey>: KeyedEncodingContainerProtocol {
        let encoder: CompactEncoder
        var codingPath: [any CodingKey] { [] }

        /// What isn't there is `nil`.
        func encodeNil(forKey key: Key) {}
        func encode(_ value: Bool, forKey key: Key) { single(key).encode(value) }
        func encode(_ value: String, forKey key: Key) { single(key).encode(value) }
        func encode(_ value: Double, forKey key: Key) { single(key).encode(value) }
        func encode(_ value: Int, forKey key: Key) { single(key).encode(value) }
        func encode<Value: Encodable>(_ value: Value, forKey key: Key) throws { try single(key).encode(value) }

        private func single(_ key: Key) -> Single {
            encoder.write(name: key.stringValue)
            return Single(encoder: encoder)
        }

        func nestedContainer<Other: CodingKey>(keyedBy type: Other.Type, forKey key: Key) -> KeyedEncodingContainer<Other> { preconditionFailure("not used") }
        func nestedUnkeyedContainer(forKey key: Key) -> any UnkeyedEncodingContainer { preconditionFailure("not used") }
        func superEncoder() -> any Encoder { preconditionFailure("not used") }
        func superEncoder(forKey key: Key) -> any Encoder { preconditionFailure("not used") }
    }

    struct Elements: UnkeyedEncodingContainer {
        let encoder: CompactEncoder
        var count = 0
        var codingPath: [any CodingKey] { [] }

        mutating func encode<Value: Encodable>(_ value: Value) throws {
            count += 1
            encoder.out.write(byte: CompactCoding.element)
            try encoder.write(value)
        }

        mutating func encodeNil() throws { throw CompactCoding.Mismatch() }
        mutating func nestedContainer<Other: CodingKey>(keyedBy type: Other.Type) -> KeyedEncodingContainer<Other> { preconditionFailure("not used") }
        mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { preconditionFailure("not used") }
        mutating func superEncoder() -> any Encoder { preconditionFailure("not used") }
    }

    /// The types without an own method here aren't used.
    struct Single: SingleValueEncodingContainer {
        let encoder: CompactEncoder
        var codingPath: [any CodingKey] { [] }

        func encodeNil() throws { throw CompactCoding.Mismatch() }
        func encode(_ value: Bool) { encoder.out.write(byte: value ? 1 : 0) }
        func encode(_ value: String) { encoder.out.write(text: value) }
        func encode(_ value: Double) { encoder.out.write(double: value) }
        func encode(_ value: Int) { encoder.out.write(signed: Int64(value)) }
        func encode(_ value: Int64) { encoder.out.write(signed: value) }
        func encode(_ value: Float) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: Int8) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: Int16) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: Int32) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: UInt) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: UInt8) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: UInt16) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: UInt32) throws { throw CompactCoding.Mismatch() }
        func encode(_ value: UInt64) throws { throw CompactCoding.Mismatch() }
        func encode<Value: Encodable>(_ value: Value) throws { try encoder.write(value) }
    }
}

// MARK: Reading

private final class CompactDecoder: Decoder {
    var bytes: ByteReader
    private var names: [String] = []
    private var ownWays = OwnWays()
    private var isList = false

    var codingPath: [any CodingKey] { [] }
    var userInfo: [CodingUserInfoKey: Any] { [:] }

    init(_ bytes: UnsafeRawBufferPointer) { self.bytes = ByteReader(bytes) }

    func container<Key: CodingKey>(keyedBy type: Key.Type) -> KeyedDecodingContainer<Key> {
        isList = true
        return KeyedDecodingContainer(Fields(decoder: self))
    }

    func unkeyedContainer() -> any UnkeyedDecodingContainer {
        isList = true
        return Elements(decoder: self)
    }

    func singleValueContainer() -> any SingleValueDecodingContainer { Single(decoder: self) }

    /// Goes past the name of the next field if it's this one.
    func skip(name: String) throws -> Bool {
        let start = bytes.position, number = try bytes.number()
        if number == 1 { names.append(try bytes.text()) }
        // Read once more, it's known.
        let index = number == 1 ? names.count - 1 : Int(clamping: number) - 2
        if names.indices.contains(index), names[index] == name { return true }
        if number == 1 { names.removeLast() }
        bytes.go(backTo: start)
        return false
    }

    func hasNext() throws -> Bool {
        guard let next = bytes.next else { throw CompactCoding.Mismatch() }
        return next != CompactCoding.end
    }

    func read<Value: Decodable>(_ type: Value.Type) throws -> Value {
        if ownWays.has(type) { return try readOwnWay(type) }
        let outer = isList
        isList = false
        defer { isList = outer }
        let value = try Value(from: self)
        // A field that nobody asked for would be here.
        if isList, try bytes.byte() != CompactCoding.end { throw CompactCoding.Mismatch() }
        return value
    }

    private func readOwnWay<Value>(_ type: Value.Type) throws -> Value {
        let value: Any = if type == Date.self { try bytes.date() } else if type == Data.self { try bytes.data() } else if let pairs = type as? any Pairs.Type { try pairs.read(from: self) } else { throw CompactCoding.Mismatch() }
        guard let value = value as? Value else { throw CompactCoding.Mismatch() }
        return value
    }

    struct Fields<Key: CodingKey>: KeyedDecodingContainerProtocol {
        let decoder: CompactDecoder
        var codingPath: [any CodingKey] { [] }
        var allKeys: [Key] { [] }

        private func single(_ key: Key) throws -> Single {
            guard try decoder.skip(name: key.stringValue) else { throw CompactCoding.Mismatch() }
            return Single(decoder: decoder)
        }

        private func singleIfPresent(_ key: Key) throws -> Single? { try decoder.skip(name: key.stringValue) ? Single(decoder: decoder) : nil }

        func contains(_ key: Key) -> Bool { false }
        func decodeNil(forKey key: Key) throws -> Bool { throw CompactCoding.Mismatch() }
        func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { try single(key).decode(type) }
        func decode(_ type: String.Type, forKey key: Key) throws -> String { try single(key).decode(type) }
        func decode(_ type: Double.Type, forKey key: Key) throws -> Double { try single(key).decode(type) }
        func decode(_ type: Int.Type, forKey key: Key) throws -> Int { try single(key).decode(type) }
        func decode<Value: Decodable>(_ type: Value.Type, forKey key: Key) throws -> Value { try single(key).decode(type) }
        func decodeIfPresent(_ type: Bool.Type, forKey key: Key) throws -> Bool? { try singleIfPresent(key)?.decode(type) }
        func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? { try singleIfPresent(key)?.decode(type) }
        func decodeIfPresent(_ type: Double.Type, forKey key: Key) throws -> Double? { try singleIfPresent(key)?.decode(type) }
        func decodeIfPresent(_ type: Int.Type, forKey key: Key) throws -> Int? { try singleIfPresent(key)?.decode(type) }
        func decodeIfPresent<Value: Decodable>(_ type: Value.Type, forKey key: Key) throws -> Value? { try singleIfPresent(key)?.decode(type) }

        func nestedContainer<Other: CodingKey>(keyedBy type: Other.Type, forKey key: Key) throws -> KeyedDecodingContainer<Other> { throw CompactCoding.Mismatch() }
        func nestedUnkeyedContainer(forKey key: Key) throws -> any UnkeyedDecodingContainer { throw CompactCoding.Mismatch() }
        func superDecoder() throws -> any Decoder { throw CompactCoding.Mismatch() }
        func superDecoder(forKey key: Key) throws -> any Decoder { throw CompactCoding.Mismatch() }
    }

    struct Elements: UnkeyedDecodingContainer {
        let decoder: CompactDecoder
        var currentIndex = 0
        var count: Int? { nil }
        var isAtEnd: Bool { (try? decoder.hasNext()) != true }
        var codingPath: [any CodingKey] { [] }

        mutating func decode<Value: Decodable>(_ type: Value.Type) throws -> Value {
            guard try decoder.bytes.byte() == CompactCoding.element else { throw CompactCoding.Mismatch() }
            currentIndex += 1
            return try decoder.read(type)
        }

        mutating func decodeNil() throws -> Bool { throw CompactCoding.Mismatch() }
        mutating func nestedContainer<Other: CodingKey>(keyedBy type: Other.Type) throws -> KeyedDecodingContainer<Other> { throw CompactCoding.Mismatch() }
        mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer { throw CompactCoding.Mismatch() }
        mutating func superDecoder() throws -> any Decoder { throw CompactCoding.Mismatch() }
    }

    struct Single: SingleValueDecodingContainer {
        let decoder: CompactDecoder
        var codingPath: [any CodingKey] { [] }

        func decodeNil() -> Bool { false }
        func decode(_ type: Bool.Type) throws -> Bool { try decoder.bytes.byte() != 0 }
        func decode(_ type: String.Type) throws -> String { try decoder.bytes.text() }
        func decode(_ type: Double.Type) throws -> Double { try decoder.bytes.double() }
        func decode(_ type: Int.Type) throws -> Int { Int(clamping: try decoder.bytes.signed()) }
        func decode(_ type: Int64.Type) throws -> Int64 { try decoder.bytes.signed() }
        func decode(_ type: Float.Type) throws -> Float { throw CompactCoding.Mismatch() }
        func decode(_ type: Int8.Type) throws -> Int8 { throw CompactCoding.Mismatch() }
        func decode(_ type: Int16.Type) throws -> Int16 { throw CompactCoding.Mismatch() }
        func decode(_ type: Int32.Type) throws -> Int32 { throw CompactCoding.Mismatch() }
        func decode(_ type: UInt.Type) throws -> UInt { throw CompactCoding.Mismatch() }
        func decode(_ type: UInt8.Type) throws -> UInt8 { throw CompactCoding.Mismatch() }
        func decode(_ type: UInt16.Type) throws -> UInt16 { throw CompactCoding.Mismatch() }
        func decode(_ type: UInt32.Type) throws -> UInt32 { throw CompactCoding.Mismatch() }
        func decode(_ type: UInt64.Type) throws -> UInt64 { throw CompactCoding.Mismatch() }
        func decode<Value: Decodable>(_ type: Value.Type) throws -> Value { try decoder.read(type) }
    }
}
