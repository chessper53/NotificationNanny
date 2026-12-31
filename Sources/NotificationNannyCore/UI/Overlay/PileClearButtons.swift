import AppKit
import SwiftUI

/// A Clear All pill beside each custom pile of two or more banners. It sits on the side of the
/// pile away from the screen edge it is anchored to, so it never covers a banner.
@MainActor
final class PileClearButtons {
    struct Request {
        /// Names the pile; stays the same while the pile moves or changes.
        let key: String
        /// The pile's visible banners, top left in Accessibility coordinates.
        let pile: CGRect
        let position: NotificationPosition
        let scale: CGFloat
        let onClear: () -> Void
    }

    private struct Shown {
        let panel: NSPanel
        let host: FirstClickHostingView<ClearAllPill>
    }

    private var shown: [String: Shown] = [:]

    /// Space between the pile and the pill, before scale.
    static let gap: CGFloat = 8

    /// Shows a pill for each request under `owner` and removes the owner's others.
    func sync(owner: CFHashCode, _ requests: [Request]) {
        let prefix = "\(owner)/"
        let wanted = Set(requests.map { prefix + $0.key })
        for key in shown.keys where key.hasPrefix(prefix) && !wanted.contains(key) { remove(key) }
        for request in requests { show(prefix + request.key, request) }
    }

    func removeAll(owner: CFHashCode) {
        let prefix = "\(owner)/"
        for key in shown.keys where key.hasPrefix(prefix) { remove(key) }
    }

    func removeAll() {
        for key in Array(shown.keys) { remove(key) }
    }

    /// Top left of the pill in Accessibility coordinates: below a pile anchored to the top or
    /// middle, above one anchored to the bottom, lined up with the pile's own edge.
    static func origin(of size: CGSize, beside pile: CGRect, position: NotificationPosition, gap: CGFloat) -> CGPoint {
        let x: CGFloat
        switch position {
        case .topRight, .middleRight, .bottomRight:    x = pile.maxX - size.width
        case .topCenter, .middleCenter, .bottomCenter: x = pile.midX - size.width / 2
        case .topLeft, .middleLeft, .bottomLeft:       x = pile.minX
        }
        switch position {
        case .bottomLeft, .bottomCenter, .bottomRight: return CGPoint(x: x, y: pile.minY - gap - size.height)
        default:                                       return CGPoint(x: x, y: pile.maxY + gap)
        }
    }

    private func show(_ key: String, _ request: Request) {
        let pill = ClearAllPill(scale: request.scale, action: request.onClear)
        let entry: Shown
        if let existing = shown[key] {
            existing.host.rootView = pill
            entry = existing
        } else {
            let host = FirstClickHostingView(rootView: pill)
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.level = .statusBar
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.contentView = host
            entry = Shown(panel: panel, host: host)
            shown[key] = entry
        }
        let size = entry.host.fittingSize
        let origin = Self.origin(of: size, beside: request.pile, position: request.position,
                                 gap: Self.gap * request.scale)
        let frame = CustomBannerManager.axRect(axOrigin: origin, size: size)
        if entry.panel.isVisible {
            // Follow the pile's glide rather than jump ahead of it.
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = CustomBannerManager.glideDuration
                entry.panel.animator().setFrame(frame, display: true)
            }
        } else {
            entry.panel.setFrame(frame, display: true)
            entry.panel.alphaValue = 0
            entry.panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                entry.panel.animator().alphaValue = 1
            }
        }
    }

    private func remove(_ key: String) {
        guard let entry = shown.removeValue(forKey: key) else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            entry.panel.animator().alphaValue = 0
        } completionHandler: {
            entry.panel.orderOut(nil)
        }
    }
}

/// Notification Center's own Clear All, in its language, on banner glass.
struct ClearAllPill: View {
    let scale: CGFloat
    let action: () -> Void

    var body: some View {
        let height = 24 * scale
        Button(action: action) {
            Text(SystemStrings.clearAll)
                .font(.system(size: 11 * scale, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.horizontal, 11 * scale)
                .frame(height: height)
                .background(BannerGlass(shape: Capsule(), cornerRadius: height / 2, scale: scale))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}
