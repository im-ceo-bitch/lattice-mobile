import Foundation

// Strict subset of ICAO TD3. Check digits catch transcription errors, not forgery.
// No document number, dates or raw text are returned to the caller.
enum PassportNameReader {
    private static func checked(_ input: [UInt8], digit: UInt8) -> Bool {
        let weight = [7, 3, 1]
        var sum = 0
        for (index, byte) in input.enumerated() {
            let value: Int
            switch byte {
            case 48...57: value = Int(byte) - 48
            case 65...90: value = Int(byte) - 55
            case 60: value = 0
            default: return false
            }
            sum += value * weight[index % 3]
        }
        return sum % 10 + 48 == Int(digit)
    }

    private static func dateValid(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.allSatisfy({ (48...57).contains($0) }) else { return false }
        let digits = bytes.map { Int($0) - 48 }
        let year = 2000 + digits[0] * 10 + digits[1]
        let month = digits[2] * 10 + digits[3]
        let day = digits[4] * 10 + digits[5]
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        return calendar.component(.month, from: date) == month && calendar.component(.day, from: date) == day
    }

    static func extract(_ lines: [String]) -> String? {
        let pair = lines.map { $0.replacingOccurrences(of: " ", with: "") }.filter { $0.utf8.count == 44 }
        guard pair.count == 2, pair[0].hasPrefix("P"),
              pair[0].utf8.allSatisfy({ $0 == 60 || (65...90).contains($0) }) else { return nil }
        let row = Array(pair[1].utf8)
        let personal = Array(row[28..<42])
        var combined = Array(row[0..<10])
        combined += row[13..<20]
        combined += row[21..<43]
        guard row[0..<9].contains(where: { $0 != 60 }),
              row[10..<13].allSatisfy({ (65...90).contains($0) }),
              [77, 70, 60].contains(Int(row[20])),
              checked(Array(row[0..<9]), digit: row[9]),
              dateValid(row[13..<19]), checked(Array(row[13..<19]), digit: row[19]),
              dateValid(row[21..<27]), checked(Array(row[21..<27]), digit: row[27]),
              checked(personal, digit: row[42]) || (row[42] == 60 && personal.allSatisfy { $0 == 60 }),
              checked(combined, digit: row[43]) else { return nil }
        let names = String(pair[0].dropFirst(5)).components(separatedBy: "<<")
        guard names.count >= 2, !names[0].isEmpty, !names[1].isEmpty,
              names.dropFirst(2).allSatisfy({ $0.allSatisfy { $0 == "<" } }) else { return nil }
        return [names[1], names[0]].joined(separator: "<").split(separator: "<").joined(separator: " ")
    }
}
