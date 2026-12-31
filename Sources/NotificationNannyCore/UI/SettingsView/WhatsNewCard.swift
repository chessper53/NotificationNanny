import AppKit
import SwiftUI

/// Shown above the tab content once after an update, until one of its buttons closes it.
struct WhatsNewCard: View {
    let version: String
    let lines: [String]
    let onClose: () -> Void
    @ObservedObject private var loc = LocalizationManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                LocalizedText("What's new").font(.callout.weight(.semibold))
                Text(verbatim: "v\(version)")
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(Color.nannyAccent)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.nannyAmberWash, in: RoundedRectangle(cornerRadius: 6))
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.caption2.weight(.bold))
                }
                .buttonStyle(.plain).foregroundStyle(Color.nannyMuted(0.5))
                .help(loc.string("Close"))
            }

            VStack(alignment: .leading, spacing: 4) {
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Circle().fill(Color.nannyAccent).frame(width: 4, height: 4)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                        LocalizedText(line).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Button(loc.string("All release notes")) {
                NSWorkspace.shared.open(WhatsNew.releaseNotesURL(for: version))
                onClose()
            }
            .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Color.nannyAccent)

            Divider().padding(.horizontal, -12)

            HStack(spacing: 10) {
                Image(systemName: "star.fill").font(.caption)
                    .foregroundStyle(Color.nannyAccent)
                    .frame(width: 24, height: 24)
                    .background(Color.nannyAmberWash, in: RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 1) {
                    LocalizedText("Enjoying NotificationNanny?").font(.callout)
                    LocalizedText("A star on GitHub helps others find it.").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button(loc.string("Star on GitHub")) {
                    NSWorkspace.shared.open(WhatsNew.repositoryURL)
                    onClose()
                }
                .buttonStyle(.nannySecondary).controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardBackground()
    }
}
