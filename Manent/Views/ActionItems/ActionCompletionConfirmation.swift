import SwiftData
import SwiftUI
import UIKit

/// A change to a task's done state, waiting for the person to confirm it.
struct ActionCompletionRequest: Identifiable {
    let item: ActionItem
    /// The state the task will have once confirmed.
    let done: Bool
    var id: UUID { item.id }

    /// The request that flips `item`.
    static func toggle(_ item: ActionItem) -> ActionCompletionRequest {
        ActionCompletionRequest(item: item, done: !item.isCompleted)
    }
}

/// Every check mark on a task asks first, because a done mark pressed by mistake is easy to miss later. After a
/// confirmed change an Undo bar shows for a few seconds, and every change is kept in the task's history
/// (`ActionCompletionHistory`), shown on the task page.
///
/// Usage: set `request` to `.toggle(item)` where the check mark is tapped, and attach
/// `.confirmsActionCompletion($request, place: ...)` once to the screen.
@MainActor
struct ActionCompletionConfirmation: ViewModifier {
    @Binding var request: ActionCompletionRequest?
    let place: ActionCompletionPlace
    /// True when someone else owns the task; the message then says it is usually theirs to mark.
    var isWaitingOnOthers: (ActionItem) -> Bool = { _ in false }
    /// Called after a confirmed change or an undo, for screens that keep their own copy of the state.
    var onChange: (ActionItem) -> Void = { _ in }

    @Environment(\.modelContext) private var context
    @State private var lastChange: ActionCompletionRequest?
    @State private var hideUndo: Task<Void, Never>?
    @State private var errorMessage: String?

    static let undoSeconds: Double = 6

    func body(content: Content) -> some View {
        content
            .alert(request.map(Self.title(for:)) ?? "", isPresented: Binding(
                get: { request != nil }, set: { if !$0 { request = nil } }), presenting: request) { pending in
                Button(pending.done ? "Mark as Done" : "Mark as Not Done") { confirm(pending) }
                Button("Cancel", role: .cancel) {}
            } message: { pending in
                Text(Self.message(for: pending, waitingOnOthers: isWaitingOnOthers(pending.item)))
            }
            .overlay(alignment: .bottom) {
                if let lastChange {
                    undoBar(lastChange)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: lastChange?.id)
            .alert("Could Not Update Action", isPresented: Binding(
                get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
    }

    static func title(for request: ActionCompletionRequest) -> String {
        request.done ? "Mark as Done?" : "Mark as Not Done?"
    }

    static func message(for request: ActionCompletionRequest, waitingOnOthers: Bool) -> String {
        let title = "\u{201C}\(request.item.title)\u{201D}"
        var text = request.done ? "\(title) will move to completed actions."
                                : "\(title) will move back to open actions."
        if request.done, waitingOnOthers {
            let owner = request.item.assignee.map { MeetingRecordFormatting.firstName($0.name) } ?? "The owner"
            text += " \(owner) usually marks this done; marking it here records it on this iPhone."
        }
        return text + " You can undo it right after, and the task keeps a history of these changes."
    }

    private func confirm(_ pending: ActionCompletionRequest) {
        do {
            try ActionCompletion.set(pending.item, done: pending.done, place: place, context: context)
            onChange(pending.item)
            showUndo(for: pending)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func undo(_ change: ActionCompletionRequest) {
        hideUndo?.cancel()
        lastChange = nil
        do {
            try ActionCompletion.set(change.item, done: !change.done, place: .undo, context: context)
            onChange(change.item)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showUndo(for change: ActionCompletionRequest) {
        hideUndo?.cancel()
        lastChange = change
        UIAccessibility.post(notification: .announcement,
                             argument: change.done ? "Marked as done. Undo is available." : "Marked as not done. Undo is available.")
        hideUndo = Task { @MainActor in
            try? await Task.sleep(for: .seconds(Self.undoSeconds))
            guard !Task.isCancelled else { return }
            lastChange = nil
        }
    }

    private func undoBar(_ change: ActionCompletionRequest) -> some View {
        HStack(spacing: 12) {
            Image(systemName: change.done ? "checkmark.circle.fill" : "arrow.uturn.backward.circle")
                .foregroundStyle(change.done ? Color.green : Color.white)
                .accessibilityHidden(true)
            Text(change.done ? "Marked as done" : "Marked as not done")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button("Undo") { undo(change) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color(hex: "A5B4FC"))
                .padding(.horizontal, 6)
                .frame(minHeight: 44)
                .accessibilityHint("Puts the task back the way it was")
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .background(Color(white: 0.12), in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        .padding(.horizontal, 16)
        .padding(.bottom, 96)
    }
}

extension View {
    /// Asks before a task is marked done or not done, then offers Undo. See `ActionCompletionConfirmation`.
    func confirmsActionCompletion(_ request: Binding<ActionCompletionRequest?>, place: ActionCompletionPlace,
                                  isWaitingOnOthers: @escaping (ActionItem) -> Bool = { _ in false },
                                  onChange: @escaping (ActionItem) -> Void = { _ in }) -> some View {
        modifier(ActionCompletionConfirmation(request: request, place: place, isWaitingOnOthers: isWaitingOnOthers,
                                              onChange: onChange))
    }
}
