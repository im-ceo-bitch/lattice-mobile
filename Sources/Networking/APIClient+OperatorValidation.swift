import Foundation

/// Read-only migration contract. These calls do not reserve inventory, authorize
/// payment, publish hotels, create offers or save bookings. No automatic fallback
/// to local pricing. Existing production screens are unchanged until verified cutover.
struct BusinessServerManualEstimate: Decodable {
    let currency, pricingVersion, kind: String
    let travelers: Int
    let supplierCostUsd, commissionUsd, discountUsd, totalUsd, perPilgrimUsd: Double
    let bookingAllowed: Bool
}

struct BusinessServerBookingPreview: Decodable {
    let currency, kind: String
    let components: [BookingPricingComponent]
    let markupRate, paymentFeeRate: Double
    let travelerCount: Int
    let totals: BookingPricingTotals
    let bookingAllowed: Bool
}

struct BusinessServerHotelValidation: Decodable {
    let name, city, kind: String
    let selectedImages, roomCount: Int
    let readyForReview, publishAllowed: Bool
}

struct BusinessServerDepartureValidation: Decodable {
    struct Gap: Decodable { let resource: String; let seats, missing: Int }
    let readyForReview: Bool
    let issues: [String]
    let gaps: [Gap]?
    let bookingAllowed: Bool
}

extension APIClient {
    private struct ValidationEnvelope<T: Decodable>: Decodable {
        let ok, preview: Bool
        let result: T
    }
    private func operatorValidation<T: Decodable>(_ action: String, payload: [String: Any]) async throws -> T {
        let session = BusinessSessionVault.sessionToken
        guard session != nil else { throw APIError.unauthorized }
        let result: ValidationEnvelope<T> = try await offerRequest(
            path: "/api/admin/hotels/operator-validation/v1/" + action,
            method: "POST", payload: payload
        )
        guard session == BusinessSessionVault.sessionToken else { throw CancellationError() }
        guard result.ok, result.preview else { throw APIError.invalidResponse }
        return result.result
    }

    func serverManualEstimate(_ draft: UmrahPackageDraft) async throws -> BusinessServerManualEstimate {
        func required(_ value: String) throws -> Double {
            guard let parsed = UmrahPackageDraft.amount(value) else { throw APIError.server("INVALID_AMOUNT") }
            return parsed
        }
        let includeVisits = draft.ziyaratMakkah || (draft.includeMedina && draft.ziyaratMedina)
        let costs: [String: Double] = try [
            "flightPerTraveler": required(draft.flightPrice),
            "makkah": required(draft.makkah.price),
            "madinah": draft.includeMedina ? required(draft.medina.price) : 0,
            "transfer": required(draft.transferPrice),
            "ziyarat": includeVisits ? required(draft.ziyaratPrice) : 0,
            "visa": required(draft.visaPrice ?? "0"),
            "guide": required(draft.guidePrice ?? "0"),
            "other": required(draft.otherPrice ?? "0"),
            "commission": required(draft.commission ?? "0"),
            "discount": required(draft.discount ?? "0")
        ]
        let value: BusinessServerManualEstimate = try await operatorValidation("manual-price", payload: [
            "travelers": draft.travelers, "includeMedina": draft.includeMedina,
            "includeZiyarat": includeVisits, "cost": costs
        ])
        guard value.currency == "USD", value.pricingVersion == "manual-business-v1",
              value.kind == "operator_estimate", !value.bookingAllowed,
              value.travelers == draft.travelers, value.totalUsd > 0 else { throw APIError.invalidResponse }
        return value
    }

    /// No client rates transmitted. Backend resolves them from the stored booking
    /// report and returns them only in the preview response.
    func serverBookingPricingPreview(bookingID: String, components: [BookingPricingComponent]) async throws -> BusinessServerBookingPreview {
        let value: BusinessServerBookingPreview = try await operatorValidation("booking-price", payload: [
            "bookingID": bookingID,
            "components": components.map { ["code": $0.code, "supplierCostUsd": $0.supplierCostUsd] as [String: Any] }
        ])
        guard value.currency == "USD", value.kind == "preview", !value.bookingAllowed else { throw APIError.invalidResponse }
        return value
    }

    func serverHotelValidation(_ draft: HotelDraft) async throws -> BusinessServerHotelValidation {
        // Send only fields needed for validation; never send raw html, image bytes,
        // browser cookies, descriptions, or provider credentials.
        let payload: [String: Any] = [
            "name": draft.name, "city": draft.city,
            "stars": draft.stars.map { $0 as Any } ?? NSNull(),
            "latitude": draft.latitude.map { $0 as Any } ?? NSNull(),
            "longitude": draft.longitude.map { $0 as Any } ?? NSNull(),
            "sources": draft.sources.map {
                ["provider": $0.provider, "sourceURL": $0.sourceURL,
                 "providerHotelID": $0.providerHotelID.map { $0 as Any } ?? NSNull()] as [String: Any]
            },
            "rooms": draft.rooms.map {
                ["name": $0.name, "maxGuests": $0.maxGuests.map { $0 as Any } ?? NSNull()] as [String: Any]
            },
            "images": draft.selectedImages.map {
                ["url": $0.url, "provider": $0.provider, "sourcePageURL": $0.sourcePageURL,
                 "selected": $0.selected, "isCover": $0.isCover] as [String: Any]
            }
        ]
        let value: BusinessServerHotelValidation = try await operatorValidation("hotel-import", payload: payload)
        guard value.kind == "import_validation", value.readyForReview, !value.publishAllowed else { throw APIError.invalidResponse }
        return value
    }
}
