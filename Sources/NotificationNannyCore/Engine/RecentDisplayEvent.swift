import Foundation

/// Names the latest display event for logs about banners that were slow to appear.
package enum RecentDisplayEvent {
    /// The most recent of `events` at most five seconds before `now`, nil when none is.
    package static func describe(now: Date, events: [(String, Date?)]) -> String? {
        let recent = events
            .compactMap { label, date -> (String, TimeInterval)? in
                guard let date else { return nil }
                let elapsed = now.timeIntervalSince(date)
                return elapsed <= 5 ? (label, elapsed) : nil
            }
            .min { $0.1 < $1.1 }
        guard let (label, elapsed) = recent else { return nil }
        return "\(Int(elapsed * 1000))ms since last \(label)"
    }
}
