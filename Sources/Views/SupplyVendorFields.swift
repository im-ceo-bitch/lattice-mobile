import SwiftUI

struct VendorInput: View {
    let caption: String
    @Binding var value: String
    let keyboard: UIKeyboardType
    let hint: String

    init(_ caption: String, _ value: Binding<String>, keyboard: UIKeyboardType = .default, hint: String = "") {
        self.caption = caption
        _value = value
        self.keyboard = keyboard
        self.hint = hint
    }

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.xs) {
            Text(caption).font(.subheadline.weight(.medium)).accessibilityHidden(true)
            TextField(hint, text: $value)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .businessInputSurface()
                .accessibilityLabel(caption)
        }
    }
}

/// Dates in the supplier calendar are Saudi service days. A manager editing
/// availability from another country should see exactly the same nights.
struct VendorDate: View {
    let title: String
    @Binding var day: Int
    let range: ClosedRange<Int>

    init(_ title: String, day: Binding<Int>, range: ClosedRange<Int> = AgencyPartnerRules.dateRange) {
        self.title = title
        _day = day
        self.range = range
    }

    var body: some View {
        let value = Binding<Date>(get: { AgencyPartnerRules.date(day) },
                                  set: { day = AgencyPartnerRules.day($0) })
        DatePicker(title, selection: value,
                   in: AgencyPartnerRules.date(range.lowerBound)...AgencyPartnerRules.date(range.upperBound),
                   displayedComponents: .date)
            .environment(\.calendar, Calendar(identifier: .gregorian))
            .environment(\.timeZone, AgencyPartnerRules.timeZone)
    }
}

struct VendorSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: BusinessDesign.Space.sm) {
            Text(title).font(BusinessDesign.TypeStyle.title).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(BusinessDesign.Size.controlInset).businessCard()
    }
}
