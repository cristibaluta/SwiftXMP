import Foundation

extension RGBTable {
    /// `.cube` text with the table's outputs, red varying fastest. Values are in the table's own
    /// `primaries` and `gamma`; the caller converts colours into that space before applying it.
    public func cubeData(title: String? = nil) -> Data {
        var out = ""
        out.reserveCapacity(divisions * divisions * divisions * 27 + 100)
        if let title {
            let clean = title.filter { $0 != "\"" && !$0.isNewline }
            out += "TITLE \"\(clean)\"\n"
        }
        out += "LUT_3D_SIZE \(divisions)\n"
        out += "DOMAIN_MIN 0.0 0.0 0.0\n"
        out += "DOMAIN_MAX 1.0 1.0 1.0\n"
        for b in 0..<divisions {
            for g in 0..<divisions {
                for r in 0..<divisions {
                    let k = ((r * divisions + g) * divisions + b) * 3
                    out += Self.format(samples[k])
                    out += " "
                    out += Self.format(samples[k + 1])
                    out += " "
                    out += Self.format(samples[k + 2])
                    out += "\n"
                }
            }
        }
        return Data(out.utf8)
    }

    /// Reads a 3D `.cube` file. Values outside 0...1 are clipped and rounded to 16 bits.
    /// `primaries` and `gamma` describe the space the cube expects its input in.
    public init(cube: Data,
                primaries: Primaries,
                gamma: Gamma,
                gamut: Gamut = .clip) throws {
        var size: Int?
        var values: [Double] = []
        for rawLine in String(decoding: cube, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let first = line.first, first != "#" else {
                continue
            }
            let fields = line.split(whereSeparator: \.isWhitespace)
            if first.isLetter {
                switch fields[0] {
                case "LUT_3D_SIZE":
                    guard fields.count == 2, let n = Int(fields[1]), Self.divisionLimit.contains(n) else {
                        throw XMPError.invalidCube(reason: "size \(line)")
                    }
                    size = n
                    values.reserveCapacity(n * n * n * 3)
                case "LUT_1D_SIZE":
                    throw XMPError.invalidCube(reason: "1D tables are not supported")
                case "DOMAIN_MIN", "DOMAIN_MAX", "LUT_3D_INPUT_RANGE":
                    let expected: Double = fields[0] == "DOMAIN_MIN" ? 0 : 1
                    let numbers = fields.dropFirst().compactMap { Double($0) }
                    let ok = fields[0] == "LUT_3D_INPUT_RANGE" ? numbers == [0, 1] : numbers == [expected, expected, expected]
                    guard ok else {
                        throw XMPError.invalidCube(reason: "unsupported \(line)")
                    }
                default:
                    continue // TITLE and other keywords don't affect the data.
                }
                continue
            }
            guard let n = size else {
                throw XMPError.invalidCube(reason: "data before LUT_3D_SIZE")
            }
            guard fields.count == 3, values.count < n * n * n * 3 else {
                throw XMPError.invalidCube(reason: "unexpected line \(line)")
            }
            for field in fields {
                guard let v = Double(field), v.isFinite else {
                    throw XMPError.invalidCube(reason: "number \(field)")
                }
                values.append(v)
            }
        }
        guard let n = size else {
            throw XMPError.invalidCube(reason: "missing LUT_3D_SIZE")
        }
        guard values.count == n * n * n * 3 else {
            throw XMPError.invalidCube(reason: "\(values.count / 3) entries for size \(n)")
        }
        var samples = [UInt16](repeating: 0, count: values.count)
        var line = 0
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let k = ((r * n + g) * n + b) * 3
                    for c in 0..<3 {
                        samples[k + c] = UInt16((min(max(values[line * 3 + c], 0), 1) * 65535).rounded())
                    }
                    line += 1
                }
            }
        }
        try self.init(divisions: n, samples: samples, primaries: primaries, gamma: gamma, gamut: gamut)
    }

    /// `value / 65535` with six decimals, rounded half up.
    private static func format(_ value: UInt16) -> String {
        let scaled = (UInt64(value) * 1_000_000 + 32_767) / 65_535
        let fraction = String(scaled % 1_000_000)
        return "\(scaled / 1_000_000)." + String(repeating: "0", count: 6 - fraction.count) + fraction
    }
}
