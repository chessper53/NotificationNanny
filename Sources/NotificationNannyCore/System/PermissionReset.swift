import Foundation

/// Takes a permission back from NotificationNanny with macOS's own tccutil. Granting is up to
/// the user in System Settings: no app can grant itself anything.
enum PermissionReset {
    enum Service: String {
        case accessibility = "Accessibility"
        case screenRecording = "ScreenCapture"
    }

    /// Removes this app's entry for `service`; true when tccutil reports success.
    static func reset(_ service: Service) async -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                task.arguments = ["reset", service.rawValue, bundleID]
                task.standardOutput = Pipe()
                task.standardError = Pipe()
                do {
                    try task.run()
                    task.waitUntilExit()
                    done.resume(returning: task.terminationStatus == 0)
                } catch {
                    done.resume(returning: false)
                }
            }
        }
    }
}
