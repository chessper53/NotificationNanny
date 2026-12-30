import CoreGraphics

/// A widget's place in Notification Center's window, in points from the window's top left.
struct NCWidgetSlot: Equatable {
    let id: String
    let frame: CGRect
}

/// The last widget layout and good pictures, so an opening shows them at once.
/// Memory only: pictures of the screen are never written anywhere.
struct NCWidgetCache<Picture> {
    private(set) var layout: [NCWidgetSlot] = []
    private var pictures: [String: (size: CGSize, picture: Picture)] = [:]

    var isEmpty: Bool { layout.isEmpty && pictures.isEmpty }
    var pictureCount: Int { pictures.count }

    /// Nil when the widget was last pictured at another size: a resized widget must not open with
    /// the old picture's size.
    func picture(for id: String, size: CGSize) -> Picture? {
        guard let entry = pictures[id], NCWidgetCapturePolicy.sameSize(entry.size, size) else { return nil }
        return entry.picture
    }

    mutating func store(_ picture: Picture, for id: String, size: CGSize) {
        pictures[id] = (size, picture)
    }

    /// Notes the widgets Notification Center lists now and forgets pictures of any that are gone.
    mutating func remember(_ slots: [NCWidgetSlot]) {
        layout = slots
        let ids = Set(slots.map(\.id))
        pictures = pictures.filter { ids.contains($0.key) }
    }

    mutating func clear() {
        layout = []
        pictures = [:]
    }

    /// Whether every listed widget has a picture of its current size.
    var picturesAll: Bool {
        !layout.isEmpty && layout.allSatisfy { picture(for: $0.id, size: $0.frame.size) != nil }
    }
}

/// When widgets are read from the AX tree.
enum NCWidgetWalkPolicy {
    /// Seconds between full walks while the widget set seems unchanged.
    static let fullWalkInterval: Double = 10
    /// Seconds between full walks while none are known, since they may still be appearing; under
    /// the second for which a widget missing during a resize stays shown.
    static let emptyWalkInterval: Double = 0.5

    /// A quick read only asks the widgets' known parents for their children.
    static func needsFullWalk(known: [String], lastFullWalk: Double?, now: Double) -> Bool {
        guard let lastFullWalk else { return true }
        return now - lastFullWalk >= (known.isEmpty ? emptyWalkInterval : fullWalkInterval)
    }

    /// A quick read stands when it found exactly the known widgets, in the same order.
    static func quickReadHolds(known: [String], found: [String]) -> Bool {
        !known.isEmpty && unique(found) == known
    }

    /// Without a remembered layout the opening read walks for widgets, so the panel opens with
    /// placeholders of their size; with one, the opening read leaves them out.
    static func readsWidgetsWhileOpening(hasLayout: Bool) -> Bool { !hasLayout }

    /// List reads leave widgets alone until the opening has settled, when a layout is remembered.
    static func listReadIncludesWidgets(hasLayout: Bool, sinceOpening: Double) -> Bool {
        !hasLayout || sinceOpening >= NCWidgetCapturePolicy.afterOpening
    }

    static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// When widget pictures are taken and which captures replace what is shown.
enum NCWidgetCapturePolicy {
    /// Seconds between captures while the panel is up.
    static let interval: Double = 2
    /// Seconds after opening before the native window is drawn and captured, when every widget
    /// already shows a remembered picture.
    static let afterOpening: Double = 0.5
    /// Seconds to wait before each retry of widgets whose capture was blank or moved.
    static let retryDelays: [Double] = [0.15, 0.3, 0.6, 1]

    /// While a widget resizes in front of the user its old picture stays until the new one is in.
    /// A remembered picture of another size is dropped for a placeholder of the right size.
    static func keepsShownPicture(pictureSize: CGSize, newSize: CGSize, restored: Bool) -> Bool {
        !restored || sameSize(pictureSize, newSize)
    }

    /// One capture per opening at a time; a slow one left from an earlier opening doesn't block
    /// the new opening's.
    static func mayStartCapture(running: Int?, session: Int) -> Bool {
        running != session
    }

    static func firstCaptureDelay(allPictured: Bool) -> Double {
        allPictured ? afterOpening : 0
    }

    /// Seconds until a held capture may run; zero when it may run now.
    static func delay(now: Double, heldUntil: Double) -> Double {
        max(0, heldUntil - now)
    }

    static func retryDelay(attempt: Int) -> Double? {
        retryDelays.indices.contains(attempt) ? retryDelays[attempt] : nil
    }

    struct Judgement: Equatable {
        /// Widgets whose new picture replaces the shown one.
        var accepted: Set<String>
        /// Some listed widget got no usable picture.
        var retry: Bool
    }

    /// A picture is used only when it is not blank and its widget stayed where it was captured;
    /// a moved widget's crop shows the wrong area. Others keep the picture they show.
    static func judge(captured rects: [String: CGRect], pictured: Set<String>,
                      framesNow: [String: CGRect]) -> Judgement {
        var accepted = Set<String>()
        for (id, rect) in rects where pictured.contains(id) {
            if let now = framesNow[id], stayed(rect, now) { accepted.insert(id) }
        }
        let retry = framesNow.keys.contains { !accepted.contains($0) }
        return Judgement(accepted: accepted, retry: retry)
    }

    static func stayed(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1 && sameSize(a.size, b.size)
    }

    static func sameSize(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) < 0.5 && abs(a.height - b.height) < 0.5
    }
}
