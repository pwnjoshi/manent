import SwiftUI
import SwiftData
import OfflineEngineKit

/// Add or edit one action: title, owner (from the meeting's people), due date and priority.
@MainActor
struct MeetingActionEditSheet: View {
    let meeting: Meeting
    let item: ActionItem?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var ownerID: UUID?
    @State private var dueDate: Date?
    @State private var priority: ActionPriority
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    init(meeting: Meeting, item: ActionItem?) {
        self.meeting = meeting
        self.item = item
        _title = State(initialValue: item?.title ?? "")
        _ownerID = State(initialValue: item?.assignee?.id)
        _dueDate = State(initialValue: item?.dueDate)
        _priority = State(initialValue: item?.priority ?? .medium)
    }

    private var owners: [Speaker] {
        MeetingPeopleEditor.ownerChoices(for: meeting, including: item?.assignee)
    }

    private var ownerName: String {
        owners.first(where: { $0.id == ownerID })?.name ?? "Unassigned"
    }

    private var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ActionFormCard {
                        TextField("Title", text: $title, axis: .vertical)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .accessibilityLabel("Action title")
                    }
                    ActionFormCard {
                        HStack {
                            Text("Due")
                            Spacer()
                            ActionDuePill(dueDate: $dueDate)
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                        Divider().padding(.leading, 16)
                        ownerRow
                        Divider().padding(.leading, 16)
                        HStack {
                            Text("Priority")
                            Spacer()
                            Picker("Priority", selection: $priority) {
                                ForEach(ActionPriority.allCases, id: \.self) { value in
                                    Text(value.displayName).tag(value)
                                }
                            }
                            .labelsHidden()
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 52)
                    }
                    if owners.isEmpty {
                        Text("Add people in People to choose an owner.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                    }
                    if item != nil {
                        Button("Delete Action", role: .destructive) { confirmDelete = true }
                            .frame(minHeight: 44)
                    }
                }
                .padding(16)
            }
            .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(item == nil ? "New Action" : "Edit Action")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .labelStyle(.iconOnly)
                        .toolbarConfirmButtonStyle()
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("Delete this action?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete Action", role: .destructive) { remove() }
                Button("Cancel", role: .cancel) {}
            }
            .recordErrorAlert("Could Not Save Action", message: $errorMessage)
        }
        .presentationDetents([.medium, .large])
    }

    private var ownerRow: some View {
        HStack {
            Text("Owner")
            Spacer()
            Menu {
                Button("Unassigned") { ownerID = nil }
                ForEach(owners, id: \.id) { person in
                    Button {
                        ownerID = person.id
                    } label: {
                        if person.id == ownerID {
                            Label(person.name, systemImage: "checkmark")
                        } else {
                            Text(person.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(ownerName).foregroundStyle(ownerID == nil ? Color.secondary : Color.primary)
                    Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
            }
            .accessibilityLabel("Owner")
            .accessibilityValue(ownerName)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
    }

    private func save() {
        let owner = owners.first(where: { $0.id == ownerID })
        do {
            if let item {
                try MeetingRecordEditor.updateAction(item, title: title, owner: owner, dueDate: dueDate,
                                                     priority: priority, context: context)
            } else {
                try MeetingRecordEditor.addAction(title: title, owner: owner, dueDate: dueDate,
                                                  priority: priority, meeting: meeting, context: context)
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove() {
        guard let item else { return }
        do {
            try MeetingRecordEditor.deleteAction(item, from: meeting, context: context)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
