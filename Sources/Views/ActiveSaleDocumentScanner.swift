import SwiftUI
import UIKit
import PhotosUI
import Vision
import ImageIO
#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
import VisionKit
#endif

/// Native multi-page capture. Only image data is transferred; the backend assembles an image-only PDF.
enum ActiveSaleScan {
    struct Capture: Sendable {
        let pages: [Data]
        let passport: ActiveSalePassport?
    }
    static var cameraAvailable: Bool {
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        VNDocumentCameraViewController.isSupported
        #else
        false
        #endif
    }
    static func processed(_ inputs: [Data]) async -> Capture? {
        await Task.detached(priority: .userInitiated) { () -> Capture? in
            guard (1...4).contains(inputs.count), inputs.allSatisfy({ $0.count <= 30 * 1024 * 1024 }),
                  inputs.reduce(0, { $0 + $1.count }) <= 64 * 1024 * 1024 else { return nil }
            var pages: [Data] = []
            var parsed: ActiveSalePassport?
            for input in inputs {
                guard !Task.isCancelled,
                      let source = CGImageSourceCreateWithData(input as CFData, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 2400
                      ] as CFDictionary), cg.width >= 200, cg.height >= 200 else { return nil }
                if parsed == nil {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = false
                    try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
                    let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }.compactMap { $0.topCandidates(1).first?.string }
                    parsed = ActiveSaleMRZ.parse(lines)
                }
                // Re-render color space, do not copy source metadata or GPS.
                guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                      let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                context.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: CGFloat(cg.height)))
                guard let rgb = context.makeImage() else { return nil }
                var page: Data?
                for quality in [0.9, 0.82, 0.74, 0.66, 0.58, 0.5, 0.42, 0.34, 0.26] {
                    let data = NSMutableData()
                    guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
                    CGImageDestinationAddImage(destination, rgb, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                    if CGImageDestinationFinalize(destination), data.length <= 300000 {
                        page = data as Data; break
                    }
                }
                guard let page else { return nil }; pages.append(page)
            }
            return Capture(pages: pages, passport: parsed)
        }.value
    }
}
#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
struct ActiveSaleCamera: UIViewControllerRepresentable {
    let completion: ([Data]?) -> Void
    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController(); camera.delegate = context.coordinator; return camera
    }
    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(completion) }
    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let completion: ([Data]?) -> Void
        init(_ completion: @escaping ([Data]?) -> Void) { self.completion = completion }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { completion(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { completion(nil) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            guard (1...4).contains(scan.pageCount) else { completion(nil); return }
            let pages = (0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).jpegData(compressionQuality: 0.94) }
            completion(pages.count == scan.pageCount ? pages : nil)
        }
    }
}
#endif
