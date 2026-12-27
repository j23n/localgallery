import Foundation

/// Writes numbers and texts one after the other. Whoever reads them has to ask
/// for the same ones in the same order.
struct ByteWriter {
    private(set) var bytes: [UInt8] = []
    /// The texts so far, for `write(shared:)`.
    private var texts: [String: Int] = [:]

    mutating func write(byte: UInt8) { bytes.append(byte) }
    mutating func write(bytes more: some Collection<UInt8>) { bytes.append(contentsOf: more) }

    /// A small number takes one byte.
    mutating func write(number: UInt64) {
        var rest = number
        while rest >= 0x80 {
            bytes.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }

    mutating func write(count: Int) { write(number: UInt64(count)) }
    mutating func write(signed: Int64) { write(number: UInt64(bitPattern: signed << 1 ^ signed >> 63)) }
    mutating func write(double: Double) { withUnsafeBytes(of: double.bitPattern.littleEndian) { bytes.append(contentsOf: $0) } }
    mutating func write(date: Date) { write(double: date.timeIntervalSinceReferenceDate) }

    mutating func write(data: Data) {
        write(count: data.count)
        bytes.append(contentsOf: data)
    }

    mutating func write(text: String) {
        var text = text
        text.withUTF8 {
            write(count: $0.count)
            bytes.append(contentsOf: $0)
        }
    }

    /// A text that comes again: the next time it's only a number, and once read
    /// it's in memory only once.
    mutating func write(shared text: String) {
        if let known = texts[text] { return write(count: known + 1) }
        texts[text] = texts.count
        write(number: 0)
        write(text: text)
    }
}

/// Reads what a ``ByteWriter`` wrote. It throws when that can't be.
struct ByteReader {
    private let bytes: UnsafeRawBufferPointer
    private(set) var position = 0
    private var texts: [String] = []
    private let pool: TextPool?

    /// - Parameter pool: for shared texts that others have too.
    init(_ bytes: UnsafeRawBufferPointer, pool: TextPool? = nil) { (self.bytes, self.pool) = (bytes, pool) }

    var isAtEnd: Bool { position == bytes.count }
    /// The next byte, which stays the next one.
    var next: UInt8? { isAtEnd ? nil : bytes[position] }

    mutating func go(backTo position: Int) { self.position = position }

    private mutating func take(_ count: Int) throws -> UnsafeRawBufferPointer {
        guard count >= 0, count <= bytes.count - position else { throw CompactCoding.Mismatch() }
        defer { position += count }
        return UnsafeRawBufferPointer(rebasing: bytes[position..<position + count])
    }

    mutating func byte() throws -> UInt8 {
        guard position < bytes.count else { throw CompactCoding.Mismatch() }
        defer { position += 1 }
        return bytes[position]
    }

    mutating func number() throws -> UInt64 {
        var result: UInt64 = 0
        for shift in stride(from: 0, to: 64, by: 7) {
            let next = try byte()
            result |= UInt64(next & 0x7F) << UInt64(shift)
            if next < 0x80 { return result }
        }
        throw CompactCoding.Mismatch()
    }

    /// Of things that take a byte or more each, so that a damaged one can't ask
    /// for more memory than there is.
    mutating func count() throws -> Int {
        guard let count = Int(exactly: try number()), count <= bytes.count - position else { throw CompactCoding.Mismatch() }
        return count
    }

    mutating func signed() throws -> Int64 {
        let number = try number()
        return Int64(bitPattern: number >> 1) ^ -Int64(number & 1)
    }

    mutating func double() throws -> Double { Double(bitPattern: UInt64(littleEndian: try take(8).loadUnaligned(as: UInt64.self))) }
    mutating func date() throws -> Date { Date(timeIntervalSinceReferenceDate: try double()) }
    mutating func data() throws -> Data { Data(try take(count())) }
    mutating func text() throws -> String { String(decoding: try take(count()), as: UTF8.self) }

    mutating func sharedText() throws -> String {
        let number = try number()
        if number == 0 {
            let new = try text(), text = pool?.one(new) ?? new
            texts.append(text)
            return text
        }
        guard number <= UInt64(texts.count) else { throw CompactCoding.Mismatch() }
        return texts[Int(number) - 1]
    }
}

/// Keeps equal texts in memory only once.
final class TextPool {
    private var texts: Set<String> = []

    func one(_ text: String) -> String { texts.insert(text).memberAfterInsert }
}
