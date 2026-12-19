import SwiftUI
import PhotosUI
import Vision
import ImageIO

private enum LocalPassportPhoto {
    static func read(_ data: Data) -> String? {
        guard data.count <= 16 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let settings: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 3000
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, settings as CFDictionary) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        let lines = (request.results ?? []).sorted { $0.boundingBox.midY > $1.boundingBox.midY }
            .compactMap { $0.topCandidates(1).first?.string }
        return PassportNameReader.extract(lines)
    }
}

struct PassportNameImport: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lock: BusinessAppLockStore
    @State private var item: PhotosPickerItem?
    @State private var working = false
    @State private var failed = false
    @State private var result = ""
    @State private var confirmed = false
    let choose: (String) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Выберите снимок с двумя строками внизу страницы паспорта. Распознавание выполняется на устройстве.")
                    Text("Для расчёта используется только имя. Снимок и номер документа не сохраняются в черновике.").font(.footnote).foregroundStyle(.secondary)
                    PhotosPicker(selection: $item, matching: .images) {
                        Text("Выбрать фото")
                    }.buttonStyle(BusinessActionStyle(primary: false)).disabled(working)
                    if working { ProgressView("Читаем строки паспорта") }
                    if failed {
                        Text("Не удалось проверить строки. Выберите чёткое фото одного паспорта до 16 МБ или вернитесь к ручному вводу.").foregroundStyle(.secondary)
                    }
                    if !working && !result.isEmpty {
                        Text(result).font(.title2.bold()).privacySensitive()
                        Text("Проверка строк не подтверждает подлинность или срок действия документа. Категорию пассажира укажите отдельно.").font(.footnote)
                        Toggle("Имя совпадает с паспортом", isOn: $confirmed)
                        Button("Использовать имя") {
                            guard confirmed, !lock.isLocked else { return }
                            choose(result)
                            dismiss()
                        }.buttonStyle(BusinessActionStyle()).disabled(!confirmed || lock.isLocked)
                    }
                }.businessAdaptiveReadableWidth().padding(18)
            }
            .navigationTitle("Имя из паспорта").navigationBarTitleDisplayMode(.inline).businessNavigationSurface()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
            .task(id: item) {
                guard let selection = item else { return }
                confirmed = false; result = ""; failed = false; working = true
                let data = try? await selection.loadTransferable(type: Data.self)
                guard !Task.isCancelled, !lock.isLocked else { return }
                let value = await Task.detached(priority: .userInitiated) { data.flatMap(LocalPassportPhoto.read) }.value
                guard !Task.isCancelled, item == selection, !lock.isLocked else { return }
                result = value ?? ""
                failed = value == nil
                working = false
            }
        }
    }
}
