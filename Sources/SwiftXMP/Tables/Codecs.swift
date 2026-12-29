import Foundation
import zlib

/// Adobe's base85 variant: 4 bytes little-endian become 5 digits, least significant first.
/// A final chunk of n bytes becomes n + 1 digits.
enum Base85 {
    private static let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ.-:+=^!/*?`'|()[]{}@%$#".utf8)

    private static let digits: [UInt8] = {
        var table = [UInt8](repeating: 0xFF, count: 256)
        for (i, c) in alphabet.enumerated() {
            table[Int(c)] = UInt8(i)
        }
        return table
    }()

    static func encode(_ bytes: [UInt8]) -> String {
        var out: [UInt8] = []
        out.reserveCapacity((bytes.count + 3) / 4 * 5)
        var i = 0
        while i < bytes.count {
            let n = min(4, bytes.count - i)
            var value: UInt32 = 0
            for j in 0..<n {
                value |= UInt32(bytes[i + j]) << (8 * j)
            }
            for _ in 0...n {
                out.append(alphabet[Int(value % 85)])
                value /= 85
            }
            i += 4
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func decode(_ string: String) throws -> [UInt8] {
        let chars = Array(string.utf8)
        guard chars.count % 5 != 1 else {
            throw XMPError.invalidTable(reason: "base85 length")
        }
        var out: [UInt8] = []
        out.reserveCapacity(chars.count / 5 * 4 + 3)
        var i = 0
        while i < chars.count {
            let m = min(5, chars.count - i)
            var value: UInt64 = 0
            var scale: UInt64 = 1
            for j in 0..<m {
                let digit = digits[Int(chars[i + j])]
                guard digit != 0xFF else {
                    throw XMPError.invalidTable(reason: "base85 character at \(i + j)")
                }
                value += UInt64(digit) * scale
                scale *= 85
            }
            guard value <= UInt64(UInt32.max) else {
                throw XMPError.invalidTable(reason: "base85 overflow at \(i)")
            }
            for j in 0..<(m - 1) {
                out.append(UInt8(truncatingIfNeeded: value >> (8 * j)))
            }
            i += 5
        }
        return out
    }
}

/// zlib streams (header and Adler-32 included), as Camera Raw writes them.
enum Zlib {
    /// Default level: reproduces Camera Raw's bytes.
    static func compress(_ data: [UInt8]) throws -> [UInt8] {
        var length = compressBound(uLong(data.count))
        var out = [UInt8](repeating: 0, count: Int(length))
        let result = data.withUnsafeBufferPointer { source in
            out.withUnsafeMutableBufferPointer { destination in
                compress2(destination.baseAddress, &length, source.baseAddress, uLong(source.count), Z_DEFAULT_COMPRESSION)
            }
        }
        guard result == Z_OK else {
            throw XMPError.invalidTable(reason: "zlib error \(result)")
        }
        out.removeSubrange(Int(length)...)
        return out
    }

    /// Fails unless the stream inflates to exactly `size` bytes.
    static func decompress(_ data: ArraySlice<UInt8>, size: Int) throws -> [UInt8] {
        var length = uLongf(size)
        var out = [UInt8](repeating: 0, count: size)
        let result = data.withUnsafeBufferPointer { source in
            out.withUnsafeMutableBufferPointer { destination in
                uncompress(destination.baseAddress, &length, source.baseAddress, uLong(source.count))
            }
        }
        guard result == Z_OK, Int(length) == size else {
            throw XMPError.invalidTable(reason: "zlib error \(result)")
        }
        return out
    }
}
