import AppKit
import SwiftUI

/// A card floating over Settings, shown once after an update until one of its buttons closes it.
struct WhatsNewSheet: View {
    let version: String
    let lines: [String]
    let onClose: () -> Void
    @ObservedObject private var loc = LocalizationManager.shared

    static let width: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 4) {
                Image.nannyGlyph(.bell, pointSize: 22)
                    .foregroundStyle(Color.nannyAccent)
                    .frame(width: 40, height: 40)
                    .background(Color.nannyAmberWash, in: RoundedRectangle(cornerRadius: 10))
                    .padding(.bottom, 6)
                LocalizedText("What's new in NotificationNanny").font(.headline)
                Text(String(format: loc.string("Version %@"), version))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(lines, id: \.self) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Circle().fill(Color.nannyAccent).frame(width: 4, height: 4)
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                        LocalizedText(line).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 16)

            Button(loc.string("All release notes")) {
                NSWorkspace.shared.open(WhatsNew.releaseNotesURL(for: version))
                onClose()
            }
            .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(Color.nannyAccent)
            .padding(.top, 12)

            Divider().padding(.horizontal, -20).padding(.vertical, 14)

            HStack(spacing: 10) {
                Image(systemName: "star.fill").font(.caption)
                    .foregroundStyle(Color.nannyAccent)
                    .frame(width: 26, height: 26)
                    .background(Color.nannyAmberWash, in: RoundedRectangle(cornerRadius: 7))
                VStack(alignment: .leading, spacing: 1) {
                    LocalizedText("Enjoying NotificationNanny?").font(.callout.weight(.medium))
                    LocalizedText("A star on GitHub helps others find it.").font(.caption).foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button(loc.string("Star on GitHub")) {
                    NSWorkspace.shared.open(WhatsNew.repositoryURL)
                    onClose()
                }
                .buttonStyle(.nannySecondary)
                Button(loc.string("Continue"), action: onClose)
                    .buttonStyle(.nannyProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .background {
                // Escape closes it like a sheet would.
                Button("", action: onClose).keyboardShortcut(.cancelAction)
                    .opacity(0).accessibilityHidden(true)
            }
            .controlSize(.regular)
            .padding(.top, 18)
        }
        .padding(.horizontal, 20).padding(.top, 22).padding(.bottom, 16)
        .frame(width: Self.width)
        .background(Color.nannyWindow, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.1)))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 8)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
