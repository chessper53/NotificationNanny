import AppKit
@preconcurrency import ApplicationServices

/// Which exception group a banner uses, by its app and its text, and whether that group hides it.
extension NotificationRepositioner {
    /// Cached once read: a banner keeps its text while it is up.
    func notificationText(of banner: AXUIElement, id: String?, appName: String?) -> NotificationText? {
        if let id, let known = bannerTexts[id] { return known }
        let lines = banner.identifiedTextValues()
        let text: NotificationText?
        if let title = lines["title"] {
            text = NotificationText(title: title, subtitle: lines["subtitle"] ?? "", body: lines["body"] ?? "")
        } else {
            text = banner.stringAttribute("AXAttributedDescription")
                .flatMap { NotificationText.fromDescription($0, appName: appName) }
        }
        if let id, let text { bannerTexts[id] = text }
        return text
    }

    /// The group a banner's settings come from; nil for All apps.
    func groupID(ofBanner banner: AXUIElement, id: String?, appName: String?) -> UUID? {
        settings?.groupID(forApp: appName, text: { notificationText(of: banner, id: id, appName: appName) })
    }

    /// The group a whole host is placed by, from its first banner; a test uses the group it was
    /// sent for.
    func decisionGroupID(for window: AXUIElement) -> UUID? {
        if let test = effectiveTestGroup(for: window) { return test }
        let name = appName(for: window)
        return settings?.groupID(forApp: name, text: {
            guard let first = banners(in: window).first else { return nil }
            return notificationText(of: first.element, id: first.id, appName: name)
        })
    }

    /// Whether a hiding group takes this banner. The test banner itself always shows, while
    /// other banners sharing its host stay hidden.
    func isHiddenByGroup(_ ref: BannerRef, in window: AXUIElement) -> Bool {
        guard let settings, settings.hidesAnyBanners else { return false }
        if isTestBanner(ref.element) { return false }
        let name = ref.id.map { appName(ofBanner: $0, ref.element) } ?? AppNameResolver.appName(of: ref.element)
        guard settings.hidesBanners(forGroupID: groupID(ofBanner: ref.element, id: ref.id, appName: name)) else {
            return false
        }
        if let id = ref.id, hiddenBannerIDs.insert(id).inserted {
            logger.log("Banner hidden by its exception group, kept in Notification Center", tag: "Banner")
        }
        return true
    }

    /// Whether this banner is the one a running test posted.
    func isTestBanner(_ banner: AXUIElement) -> Bool {
        Self.isTestBanner(description: banner.stringAttribute("AXAttributedDescription"),
                          testRunning: testGroupID != nil, pendingTitle: pendingTestTitle)
    }

    nonisolated static func isTestBanner(description: String?, testRunning: Bool, pendingTitle: String?) -> Bool {
        guard testRunning, let pendingTitle, !pendingTitle.isEmpty, let description else { return false }
        return description.contains(pendingTitle)
    }

    /// The native host moves as one, so a host with a hidden banner shows the others as overlays.
    func hostsHiddenBanner(_ window: AXUIElement) -> Bool {
        guard settings?.hidesAnyBanners == true, hasIdentifiedBanners(window) else { return false }
        return banners(in: window).contains { isHiddenByGroup($0, in: window) }
    }
}
