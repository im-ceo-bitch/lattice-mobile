import Foundation
import Compression

// Small, flat, in-memory input. Never resolve an entry name as a disk path.
// Only conventional single-disk ZIP32 stored/deflated files are supported.
enum GroupArchive {
    typealias Failure = GroupDocumentReader.Failure
    struct Entry {
        let name: String
        let data: Data
        var ext: String { String(name.split(separator: ".").last ?? "").lowercased() }
    }
    static func entries(_ input: Data, workbook: Bool, remaining: inout Int) throws -> [Entry] {
        let bytes = [UInt8](input)
        func small(_ i: Int) -> Int { Int(bytes[i]) | (Int(bytes[i+1]) << 8) }
        func number(_ i: Int) -> Int { small(i) | (small(i+2) << 16) }
        let end = bytes.count - 22
        guard end >= 0, number(end) == 0x06054b50, number(end+4) == 0,
              small(end+20) == 0, small(end+8) == small(end+10),
              (1...100).contains(small(end+10)) else { throw Failure.invalid }
        var cursor = number(end+16)
        let central = cursor
        guard central + number(end+12) == end else { throw Failure.invalid }
        var names = Set<String>()
        var ranges = [Range<Int>]()
        var result = [Entry]()
        for _ in 0..<small(end+10) {
            try Task.checkCancellation()
            guard cursor + 46 <= end, number(cursor) == 0x02014b50 else { throw Failure.invalid }
            let flags = small(cursor+8), method = small(cursor+10)
            let compressed = number(cursor+20), expanded = number(cursor+24)
            let nameSize = small(cursor+28), local = number(cursor+42)
            let next = cursor + 46 + nameSize + small(cursor+30) + small(cursor+32)
            guard next <= end, (1...240).contains(nameSize), small(cursor+34) == 0,
                  flags & ~0x080e == 0, method == 0 || method == 8,
                  small(cursor+40) & 0xf000 != 0xa000,
                  local + 30 + nameSize <= central, number(local) == 0x04034b50,
                  small(local+6) == flags, small(local+8) == method, small(local+26) == nameSize,
                  expanded <= min(remaining,16 * 1024 * 1024), expanded <= max(4096, compressed * 200)
            else { throw Failure.invalid }
            let raw = bytes[(cursor+46)..<(cursor+46+nameSize)]
            guard raw.elementsEqual(bytes[(local+30)..<(local+30+nameSize)]),
                  let name = String(bytes: raw, encoding: .utf8), !name.hasPrefix("/"),
                  !name.contains("\\"), !name.contains(":"), !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  !name.split(separator: "/").contains(".."), names.insert(name.lowercased()).inserted else { throw Failure.invalid }
            let start = local + 30 + nameSize + small(local+28)
            let finish = start + compressed
            guard finish <= central, !ranges.contains(where: { $0.overlaps(local..<finish) }) else { throw Failure.invalid }
            ranges.append(local..<finish)
            let expected = number(cursor+16)
            cursor = next
            if name.hasSuffix("/") && expanded == 0 { continue }
            if workbook && name != "xl/worksheets/sheet1.xml" && name != "xl/sharedStrings.xml" {
                if name.hasPrefix("xl/worksheets/sheet") && name.hasSuffix(".xml") { throw Failure.invalid }
                continue
            }
            guard expanded > 0, compressed > 0 else { throw Failure.invalid }
            remaining -= expanded
            let packed = Array(bytes[start..<finish])
            let content: [UInt8]
            if method == 0 {
                guard compressed == expanded else { throw Failure.invalid }
                content = packed
            } else {
                var output = [UInt8](repeating: 0, count: expanded + 1)
                let count = output.withUnsafeMutableBufferPointer { target in
                    packed.withUnsafeBufferPointer { source in
                        compression_decode_buffer(target.baseAddress!, target.count, source.baseAddress!, source.count, nil, COMPRESSION_ZLIB)
                    }
                }
                guard count == expanded else { throw Failure.invalid }
                output.removeLast()
                content = output
            }
            var checksum = UInt32.max
            for byte in content { checksum = (checksum >> 8) ^ table[Int((checksum ^ UInt32(byte)) & 255)] }
            guard Int(~checksum) == expected else { throw Failure.invalid }
            result.append(Entry(name: name, data: Data(content)))
        }
        guard cursor == end, !result.isEmpty else { throw Failure.invalid }
        return result
    }
    private static let table: [UInt32] = (0..<256).map { i in
        var v = UInt32(i)
        for _ in 0..<8 { v = v & 1 == 1 ? (v >> 1) ^ 0xedb88320 : v >> 1 }
        return v
    }
}

// XLSX is deliberately limited to one worksheet with four text columns.
final class GroupWorkbook: NSObject, XMLParserDelegate {
    typealias Failure = GroupDocumentReader.Failure
    private var strings = [String]()
    private var rowsFound = [[String]]()
    private var row = [String]()
    private var value = ""
    private var reading = false
    private var shared = false
    private var cellType = ""
    private var failed = false
    static func rows(_ entries: [GroupArchive.Entry]) throws -> [GroupDocumentBatch.Candidate] {
        let reader = GroupWorkbook()
        if let shared = entries.first(where: { $0.name == "xl/sharedStrings.xml" }) {
            reader.shared = true
            try reader.read(shared.data)
        }
        guard let sheet = entries.first(where: { $0.name == "xl/worksheets/sheet1.xml" }) else { throw Failure.invalid }
        reader.shared = false
        try reader.read(sheet.data)
        guard reader.rowsFound.count >= 2,
              reader.rowsFound.first?.joined(separator: ",") == GroupDocumentBatch.header else { throw Failure.invalid }
        return reader.rowsFound.dropFirst().map { GroupDocumentBatch.parse($0.joined(separator: ",")) }
    }
    private func read(_ input: Data) throws {
        guard input.count <= 2_097_152, let xml = String(data: input, encoding: .utf8),
              !xml.contains("\u{0}"), !xml.contains("<!") else { throw Failure.invalid }
        let parser = XMLParser(data: input)
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), !failed else { throw Failure.invalid }
    }
    private func reject(_ parser: XMLParser) { failed = true; parser.abortParsing() }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String:String] = [:]) {
        switch elementName {
        case "si": value = ""
        case "row": row = []
        case "c":
            let columns = ["A","B","C","D"]
            guard row.count < 4, attrs["r"] == columns[row.count] + String(rowsFound.count + 1),
                  let type = attrs["t"], ["s","inlineStr","str"].contains(type) else { reject(parser); return }
            cellType = type
            value = ""
        case "f","mergeCell": reject(parser)
        case "t","v": reading = true
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard reading else { return }
        value += string
        if value.utf8.count > 256 { reject(parser) }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" || elementName == "v" { reading = false }
        if shared {
            if elementName == "si" {
                if strings.count >= 4004 { reject(parser); return }
                strings.append(value)
            }
        } else if elementName == "c" {
            if cellType == "s" {
                guard let index = Int(value), strings.indices.contains(index) else { reject(parser); return }
                value = strings[index]
            }
            guard !value.contains(",") else { reject(parser); return }
            row.append(value)
        } else if elementName == "row" {
            guard row.count == 4, rowsFound.count < 1001 else { reject(parser); return }
            rowsFound.append(row)
        }
    }
}
