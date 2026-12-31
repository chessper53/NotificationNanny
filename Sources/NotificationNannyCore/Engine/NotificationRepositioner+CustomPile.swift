import AppKit
@preconcurrency import ApplicationServices

extension NotificationRepositioner {
    /// A live overlay or one holding its slot until `leavingUntil`, in system uptime.
    struct PileSlot {
        let id: String
        var size: CGSize
        /// Seconds the overlay takes to leave: its outro plus the fade after it.
        var exit: Double
        var leavingUntil: Double?
        /// Keep a leaving overlay in its original pile.
        var anchor: PileAnchor
    }
    struct PileAnchor: Equatable {
        let screen: NSScreen
        let placement: ScreenPlacement
    }

    /// Gap between overlays in a custom pile, before scale.
    private static let pileGap: CGFloat = 8

    func hasIdentifiedBanners(_ window: AXUIElement) -> Bool {
        let banners = banners(in: window)
        return !banners.isEmpty && banners.allSatisfy { $0.id != nil }
    }

    /// The group each live banner in the host follows: a running test's, or the one its app and
    /// text match; nil for All apps.
    func liveBannerGroups(in window: AXUIElement) -> [UUID?] {
        banners(in: window).compactMap { ref -> UUID?? in
            guard let id = ref.id, !closedBannerIDs.contains(id), !expiredBannerIDs.contains(id),
                  !isHiddenByGroup(ref, in: window) else { return nil }
            if let test = test(of: ref.element) { return .some(test.group) }
            return .some(groupID(ofBanner: ref.element, id: id, appName: appName(ofBanner: id, ref.element)))
        }
    }

    /// Where a group's banners pile up: its screen and its placement there.
    func pileAnchor(forGroupID group: UUID?, fallback: NSScreen) -> PileAnchor? {
        guard let settings else { return nil }
        let forced = settings.resolvedTargetScreen(forGroupID: group)
        let screen = bannerScreen(forced: forced, settings: settings, fallback: fallback) ?? fallback
        return PileAnchor(screen: screen, placement: settings.placement(forGroupID: group, screen: screen))
    }

    /// Whether the host's banners are drawn as overlays rather than moved natively; see MixedPile.
    func hostNeedsOverlays(_ window: AXUIElement, screen: NSScreen) -> Bool {
        guard let settings, hasIdentifiedBanners(window) else { return false }
        let live = liveBannerGroups(in: window)
        let banners = live.map { group in
            (custom: settings.shouldUseCustomBanner(forGroupID: group), anchor: pileAnchor(forGroupID: group, fallback: screen))
        }
        let retired = self.banners(in: window).compactMap(\.id)
            .filter { closedBannerIDs.contains($0) || expiredBannerIDs.contains($0) }.count
        let hides = MixedPile.hidesSome(hiddenByGroup: hostsHiddenBanner(window), retired: retired, live: live.count)
        return MixedPile.needsOverlays(hidesOne: hides, banners: banners)
    }

    func overlayKey(_ bannerID: String) -> CFHashCode {
        CFHashCode(truncatingIfNeeded: bannerID.hashValue)
    }

    func dismissCustomPile(_ windowKey: CFHashCode) {
        for slot in customPiles.removeValue(forKey: windowKey) ?? [] {
            customBannerManager.dismiss(key: overlayKey(slot.id))
        }
        pileClearButtons.removeAll(owner: windowKey)
    }

    private static let bannerSettleTime: Double = 0.5

    private func overlayWidth(for id: String, reading: CGFloat, now: Double) -> CGFloat {
        if !bannerWidthsRead.contains(id), let seen = bannerFirstSeen[id], now - seen >= Self.bannerSettleTime,
           reading > 0, reading <= Self.maxBannerWidth {
            bannerWidthsRead.insert(id)
            if abs(reading - settledBannerWidth) >= 1 {
                logger.log("Banner width \(Int(settledBannerWidth)) → \(Int(reading))", tag: "Custom")
                settledBannerWidth = reading
            }
        }
        return settledBannerWidth
    }

    /// How far the native banner may exceed the overlay's content: native and SwiftUI text metrics
    /// differ by a few points.
    static let overlayHeightSlack: CGFloat = 24

    /// Follow the native banner's height unless it is taller than anything the overlay can draw.
    /// Edge banners can report AX heights several times their content, up to the full screen, which
    /// would render as mostly empty tint. It never goes below the content: macOS can show a long
    /// title on fewer lines than the overlay needs, and the text would run into the next banner.
    static func overlayHeight(reading: CGFloat, contentHeight: CGFloat?) -> CGFloat {
        guard let contentHeight, contentHeight > 0 else {
            return reading > 0 && reading <= maxBannerHeight ? reading : bannerSize.height
        }
        return reading <= contentHeight + overlayHeightSlack ? max(reading, contentHeight) : contentHeight
    }

