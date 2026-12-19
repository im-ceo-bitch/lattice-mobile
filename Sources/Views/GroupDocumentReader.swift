import Foundation
import PDFKit
import UIKit
import Vision
import ImageIO
import UniformTypeIdentifiers

enum GroupDocumentReader {
    typealias Candidate = GroupDocumentBatch.Candidate
    static func read(_ urls: [URL]) throws -> [Candidate] {
        guard urls.count <= 100 else { throw Failure.limit }
        var remaining = 64 * 1024 * 1024
        var pages = 200
        var output = [Candidate]()
        for url in urls {
            try Task.checkCancellation()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true, let size = info.fileSize,
                      size > 0, size <= min(remaining,16 * 1024 * 1024) else { throw Failure.limit }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                guard let data = try handle.read(upToCount: size + 1), data.count == size else { throw Failure.invalid }
                remaining -= size
                let ext = url.pathExtension.lowercased()
                if ext == "zip" || ext == "xlsx" {
                    let entries = try GroupArchive.entries(data, workbook: ext == "xlsx", remaining: &remaining)
                    if ext == "xlsx" {
                        output += try GroupWorkbook.rows(entries)
                    } else {
                        for entry in entries {
                            try Task.checkCancellation()
                            do { output += try decode(entry.data, ext: entry.ext, pages: &pages) }
                            catch { output.append(Candidate(error: "Не удалось прочитать вложение.")) }
                            guard output.count <= 1000 else { throw Failure.limit }
                        }
                    }
                } else { output += try decode(data, ext: ext, pages: &pages) }
            } catch {
                try Task.checkCancellation()
                output.append(Candidate(error: "Недоступный, повреждённый или неподдерживаемый файл."))
            }
            guard output.count <= 1000 else { throw Failure.limit }
        }
        try Task.checkCancellation()
        return output
    }
    enum Failure: Error { case limit, invalid }
    static func decode(_ data: Data, ext: String, pages: inout Int) throws -> [Candidate] {
        if ext == "csv" {
            guard data.count <= 1024 * 1024, let value = String(data: data, encoding: .utf8) else { throw Failure.invalid }
            let lines = value.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
                .split(maxSplits: 1002, whereSeparator: { $0.isNewline }).map(String.init)
            guard lines.first == GroupDocumentBatch.header, (2...1001).contains(lines.count) else { throw Failure.invalid }
            return lines.dropFirst().map(GroupDocumentBatch.parse)
        }
        var texts = [String]()
        if ext == "pdf" {
            guard let pdf = PDFDocument(data: data), !pdf.isEncrypted, pdf.allowsCopying,
                  (1...50).contains(pdf.pageCount), pdf.pageCount <= pages else { throw Failure.invalid }
            pages -= pdf.pageCount
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                let text: String = try autoreleasepool {
                    guard let page = pdf.page(at: index) else { throw Failure.invalid }
                    let raw = page.string ?? ""
                    if !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return raw }
                    guard let image = page.thumbnail(of: CGSize(width: 1400, height: 1800), for: .mediaBox).cgImage else { throw Failure.invalid }
                    return try recognize(image)
                }
                guard text.utf8.count <= 65536 else { throw Failure.limit }
                texts.append(text)
            }
        } else {
            guard ["png","jpg","jpeg","heic"].contains(ext), pages > 0,
                  let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) == 1 else { throw Failure.invalid }
            pages -= 1
            let settings: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                 kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary) else { throw Failure.invalid }
            texts = [try recognize(image)]
        }
        // Require a single explicit, identical routing line on EVERY page.
        let markers = texts.compactMap { page -> String? in
            let lines = page.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("IUMRAH,") }
            return lines.count == 1 ? String(lines[0].dropFirst(7)) : nil
        }
        guard markers.count == texts.count, Set(markers).count == 1, let first = markers.first else {
            return [Candidate(pages: texts.count, error: "Нет единой метки на каждой странице. Требуется ручная проверка.")]
        }
        var candidate = GroupDocumentBatch.parse(first)
        candidate.pages = texts.count
        return [candidate]
    }
    private static func recognize(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first }
            .filter { $0.confidence >= 0.95 }.map(\.string).joined(separator: "\n")
    }
}
