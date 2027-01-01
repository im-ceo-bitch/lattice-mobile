import SwiftUI

struct StaffDutyPicker: View {
    @Binding var selection: Set<StaffDuty>
    let mayAssignAdmin: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(StaffDuty.allCases.filter { mayAssignAdmin || $0 != .admin }) { duty in
                if duty != StaffDuty.allCases.first { BusinessInlineDivider() }
                Button {
                    if !selection.insert(duty).inserted { selection.remove(duty) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: duty.symbol)
                            .font(.title3).frame(width: 26).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(duty.title).font(.headline).foregroundStyle(.primary)
                            Text(duty.detail).font(.subheadline).foregroundStyle(BusinessDesign.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: selection.contains(duty) ? "checkmark.circle.fill" : "circle")
                            .font(.title2)
                            .foregroundStyle(selection.contains(duty) ? Color.accentColor : Color.secondary)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .padding(.vertical, 12).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(selection.contains(duty) ? .isSelected : [])
                .accessibilityIdentifier("business.duty." + duty.rawValue)
            }
        }
        .padding(.horizontal, BusinessDesign.Size.controlInset)
        .businessCard()
        .sensoryFeedback(.selection, trigger: selection)
    }
}

/// A draft is attached to one server revision. A refresh or a company change
/// discards the draft instead of applying it to the new membership.
struct StaffMemberControls: View {
    let original: Set<StaffDuty>
    let mayAssignAdmin: Bool
    let accepted: Bool
    let confirm: (Set<StaffDuty>?) -> Void
    @State private var draft: Set<StaffDuty>?
    var body: some View {
        if draft != nil {
            StaffDutyPicker(selection: Binding(get: { draft ?? original }, set: { draft = $0 }),
                            mayAssignAdmin: mayAssignAdmin)
            HStack {
                Button("Отмена") { draft = nil }
                Spacer()
                Button("Сохранить") {
                    guard let updated = draft, !updated.isEmpty, updated != original else { return }
                    confirm(updated)
                }.disabled(draft?.isEmpty != false || draft == original)
            }.buttonStyle(.borderless).frame(minHeight: 44)
        } else {
            Menu("Управлять доступом") {
                if accepted { Button("Изменить обязанности") { draft = original } }
                Button(accepted ? "Отозвать доступ" : "Отозвать приглашение", role: .destructive) {
                    confirm(nil)
                }
            }.frame(minHeight: 44)
        }
    }
}
