import SwiftUI
import SwiftData

/// "Remember Voices?" asked once, after someone first names voices.
struct RememberVoicesSheet: View {
    /// How many voices were just named.
    let count: Int
    let onAnswer: (_ remember: Bool) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform")
                .font(.largeTitle)
                .foregroundStyle(Theme.Colors.manentAccent)
                .accessibilityHidden(true)
            Text("Remember Voices?")
                .font(.title3.bold())
            VStack(alignment: .leading, spacing: 12) {
                point("person.2.fill", "Next time, Manent suggests names for voices it has heard before. You still confirm each one.")
                point("lock.fill", "Voice profiles stay on this iPhone. They are never uploaded or backed up.")
                point("trash", "Forget one person or everyone anytime in Settings \u{203A} Voices.")
            }
            Text("Ask people before remembering their voice.")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            Button { onAnswer(true) } label: {
                Text(count == 1 ? "Remember 1 Voice" : "Remember \(count) Voices")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(Theme.Colors.manentAccent)
            Button("Not Now") { onAnswer(false) }
                .frame(minHeight: 44)
        }
        .padding(24)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func point(_ systemImage: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(Theme.Colors.manentAccent)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text).font(.subheadline)
        }
    }
}

/// Settings › Voices: turn voice memory on or off and forget remembered people.
@MainActor
struct VoicesSettingsView: View {
    @Environment(\.appEnvironment) private var services
    @Environment(\.modelContext) private var context
    @State private var state = VoiceMemoryPreferences.state()
    /// Loaded from the voice store when the page appears.
    @State private var rememberedIDs: [UUID] = []
    @State private var confirmsForgetAll = false
    @State private var errorMessage: String?

    /// Remembered people the app still knows by name.
    private var people: [Speaker] {
        rememberedIDs.compactMap { SpeakerVoiceNaming.person(id: $0, context: context) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            Section {
                Toggle("Remember Voices", isOn: Binding(
                    get: { state == .on },
                    set: { on in
                        if on {
                            VoiceMemoryPreferences.set(.on)
                            state = .on
                        } else {
                            confirmsForgetAll = true
                        }
                    }
                ))
                .tint(.green)
            }
            if !people.isEmpty {
                Section("Remembered \u{00B7} \(people.count)") {
                    ForEach(people, id: \.id) { person in
                        HStack(spacing: 12) {
                            RecordAvatar(initials: person.initials, colorHex: person.avatarColorHex, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(person.name)
                                let meetings = services.voiceProfiles.meetingCount(for: person.id)
                                Text(meetings == 1 ? "From 1 meeting" : "From \(meetings) meetings")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Forget", role: .destructive) { forget(person) }
                                .buttonStyle(.borderless)
                        }
                        .frame(minHeight: 44)
                    }
                }
                Section {
                    Button("Forget All Voices", role: .destructive) { confirmsForgetAll = true }
                }
            }
            Section {
                EmptyView()
            } footer: {
                Text("Voices are remembered only after you agree, and only on this iPhone. They are never uploaded or backed up.")
            }
        }
        .navigationTitle("Voices")
        .onAppear { rememberedIDs = services.voiceProfiles.rememberedPersonIDs() }
        .alert("Forget All Voices?", isPresented: $confirmsForgetAll) {
            Button("Forget All", role: .destructive) { forgetAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Manent stops suggesting names from voices and stops remembering new ones. Names already in your meetings stay.")
        }
        .alert("Could Not Forget Voices", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func forget(_ person: Speaker) {
        do {
            try services.voiceProfiles.forget(personID: person.id)
            rememberedIDs = services.voiceProfiles.rememberedPersonIDs()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func forgetAll() {
        do {
            try services.voiceProfiles.forgetAllVoices()
            VoiceMemoryPreferences.set(.off)
            state = .off
            rememberedIDs = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
