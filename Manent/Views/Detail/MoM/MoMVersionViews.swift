import SwiftUI

/// Every version of the formal minutes: the draft being amended, then
/// each signed version, newest first, and a comparison of the latest signed version with today's text.
@MainActor
struct MoMVersionHistoryScreen: View {
    let meetingTitle: String
    let meetingDate: Date
    let sidecar: MoMSidecar
    /// The document as it reads now.
    let currentText: String

    var body: some View {
        let versions = sidecar.signedVersions
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Versions").font(.largeTitle.bold())
                    Text("\(meetingTitle) \u{00B7} Minutes of \(meetingDate.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
                PeopleCard {
                    if !sidecar.isSigned {
                        versionRow(title: "Version \(sidecar.currentVersionNumber) \u{00B7} Draft",
                                   detail: versions.isEmpty ? "Not signed yet" : "Amending version \(versions.last?.number ?? 1)",
                                   action: nil)
                    }
                    ForEach(Array(versions.reversed().enumerated()), id: \.element.id) { index, version in
                        if index > 0 || !sidecar.isSigned { PeopleRowDivider(leading: 16) }
                        NavigationLink {
                            MoMSignedVersionScreen(version: version)
                        } label: {
                            versionRow(title: "Version \(version.number) \u{00B7} Signed",
                                       detail: "Signed by \(version.signedByName) \u{00B7} \(version.signedAt.formatted(date: .abbreviated, time: .shortened))",
                                       action: "View")
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let latest = versions.last, latest.text != currentText {
                    PeopleCard {
                        NavigationLink {
                            MoMVersionCompareScreen(oldTitle: "Version \(latest.number) (signed)",
                                                    newTitle: sidecar.isSigned ? "Now" : "Version \(sidecar.currentVersionNumber) (draft)",
                                                    oldText: latest.text, newText: currentText)
                        } label: {
                            versionRow(title: "Compare Version \(latest.number) and \(sidecar.isSigned ? "Now" : "\(sidecar.currentVersionNumber)")",
                                       detail: nil, action: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("Signed versions can\u{2019}t be edited or deleted. Each new signature keeps a copy of exactly what was signed, so the minutes stay auditable.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private func versionRow(title: String, detail: String?, action: String?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.primary)
                if let detail {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let action {
                Text(action).font(.subheadline).foregroundStyle(Theme.Colors.manentAccent)
            }
            if action != nil || detail == nil {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The text of one signed version, read-only.
struct MoMSignedVersionScreen: View {
    let version: MoMSignedVersion

    var body: some View {
        ScrollView {
            Text(version.text)
                .font(.callout)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous))
                .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Version \(version.number)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What changed between two versions: removed lines struck through
/// in red, added lines in green, unchanged text left out.
struct MoMVersionCompareScreen: View {
    let oldTitle: String
    let newTitle: String
    let oldText: String
    let newText: String

    var body: some View {
        let hunks = TextLineDiff.hunks(from: oldText, to: newText)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text(oldTitle)
                    Image(systemName: "arrow.right").accessibilityLabel("to")
                    Text(newTitle)
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                Text(hunks.count == 1 ? "1 change" : "\(hunks.count) changes")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 4)
                ForEach(hunks) { hunk in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(hunk.removed.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .strikethrough()
                                .foregroundStyle(.red)
                                .accessibilityLabel("Removed: \(line)")
                        }
                        ForEach(Array(hunk.added.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .foregroundStyle(.green)
                                .accessibilityLabel("Added: \(line)")
                        }
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: Spacing.Radius.cardCompact, style: .continuous))
                }
                Text("Everything else is identical. Signing the new version replaces the old one for sharing; the old one stays in Version History.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
            .padding(16)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Compare")
        .navigationBarTitleDisplayMode(.inline)
    }
}
