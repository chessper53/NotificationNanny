import SwiftUI

/// The last self check and a button to run one, on the Diagnostics tab.
struct SelfCheckCard: View {
    @ObservedObject var check: SelfCheckController
    @ObservedObject var settings: AppSettings
    @ObservedObject private var loc = LocalizationManager.shared
    @State private var refused: SelfCheck.Blocker?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label {
                    LocalizedText("Self check")
                } icon: {
                    Image(systemName: "checkmark.shield")
                }
                .font(.headline).foregroundStyle(.primary)
                Spacer()
                Button {
                    refused = check.runNow()
                } label: {
                    Label {
                        LocalizedText(check.isRunning ? "Checking…" : "Run Self Check")
                    } icon: {
                        Image(systemName: "play.fill")
                    }
                }
                .buttonStyle(.nannySecondary).controlSize(.small)
                .disabled(check.isRunning)
            }
            LocalizedText("Posts one test notification and checks that NotificationNanny sees it, reads it and puts it in place.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                LocalizedText("Run by itself after macOS updates").font(.callout)
                Spacer()
                Toggle("", isOn: $settings.selfCheckAfterUpdates)
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            resultRow
            if let refused {
                Text(loc.string(Self.blockerText(refused)))
                    .font(.caption2).foregroundStyle(Color.nannyNote)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsCardBackground()
    }

    private var resultRow: some View {
        HStack(alignment: .top, spacing: 8) {
            let status = check.lastResult.map { Diagnostics.selfCheckItem($0).status } ?? .info
            Image(systemName: status.icon).foregroundStyle(status.color).font(.callout)
            VStack(alignment: .leading, spacing: 2) {
                if let result = check.lastResult {
                    Text(String(format: loc.string(Self.headline(result.outcome)), result.os.version))
                        .font(.callout)
                    Text(loc.string(Self.detail(result)))
                        .font(.caption2).foregroundStyle(Color.nannyNote)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(dateText(result.date))
                        .font(.caption2).foregroundStyle(.tertiary)
                } else {
                    LocalizedText("Not run yet").font(.callout)
                }
            }
        }
    }

    private func dateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = loc.locale
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: date)
    }

    static func headline(_ outcome: SelfCheck.Outcome) -> String {
        switch outcome {
        case .passed: return "Passed on macOS %@"
        case .failed: return "Failed on macOS %@"
        case .inconclusive: return "Inconclusive on macOS %@"
        }
    }

    static func detail(_ result: SelfCheckResult) -> String {
        switch result.outcome {
        case .passed:
            return "NotificationNanny saw, read and placed the test banner."
        case .failed(.sawBanner):
            return "NotificationNanny didn't find the test banner. If a Focus is on, turn it off and run the check again."
        case .failed(.readContent):
            return "NotificationNanny found the test banner but couldn't read it."
        case .failed(.applied):
            return result.customBanner
                ? "NotificationNanny read the test banner but couldn't show its own banner for it."
                : "NotificationNanny read the test banner but couldn't move it to its place."
        case .inconclusive(.bannersOff):
            return "The test banner didn't appear. Notifications may be off for NotificationNanny."
        case .inconclusive(.panelOpen):
            return "Notification Center was open during the check. Close it and run the check again."
        case .inconclusive(.bannerMissed):
            return "The test banner didn't appear, perhaps because a Focus is on. The check runs once more later."
        case .inconclusive(.screenSharing):
            return "NotificationNanny was paused for screen sharing during the check. Run the check again after sharing."
        case .inconclusive(.notificationsNotAllowed):
            return "NotificationNanny may not send notifications, so the automatic check was skipped. Run Self Check to test anyway."
        }
    }

    static func blockerText(_ blocker: SelfCheck.Blocker) -> String {
        switch blocker {
        case .disabled: return "Turn NotificationNanny on to run the check."
        case .snoozed: return "Resume NotificationNanny to run the check."
        case .noAccessibility: return "Allow Accessibility to run the check."
        case .screenAsleepOrLocked: return "Unlock the screen to run the check."
        case .screenSharing: return "Stop sharing your screen to run the check."
        }
    }
}