    private func overlayContentHeight(for id: String, content: BannerContent, width: CGFloat) -> CGFloat {
        if let known = bannerContentHeights[id], known.content == content, known.width == width { return known.height }
        let height = BannerCard.fittingHeight(of: content, width: width)
        bannerContentHeights[id] = (content, width, height)
        return height
    }

    func appName(ofBanner id: String, _ el: AXUIElement) -> String? {
        if let known = bannerAppNames[id] { return known }
        guard let description = el.stringAttribute("AXAttributedDescription") else { return nil }
        let title = el.identifiedTextValues()["title"]
        let name = AppNameResolver.appName(fromDescription: description, title: title)
        // Kept only once the title could be read; without it a Persistent
        // banner's name still has its title on the end.
        if let name, title != nil { bannerAppNames[id] = name }
        return name
    }

    /// AX exposes only the top card of a collapsed Persistent stack.
    static let collapsedStackSubrole = "AXNotificationCenterAlertStack"

    /// Expand hidden native stacks and defer synchronization while their cards separate.
    /// Return true if pressed; leave stacks collapsed after two failed attempts.
    private func openCollapsedStacks(in window: AXUIElement) -> Bool {
        var pressed = false
        for ref in banners(in: window) where ref.isCollapsedStack {
            guard let id = ref.id, stackPresses[id, default: 0] < 2 else { continue }
            stackPresses[id, default: 0] += 1
            if AXUIElementPerformAction(ref.element, kAXPressAction as CFString) == .success {
                logger.log("Opened a collapsed stack", tag: "Custom")
                pressed = true
            }
        }
        if pressed {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.repositionVisibleWindows() }
        }
        return pressed
    }

    /// Render one overlay per banner while parking the shared host, each where its group puts it.
    func syncCustomPile(_ window: AXUIElement, target t: RepositionTarget) {
        guard let settings else { return }
        let windowKey = CFHash(window)
        hideOffscreen(window, atX: t.windowOrigin.x)
        if openCollapsedStacks(in: window) { return }

        struct Item {
            let id: String
            let element: AXUIElement
            let name: String?
            let testGroup: UUID??
            /// The test's group or the one matched by app and text; nil for All apps.
            let group: UUID?
            let size: CGSize
            /// Read for arrivals and banners in use; others keep what their overlay shows.
            let content: BannerContent?
        }
        let now = ProcessInfo.processInfo.systemUptime
        let items: [Item] = banners(in: window).compactMap { ref in
            guard let id = ref.id, !closedBannerIDs.contains(id), !expiredBannerIDs.contains(id),
                  !isHiddenByGroup(ref, in: window) else { return nil }
            let el = ref.element
            let test = test(of: el)
            let name = appName(ofBanner: id, el)
            let shown = customBannerManager.content(key: overlayKey(id))
            let content = shown == nil || interactingBanners.contains(id) || placeholderBanners.contains(id)
                ? extractBannerContent(from: el, knownAppName: name) : nil
            var size = el.size() ?? Self.bannerSize
            size.width = overlayWidth(for: id, reading: size.width, now: now)
            let measured = (content ?? shown).map { overlayContentHeight(for: id, content: $0, width: size.width) }
            size.height = Self.overlayHeight(reading: size.height, contentHeight: measured)
            var testGroup: UUID?? = nil
            if let test { testGroup = .some(test.group) }
            return Item(id: id, element: el, name: name, testGroup: testGroup,
                        group: testGroup ?? groupID(ofBanner: el, id: id, appName: name),
                        size: size, content: content)
        }
        func scale(_ item: Item) -> CGFloat {
            CGFloat(settings.effectiveBannerScale(forGroupID: item.group))
        }

        func exit(_ item: Item) -> Double {
            settings.effectiveBannerAnimation(forGroupID: item.group).spec.outroDuration + Self.overlayFadeOut
        }

        // Keep leaving overlays' slots until their exit animation ends; see PileOrder.
        let previous = customPiles[windowKey] ?? []
        let liveIDs = Set(items.map(\.id))
        var slots = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for var slot in previous where !liveIDs.contains(slot.id) && slot.leavingUntil == nil {
            customBannerManager.dismiss(key: overlayKey(slot.id))
            slot.leavingUntil = now + slot.exit
            slots[slot.id] = slot
            DispatchQueue.main.asyncAfter(deadline: .now() + slot.exit + 0.02) { [weak self] in
                self?.repositionVisibleWindows()
            }
        }
        // A simultaneous arrival replaces the leaving banner, so release that slot immediately.
        let arriving = items.contains { !customBannerManager.isActive(key: overlayKey($0.id)) }
        let leaving = arriving ? [] : Set(slots.values.filter { ($0.leavingUntil ?? 0) > now }.map(\.id))
        for item in items where bannerFirstSeen[item.id] == nil { bannerFirstSeen[item.id] = now }
        let arranged = PileOrder.arrange(items.map(\.id), firstSeen: bannerFirstSeen,
                                         newestAtBottom: settings.newestBannerAtBottom,
                                         app: Dictionary(items.compactMap { item in item.name.map { (item.id, $0) } },
                                                         uniquingKeysWith: { a, _ in a }))

        // Every banner here is an overlay, native looking ones included, so each can go to its own
        // group's spot.
        let shared = PileAnchor(screen: t.screen, placement: t.placement)
        let anchors = Dictionary(items.map { ($0.id, pileAnchor(forGroupID: $0.group, fallback: t.screen) ?? shared) },
                                 uniquingKeysWith: { a, _ in a })
        let piles = PileOrder.split(current: arranged, previous: previous.map(\.id), leaving: leaving) {
            anchors[$0] ?? slots[$0]?.anchor ?? shared
        }

        let live = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func size(of id: String) -> CGSize {
            if let item = live[id] { return CGSize(width: item.size.width * scale(item), height: item.size.height * scale(item)) }
            return slots[id]?.size ?? .zero
        }
        let gap = Self.pileGap
        // Save positions for arrival collision checks before moving overlays.
        let framesBefore = Dictionary(items.compactMap { item in
            customBannerManager.frame(key: overlayKey(item.id)).map { (item.id, $0) }
        }, uniquingKeysWith: { a, _ in a })
        var next: [PileSlot] = []
        var arrivals: [(id: String, item: Item, topLeft: CGPoint, size: CGSize)] = []
        var clearButtons: [PileClearButtons.Request] = []
        for (anchor, order) in piles {
            let sizes = order.map(size(of:))
            let pile = CGSize(width: sizes.map(\.width).max() ?? 0,
                              height: sizes.map(\.height).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1)))
            let placement = anchor.placement
            let origin = placement.position.axStackOrigin(
                stackSize: pile, screen: anchor.screen,
                xOffset: CGFloat(placement.xOffset), yOffset: CGFloat(placement.yOffset),
                newestAtBottom: settings.newestBannerAtBottom)

            var y = origin.y
            for (id, size) in zip(order, sizes) {
                let x: CGFloat
                switch placement.position {
                case .topRight, .middleRight, .bottomRight:    x = origin.x + pile.width - size.width
                case .topCenter, .middleCenter, .bottomCenter: x = origin.x + (pile.width - size.width) / 2
                default:                                        x = origin.x
                }
                let topLeft = CGPoint(x: x, y: y)
                y += size.height + gap

                guard let item = live[id] else {
                    if let slot = slots[id] { next.append(slot) }   // leaving: holds its place
                    continue
                }
                let key = overlayKey(id)
                if customBannerManager.isActive(key: key) {
                    customBannerManager.restyle(key: key, redact: settings.effectiveBannerRedaction(forGroupID: item.group),
                                                tint: settings.effectiveBannerColor(forGroupID: item.group),
                                                textColor: settings.effectiveBannerTextColor)
                    customBannerManager.move(key: key, axTopLeft: topLeft,
                                             width: size.width, height: size.height, scale: scale(item),
                                             glide: !placingFromSettings)
                    if interactingBanners.contains(id), let content = item.content {
                        customBannerManager.update(key: key, content: content)
                    } else if placeholderBanners.contains(id), let content = item.content {
                        // The text became readable after the placeholder was drawn.
                        placeholderBanners.remove(id)
                        customBannerManager.update(key: key, content: content)
                    }
                } else {
                    arrivals.append((id, item, topLeft, size))
                }
                next.append(PileSlot(id: id, size: size, exit: exit(item), leavingUntil: nil, anchor: anchor))
            }
            let clearing = order.compactMap { id in live[id].map { (id: id, element: $0.element) } }
            if clearing.count >= 2 {
                let pileScale = order.compactMap { live[$0] }.map(scale).max() ?? 1
                let key = "\(anchor.screen.displayID) \(placement.position.rawValue) \(placement.xOffset) \(placement.yOffset)"
                clearButtons.append(.init(
                    key: key, pile: CGRect(origin: origin, size: pile),
                    screen: NotificationPosition.axVisibleFrame(of: anchor.screen),
                    position: placement.position, scale: pileScale,
                    onClear: { [weak self] in
                        self?.pileClearButtons.remove(owner: windowKey, key: key)
                        self?.clearCustomPile(clearing)
                    }))
            }
        }
        customPiles[windowKey] = next
        pileClearButtons.sync(owner: windowKey, clearButtons)

        // Delay only arrivals whose slots are still occupied by gliding overlays.
        var waitUntil: Double = 0
        let ready = arrivals.filter { arrival in
            let lands = CustomBannerManager.panelFrame(axOrigin: arrival.topLeft, size: arrival.size,
                                                       scale: scale(arrival.item)).insetBy(dx: 1, dy: 1)
            let clearsAt = framesBefore.filter { $0.value.intersects(lands) }
                .map { customBannerManager.glideEnd(key: overlayKey($0.key)) }.max() ?? 0
            guard clearsAt > now else { return true }
            waitUntil = max(waitUntil, clearsAt)
            return false
        }
        if waitUntil > now {
            DispatchQueue.main.asyncAfter(deadline: .now() + (waitUntil - now) + 0.02) { [weak self] in
                self?.repositionVisibleWindows()
            }
        }
        for arrival in ready {
            showPileOverlay(arrival.id, element: arrival.item.element, content: arrival.item.content,
                            appName: arrival.item.name, testGroup: arrival.item.testGroup,
                            group: arrival.item.group, at: arrival.topLeft, size: arrival.size,
                            scale: scale(arrival.item), settings: settings)
        }
    }

    /// The host is parked already, so an unreadable arrival is invisible until a sweep draws it;
    /// one may never come without another event. Sweep again shortly, a few times at most: the
    /// fourth try draws a placeholder.
    private func retryUnreadable() {
        guard unreadableRetry == nil else { return }
        let item = DispatchWorkItem { [weak self] in
            self?.unreadableRetry = nil
            self?.repositionVisibleWindows()
        }
        unreadableRetry = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }

    /// CustomBannerManager fades a panel out over 0.2 s after its outro.
    private static let overlayFadeOut: Double = 0.2

    private func showPileOverlay(_ id: String, element: AXUIElement, content read: BannerContent?,
                                 appName: String?, testGroup: UUID??, group: UUID?,
                                 at topLeft: CGPoint, size: CGSize, scale: CGFloat,
                                 settings: any NotificationSettingsProviding) {
        var content = read
        if content == nil {
            // Retry unreadable content before falling back to a partial overlay.
            let tries = (unreadableBannerSweeps[id] ?? 0) + 1
            unreadableBannerSweeps[id] = tries
            guard tries > 3 else {
                retryUnreadable()
                return
            }
            let name = appName ?? "Notification"
            content = BannerContent(appName: name, title: name, body: "", appIcon: lookupIcon(for: name))
            placeholderBanners.insert(id)
            // Its text may turn up without an event to say so.
            for delay in [1.0, 2.5, 5.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.placeholderBanners.contains(id) else { return }
                    self.repositionVisibleWindows()
                }
            }
            logger.log("Content unreadable after \(tries) sweeps — plain overlay, read again later", level: .warn, tag: "Custom")
        }
        guard var content else { return }
        unreadableBannerSweeps.removeValue(forKey: id)
        if testGroup != nil {
            // A test is NotificationNanny's own notification; see repositionWindow.
            content = BannerContent(appName: content.appName, title: content.title, subtitle: content.subtitle,
                                    body: content.body, appIcon: NSApp.applicationIconImage)
        }
        let color = settings.effectiveBannerColor(forGroupID: group)
        let animation = settings.effectiveBannerAnimation(forGroupID: group)
        logger.log("Overlay: \(content.appName) — \(LogPrivacy.describe(content.title.isEmpty ? content.body : content.title))", tag: "Custom")
        let tapName = content.appName
        customBannerManager.showBanner(
            content: content,
            axTopLeft: topLeft,
            width: size.width,
            height: size.height,
            scale: Double(scale),
            backgroundColor: color,
            textColor: settings.effectiveBannerTextColor,
            redactContent: settings.effectiveBannerRedaction(forGroupID: group),
            autoDismissSeconds: settings.autoDismissSeconds,
            animation: animation,
            onOpen: { [weak self] in self?.handleBannerTap(appName: tapName, bannerElement: element) },
            onUnderlyingDismiss: { [weak self] in self?.closeCustomBanner(id: id, element: element) },
            onExpire: { [weak self] in self?.expireBanner(id: id) },
            onAction: { [weak self] name in self?.performBannerAction(name, id: id) },
            onDetails: { [weak self] in self?.toggleBannerDetails(id: id) },
            menuSource: bannerMenu(id: id),
            onHover: { [weak self] hovering in self?.holdBanner(id: id, hovering) },
            key: overlayKey(id)
        )
    }
}
