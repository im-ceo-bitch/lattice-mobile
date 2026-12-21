import Foundation
import CryptoKit
import PDFKit
import ImageIO

/// Client-side file selection, format preflight and exact-byte duplicate
/// detection only. No OCR, passport extraction, automatic identity matching,
/// archive decompression or authoritative document decisions.
enum AgencyDocumentImport {
    typealias Ops = AgencyGroupContract
    struct Candidate: Identifiable, Sendable {
        let id = UUID()
        let name: String
        let bytes: Data?
        let issue: String?
        var mime: String? { bytes.flatMap(Ops.mimeOf) }
    }
    static func safePreview(_ bytes: Data) -> Bool {
        switch Ops.mimeOf(bytes) {
        case "application/pdf":
            guard let pdf = PDFDocument(data: bytes), !pdf.isLocked, !pdf.isEncrypted,
                  (1...30).contains(pdf.pageCount) else { return false }
            // Restrict extreme page dimensions before rendering.
            for i in 0..<pdf.pageCount {
                guard let page = pdf.page(at: i) else { return false }
                let rect = page.bounds(for: .mediaBox)
                guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0,
                      rect.width <= 4096, rect.height <= 4096 else { return false }
            }
            return true
        case "image/jpeg":
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                  CGImageSourceGetCount(source) == 1,
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                  let w = props[kCGImagePropertyPixelWidth as String] as? Int,
                  let h = props[kCGImagePropertyPixelHeight as String] as? Int,
                  (1...8192).contains(w), (1...8192).contains(h), w * h <= 20_000_000 else { return false }
            return CGImageSourceGetStatus(source) == .statusComplete
        default: return false
        }
    }
    static func inspect(_ urls: [URL], alreadyUploaded: Set<Data>) -> [Candidate] {
        guard urls.count <= Ops.maxBatch else { return [] }
        var seen = alreadyUploaded
        return urls.map { url in
            let name = String(url.lastPathComponent.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
                .map(String.init).joined().prefix(100))
            func issue(_ text: String) -> Candidate { Candidate(name: name, bytes: nil, issue: text) }
            guard url.isFileURL, ["pdf", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) else {
                return issue("Только отдельные PDF/JPEG")
            }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let props = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard props.isRegularFile == true, props.isSymbolicLink != true,
                      let count = props.fileSize, count > 0, count <= Ops.maxFile else {
                    return issue("Не обычный файл или превышен лимит 192 КБ")
                }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                guard let bytes = try handle.read(upToCount: Ops.maxFile + 1), bytes.count == count,
                      (try handle.read(upToCount: 1))?.isEmpty != false,
                      Ops.mimeOf(bytes) == (url.pathExtension.lowercased() == "pdf" ? "application/pdf" : "image/jpeg"),
                      safePreview(bytes) else { return issue("Формат или содержимое не поддерживается Kepler") }
                let hash = Data(SHA256.hash(data: bytes))
                guard seen.insert(hash).inserted else { return issue("Точный дубликат файла в сессии") }
                return Candidate(name: name, bytes: bytes, issue: nil)
            } catch { return issue("Не удалось безопасно прочитать файл") }
        }
    }
}
