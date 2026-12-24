import SwiftUI
import PhotosUI
import ImageIO
import UIKit

@MainActor
private enum AgencyLogoThumbnails {
    private final class Entry {
        let image: UIImage?
        init(_ image: UIImage?) { self.image = image }
    }
    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 16
        cache.totalCostLimit = 5 * 1024 * 1024
        return cache
    }()

    static func image(for encoded: String) -> UIImage? {
        guard !encoded.isEmpty, encoded.utf8.count <= 44000 else { return nil }
        let key = encoded as NSString
        if let cached = cache.object(forKey: key) { return cached.image }
        var image: UIImage?
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if let data = Data(base64Encoded: encoded),
           let source = CGImageSourceCreateWithData(data as CFData, nil),
           let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            image = UIImage(cgImage: thumb)
        }
        cache.setObject(Entry(image), forKey: key, cost: 256 * 256 * 4 + encoded.utf8.count)
        return image
    }
}

struct AgencyLogoView: View {
    let encoded: String
    var size: CGFloat = 64
    var body: some View {
        Group {
            if let image = AgencyLogoThumbnails.image(for: encoded) {
                Image(uiImage: image).resizable().scaledToFit().padding(6)
            } else {
                Image(systemName: "building.2").font(.title2).foregroundStyle(BusinessDesign.muted)
            }
        }
        .frame(width: size, height: size)
        .background(BusinessDesign.secondarySurface, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityLabel("Логотип компании")
    }
}

struct AgencyLogoPicker: View {
    @Binding var logo: String
    @State private var item: PhotosPickerItem?
    @State private var loading = false
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AgencyLogoView(encoded: logo, size: 112).frame(maxWidth: .infinity)
            PhotosPicker(selection: $item, matching: .images) {
                Text(logo.isEmpty ? "Загрузить логотип" : "Заменить логотип")
            }.buttonStyle(BusinessActionStyle(primary: false, isLoading: loading))
                .disabled(loading)
            if let error { Text(error).font(.footnote).foregroundStyle(BusinessDesign.muted) }
        }
        .task(id: item) {
            guard let item else { return }
            loading = true; error = nil
            defer { loading = false }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      !Task.isCancelled, data.count <= 20*1024*1024,
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else {
                    if !Task.isCancelled { error = "Не удалось прочитать изображение до 20 МБ." }
                    return
                }
                // Downsample before decoding full-resolution image; preserve alpha.
                var encoded: String?
                for dimension in [256,192,128,96,64] {
                    let options: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: dimension,
                        kCGImageSourceShouldCacheImmediately: true
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                       let png = UIImage(cgImage: cg).pngData(), png.count <= 33000 {
                        encoded = png.base64EncodedString(); break
                    }
                }
                guard !Task.isCancelled else { return }
                if let encoded { logo = encoded }
                else { error = "Не удалось подготовить логотип. Выберите более простое изображение." }
            } catch { if !Task.isCancelled { self.error = "Не удалось загрузить изображение. Попробуйте снова." } }
        }
    }
}

struct AgencyAccentFields: View {
    @Binding var accent: String
    private let presets = ["#101010", "#176B52", "#175CD3", "#6C45B6", "#AE641C", "#B83356"]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52))], spacing: 12) {
                ForEach(presets, id: \.self) { hex in
                    let palette = AgencyBrandPalette(hex)
                    Button { accent = hex } label: {
                        Circle().fill(palette.fill).frame(width: 44, height: 44)
                            .overlay { if accent.uppercased() == hex { Image(systemName: "checkmark").font(.headline).foregroundStyle(palette.onFill) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(hex)
                    .accessibilityAddTraits(accent.uppercased() == hex ? .isSelected : [])
                }
            }
            ColorPicker("Свой цвет", selection: Binding(
                get: { AgencyBrandPalette(accent).fill },
                set: { value in
                    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
                    if UIColor(value).getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
                        let v = [red, green, blue].map { Int((min(1, max(0, $0)) * 255).rounded()) }
                        accent = String(format: "#%02X%02X%02X", v[0], v[1], v[2])
                    }
                }), supportsOpacity: false)
            TextField("#176B52", text: $accent)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .keyboardType(.asciiCapable).businessInputSurface()
                .accessibilityLabel("HEX-код акцентного цвета")
            BusinessOrbit(diameter: 152)
                .agencyBrand(AgencyBrandPalette(accent))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("business.brand.orbit.preview")
            HStack {
                Text("Предпросмотр").font(.headline)
                Spacer()
                Label("Активно", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(AgencyBrandPalette(accent).tint)
            }
            Text("Основная кнопка").font(.headline).frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(AgencyBrandPalette(accent).onFill)
                .background(AgencyBrandPalette(accent).fill, in: Capsule())
                .accessibilityLabel("Предпросмотр кнопки")
        }
    }
}
