import SwiftUI
import UIKit
import PhotosUI
import Vision
import ImageIO
#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
import VisionKit
#endif

/// Keep OCR evidence local to a single capture. Never join rows across page boundaries.
struct ActiveSaleScanReview {
    struct Line {
        let text: String
        let confidence: Float
    }
    private var candidate: ActiveSalePassport?
    private var uncertain = false
    private(set) var multiplePassports = false
    var passport: ActiveSalePassport? { uncertain || multiplePassports ? nil : candidate }

    mutating func inspect(_ lines: [Line]?) {
        guard let lines else { uncertain = true; return }
        for (index, line) in lines.enumerated() {
            let first = line.text.uppercased().filter { !$0.isWhitespace }
            guard first.hasPrefix("P"), first.contains("<<"), first.count >= 32 else { continue }
            guard index + 1 < lines.count else { uncertain = true; continue }
            let next = lines[index + 1]
            let second = next.text.uppercased().filter { !$0.isWhitespace }
            // The parser checks the passport number, dates and composite check digits.
            // Reject damaged names and unchecked fields rather than guessing substitutions.
            guard first.count == 44, second.count == 44,
                  first.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "<") }),
                  second.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "<") }),
                  let parsed = ActiveSaleMRZ.parse([first, second]),
                  !parsed.firstName.isEmpty, !parsed.lastName.isEmpty, parsed.passport.count >= 4,
                  parsed.nationality.allSatisfy({ $0.isLetter }),
                  first.dropFirst(2).prefix(3).allSatisfy({ $0.isLetter }),
                  "MFX<".contains(Array(second)[20]) else {
                uncertain = true
                continue
            }
            if let candidate, candidate != parsed { multiplePassports = true }
            candidate = parsed
            if min(line.confidence, next.confidence) < 0.65 { uncertain = true }
        }
    }
}

/// Native multi-page capture. Only re-rendered images reach the server's image-only PDF.
enum ActiveSaleScan {
    struct Capture: Sendable {
        let pages: [Data]
        let passport: ActiveSalePassport?
        let multiplePassports: Bool
    }
    static let maxInput = 30 * 1024 * 1024
    static let maxBatch = 64 * 1024 * 1024

    @MainActor static var cameraAvailable: Bool {
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        VNDocumentCameraViewController.isSupported
        #else
        false
        #endif
    }

    static func processed(_ inputs: [Data]) async -> Capture? {
        await process(inputs.count) { inputs[$0] }
    }

    // PhotosPicker is also available on Catalyst. Decode one selection at a time.
    static func processedPhotos(_ items: [PhotosPickerItem]) async -> Capture? {
        await process(items.count) { try? await items[$0].loadTransferable(type: Data.self) }
    }

    private static func process(_ count: Int, load: (Int) async -> Data?) async -> Capture? {
        guard (1...4).contains(count) else { return nil }
        var bytes = 0
        var pages: [Data] = []
        var review = ActiveSaleScanReview()
        for index in 0..<count {
            guard !Task.isCancelled, let input = await load(index), !Task.isCancelled,
                  (1...maxInput).contains(input.count), input.count <= maxBatch - bytes else { return nil }
            bytes += input.count
            let ocr = Recognition()
            let page = await withTaskCancellationHandler {
                autoreleasepool { readPage(input, using: ocr) }
            } onCancel: {
                ocr.request.cancel()
            }
            guard !Task.isCancelled, let page else { return nil }
            review.inspect(page.lines)
            if review.multiplePassports { return Capture(pages: [], passport: nil, multiplePassports: true) }
            pages.append(page.jpeg)
        }
        guard !Task.isCancelled else { return nil }
        return Capture(pages: pages, passport: review.passport, multiplePassports: false)
    }

    // A single worker owns the request. Only VNRequest.cancel() runs concurrently.
    private final class Recognition: @unchecked Sendable {
        let request: VNRecognizeTextRequest
        init() {
            request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
        }

        func lines(_ image: CGImage) -> [ActiveSaleScanReview.Line]? {
            do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) }
            catch { return nil }
            var rows: [[VNRecognizedTextObservation]] = []
            for item in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
                if let box = rows.last?.first?.boundingBox,
                   abs(box.midY - item.boundingBox.midY) < 0.5 * min(box.height, item.boundingBox.height) {
                    rows[rows.count - 1].append(item)
                } else {
                    rows.append([item])
                }
            }
            return rows.map { row in
                let parts = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                    .compactMap { $0.topCandidates(1).first }
                return ActiveSaleScanReview.Line(text: parts.map(\.string).joined(),
                                                 confidence: parts.map(\.confidence).min() ?? 0)
            }
        }
    }

    private struct Page {
        let jpeg: Data
        let lines: [ActiveSaleScanReview.Line]?
    }

    private static func readPage(_ input: Data, using ocr: Recognition) -> Page? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithData(input as CFData, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2400
              ] as CFDictionary), cg.width >= 200, cg.height >= 200, !Task.isCancelled else { return nil }
        let lines = ocr.lines(cg)
        // Redraw in sRGB without EXIF, location or source metadata. Prefer moderate
        // downsampling to destructive compression of fine passport text.
        for edge in [2400, 1800, 1350] {
            guard !Task.isCancelled else { return nil }
            if let jpeg = autoreleasepool(invoking: { render(cg, edge: edge) }) {
                return Page(jpeg: jpeg, lines: lines)
            }
        }
        return nil
    }

    private static func render(_ cg: CGImage, edge: Int) -> Data? {
        let scale = min(1.0, Double(edge) / Double(max(cg.width, cg.height)))
        let width = Int(Double(cg.width) * scale), height = Int(Double(cg.height) * scale)
        guard min(width, height) >= 200, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.interpolationQuality = .high
        context.draw(cg, in: bounds)
        guard let rgb = context.makeImage() else { return nil }
        for quality in [0.9, 0.78, 0.66, 0.54, 0.42] {
            guard !Task.isCancelled else { return nil }
            let data = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, rgb, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), data.length <= 300000 { return data as Data }
        }
        return nil
    }
}

#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
struct ActiveSaleCamera: UIViewControllerRepresentable {
    let completion: ([Data]?) -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    static func dismantleUIViewController(_ camera: VNDocumentCameraViewController, coordinator: Coordinator) {
        camera.delegate = nil
        coordinator.work?.cancel()
    }

    @MainActor final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let completion: ([Data]?) -> Void
        var work: Task<Void, Never>?
        init(_ completion: @escaping ([Data]?) -> Void) { self.completion = completion }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            work?.cancel()
            completion(nil)
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            work?.cancel()
            completion(nil)
        }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            guard (1...4).contains(scan.pageCount) else { completion(nil); return }
            work?.cancel()
            work = Task { [completion] in
                var pages: [Data] = []
                var remaining = ActiveSaleScan.maxBatch
                for index in 0..<scan.pageCount {
                    guard !Task.isCancelled else { return }
                    let image = scan.imageOfPage(at: index)
                    let jpeg = await Task.detached(priority: .userInitiated) {
                        autoreleasepool { image.jpegData(compressionQuality: 0.94) }
                    }.value
                    guard !Task.isCancelled else { return }
                    guard let jpeg, jpeg.count <= min(ActiveSaleScan.maxInput, remaining) else { completion(nil); return }
                    remaining -= jpeg.count
                    pages.append(jpeg)
                }
                completion(pages)
            }
        }
    }
}
#endif
