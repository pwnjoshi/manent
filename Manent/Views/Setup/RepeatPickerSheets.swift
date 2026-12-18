import SwiftUI

/// Custom repeat interval ("Custom\u{2026}" in the Repeat list).
struct CustomRepeatSheet: View {
    @Binding var recurrence: MeetingRecurrence?
    /// Called after the interval was applied, so a parent picker can close too.
    var onApplied: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var interval = 1
    @State private var unit: MeetingRecurrence.Unit = .week

    var body: some View {
        NavigationStack {
            Form {
                Stepper(value: $interval, in: 1...99) {
                    Text("Every \(interval) \(interval == 1 ? unit.singular.lowercased() : unit.singular.lowercased() + "s")")
                }
                Picker("Unit", selection: $unit) {
                    ForEach(MeetingRecurrence.Unit.allCases, id: \.self) { value in
                        Text(value.singular + "s").tag(value)
                    }
                }
                .pickerStyle(.segmented)
            }
            .navigationTitle("Custom Repeat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    PrepConfirmButton {
                        recurrence = MeetingRecurrence(unit: unit, interval: interval)
                        dismiss()
                        onApplied?()
                    }
                }
            }
            .onAppear {
                if let current = recurrence {
                    interval = current.interval
                    unit = current.unit
                }
            }
        }
    }
}

/// Repeat choices in a sheet: Never, the presets, the current custom interval and Custom.
struct RepeatPickerSheet: View {
    @Binding var recurrence: MeetingRecurrence?
    @Environment(\.dismiss) private var dismiss
    @State private var showsCustom = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    optionRow("Never", nil)
                    ForEach(MeetingRecurrence.presets, id: \.self) { preset in
                        optionRow(preset.title, preset)
                    }
                    if let current = recurrence, !current.isPreset {
                        optionRow(current.title, current)
                    }
                    Button {
                        showsCustom = true
                    } label: {
                        HStack {
                            Text("Custom\u{2026}").foregroundStyle(.primary)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                }
            }
            .navigationTitle("Repeat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { PrepCloseButton { dismiss() } }
            }
            .sheet(isPresented: $showsCustom) {
                CustomRepeatSheet(recurrence: $recurrence, onApplied: { dismiss() })
                    .presentationDetents([.medium])
            }
        }
    }

    private func optionRow(_ title: String, _ value: MeetingRecurrence?) -> some View {
        Button {
            recurrence = value
            dismiss()
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if recurrence == value {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.Colors.manentAccent)
                }
            }
            .contentShape(Rectangle())
        }
    }
}
