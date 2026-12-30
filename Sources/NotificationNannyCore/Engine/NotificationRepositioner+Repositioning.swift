import AppKit
@preconcurrency import ApplicationServices
import os

private let log = Logger(subsystem: "com.notificationnanny", category: "repositioner")

extension NotificationRepositioner {
    private func stackIndex(for window: AXUIElement, baseTarget: RepositionTarget) -> Int {
        guard let ncApp else { return 0 }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ncApp, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return 0 }
        var count = 0
        for other in windows {
            guard !CFEqual(other, window) else { break }
            guard let t = targetOrigin(for: other, stackIndex: 0) else { continue }
            if sameAnchor(t, baseTarget) { count += 1 }
        }
        return count
    }

    func nextGeneration(for key: CFHashCode) -> Int {
        let g = (generation[key] ?? 0) &+ 1
        generation[key] = g
        return g
    }

    func isCurrentGeneration(_ gen: Int, for key: CFHashCode) -> Bool {
        generation[key] == gen
    }

    func snapWindow(_ window: AXUIElement, stackIndex: Int = 0,
                            precomputed: RepositionTarget? = nil) {
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            nnTiming("snap", ms)
        }
        log.debug("snapWindow: called stackIndex=\(stackIndex)")
        guard let t = precomputed ?? targetOrigin(for: window, stackIndex: stackIndex) else {
            log.debug("snapWindow: no target origin, bailing")
            return
        }
        let testGroupID = effectiveTestGroup(for: window)
        if testGroupID != nil { testBannerWindow = window }

        let shouldKeepCustom: Bool
        if let testGroup = testGroupID {
            shouldKeepCustom = settings?.shouldUseCustomBanner(forGroupID: testGroup) ?? false
        } else {
            shouldKeepCustom = settings?.shouldUseCustomBanner(for: appName(for: window)) ?? false
        }
        let scale: Double
        if let testGroup = testGroupID {
            scale = settings?.effectiveBannerScale(forGroupID: testGroup) ?? 1.0
        } else {
            scale = settings?.effectiveBannerScale(for: appName(for: window)) ?? 1.0
        }

        // Use one overlay per identified banner; legacy banners fall back to a window keyed
        // overlay.
        if hasIdentifiedBanners(window) {
            if shouldKeepCustom, !isNCPanelOpen(window) {
                nativePiles.removeValue(forKey: CFHash(window))
                syncCustomPile(window, target: t)
                return
            }
            dismissCustomPile(CFHash(window))
        }

        if customBannerManager.isActive(key: CFHash(window)) {
            if !shouldKeepCustom {
                customBannerManager.dismiss(key: CFHash(window))
                overlayContent.removeValue(forKey: CFHash(window))
            } else if testGroupID == nil, overlayContentChanged(for: window) {
                customBannerManager.dismiss(key: CFHash(window))
                overlayContent.removeValue(forKey: CFHash(window))
                repositionWindow(window)
                return
            } else {
                hideOffscreen(window, atX: t.windowOrigin.x)
                let bannerAXOrigin = CGPoint(
                    x: t.windowOrigin.x + t.bannerOffsetInWindow.x,
                    y: t.windowOrigin.y + t.bannerOffsetInWindow.y
                )
                let scaledWidth = t.bannerSize.width * scale
                let widthDelta = scaledWidth - t.bannerSize.width
                let anchoredX: CGFloat
                switch t.placement.position {
                case .topRight, .middleRight, .bottomRight:    anchoredX = bannerAXOrigin.x - widthDelta
                case .topCenter, .middleCenter, .bottomCenter: anchoredX = bannerAXOrigin.x - widthDelta / 2
                default:                                        anchoredX = bannerAXOrigin.x
                }
                customBannerManager.move(key: CFHash(window),
                                         axTopLeft: CGPoint(x: anchoredX, y: bannerAXOrigin.y),
                                         width: scaledWidth,
                                         height: t.bannerSize.height * scale,
                                         scale: CGFloat(scale))
                return
            }
        }

        log.debug("snapWindow: placing at (\(t.windowOrigin.x, format: .fixed(precision: 1)), \(t.windowOrigin.y, format: .fixed(precision: 1)))")
        placeNative(window, at: t)
        armAutoDismiss(in: window)
    }

    private func startScaleHammer(bannerElement: AXUIElement, naturalSize: CGSize, scale: Double) {
        stopScaleHammer()
        guard abs(scale - 1.0) > 0.001 else { return }
        let target = CGSize(width: naturalSize.width * scale, height: naturalSize.height * scale)
        activeBannerElement = bannerElement
        targetBannerSize = target
        log.info("scaleHammer: starting — \(Int(target.width))×\(Int(target.height)) at \(String(format: "%.2f", scale))×")

        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16))
        var writeCount = 0
        timer.setEventHandler { [weak self] in
            guard let self, let el = self.activeBannerElement else { return }
            var sz = self.targetBannerSize
            guard let v = AXValueCreate(.cgSize, &sz) else { return }
            AXUIElementSetAttributeValue(el, kAXSizeAttribute as CFString, v)
            writeCount += 1
        }
        timer.resume()
        scaleTimer = timer
    }

    func stopScaleHammer() {
        if let t = scaleTimer { t.cancel(); scaleTimer = nil; log.info("scaleHammer: stopped") }
        activeBannerElement = nil
    }

    private func isBannerReady(_ window: AXUIElement) -> Bool {
        findBannerElement(in: window) != nil && appName(for: window) != nil
    }

    func repositionWindow(_ window: AXUIElement, attempt: Int = 0) {
        let gen = nextGeneration(for: CFHash(window))
        let testGroupID = effectiveTestGroup(for: window)

        if testGroupID == nil, attempt < 3, !isBannerReady(window) {
            let delay: Double = [0.05, 0.15, 0.35][attempt]
            logger.log("Banner not ready — retry \(attempt + 1)/3 in \(Int(delay * 1000))ms", level: .debug, tag: "Banner")
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isCurrentGeneration(gen, for: CFHash(window)) else { return }
                self.repositionWindow(window, attempt: attempt + 1)
            }
            return
        }
        if testGroupID == nil, attempt >= 3, !isBannerReady(window) {
            let subrole = window.stringAttribute(kAXSubroleAttribute as String) ?? "none"
            let context = recentDisplayEventDescription().map { ", \($0)" } ?? ""
            logger.log("Readiness gate exhausted after 3 retries — proceeding as non-banner (window subrole: \(subrole)\(context))", tag: "Banner")
        }

        log.debug("repositionWindow: computing base target (stackIndex=0)")
        guard let baseInfo = targetOrigin(for: window, stackIndex: 0), let settings else {
            log.debug("repositionWindow: no base target or no settings — bailing")
            return
        }

        if settings.holdWhileAsleep, isDisplaySleeping {
            log.debug("repositionWindow: display sleeping — queuing window")
            setWindowPosition(window, to: Self.parkPoint)
            if !pendingWakeWindows.contains(where: { CFEqual($0, window) }) {
                pendingWakeWindows.append(window)
            }
            return
        }
        let stackIndex = stackIndex(for: window, baseTarget: baseInfo)
        log.debug("repositionWindow: resolved stackIndex=\(stackIndex)")
        guard let info = targetOrigin(for: window, stackIndex: stackIndex) else {
            log.debug("repositionWindow: no target for stackIndex=\(stackIndex) — bailing")
            return
        }

        log.debug("repositionWindow: generation=\(gen) target=(\(info.windowOrigin.x, format: .fixed(precision: 1)),\(info.windowOrigin.y, format: .fixed(precision: 1))) bannerSize=\(info.bannerSize.width, format: .fixed(precision: 0))×\(info.bannerSize.height, format: .fixed(precision: 0))")

        let scale: Double
        var useCustomBanner: Bool
        let animation: BannerAnimation
        if let testGroup = testGroupID {
            scale = settings.effectiveBannerScale(forGroupID: testGroup)
            useCustomBanner = settings.shouldUseCustomBanner(forGroupID: testGroup)
            animation = settings.effectiveBannerAnimation(forGroupID: testGroup)
        } else {
            let name = appName(for: window)
            scale = settings.effectiveBannerScale(for: name)
            useCustomBanner = settings.shouldUseCustomBanner(for: name)
            animation = settings.effectiveBannerAnimation(for: name)
        }
        if isNCPanelOpen(window) {
            useCustomBanner = false
            logger.log("Notification Center panel — forcing native move (no custom overlay)", tag: "Banner")
        }
        let resolvedName: String
        if testGroupID != nil { resolvedName = "Test" } else { resolvedName = appName(for: window) ?? "unknown" }
        let modeLabel = useCustomBanner ? "custom" : "native"
        let scaleLabel = scale != 1.0 ? " \(String(format: "%.0f%%", scale * 100))" : ""
        logger.log("\(resolvedName) → \(info.placement.position.rawValue), \(modeLabel)\(scaleLabel), pos (\(Int(info.windowOrigin.x)), \(Int(info.windowOrigin.y)))", tag: "Banner")

        let identified = hasIdentifiedBanners(window)
        if useCustomBanner, identified {
            nativePiles.removeValue(forKey: CFHash(window))
            syncCustomPile(window, target: info)
            scheduleHolds(window: window, stackIndex: stackIndex, generation: gen)
            return
        }
        if identified { dismissCustomPile(CFHash(window)) }

        if useCustomBanner {
            let key = CFHash(window)
            let activeState = customBannerManager.isActive(key: key) ? "already active" : "new"
            logger.log("Custom [\(resolvedName)] \(activeState), hasOtherActive=\(customBannerManager.hasActive), attempt=\(attempt)", tag: "Custom")

            if testGroupID != nil && !customBannerManager.isActive(key: key) && customBannerManager.hasActive {
                logger.log("Test mode: extra NC window parked off-screen", tag: "Custom")
                hideOffscreen(window, atX: info.windowOrigin.x)
                scheduleHolds(window: window, stackIndex: stackIndex, generation: gen)
                return
            }

            if customBannerManager.isActive(key: key), !(testGroupID == nil && overlayContentChanged(for: window)) {
                hideOffscreen(window, atX: info.windowOrigin.x)
                let scaledWidth = info.bannerSize.width * scale
                let widthDelta = scaledWidth - info.bannerSize.width
                let bannerAXOrigin = CGPoint(x: info.windowOrigin.x + info.bannerOffsetInWindow.x,
                                             y: info.windowOrigin.y + info.bannerOffsetInWindow.y)
                let anchoredX: CGFloat
                switch info.placement.position {
                case .topRight, .middleRight, .bottomRight:    anchoredX = bannerAXOrigin.x - widthDelta
                case .topCenter, .middleCenter, .bottomCenter: anchoredX = bannerAXOrigin.x - widthDelta / 2
                default:                                        anchoredX = bannerAXOrigin.x
                }
                customBannerManager.move(key: key, axTopLeft: CGPoint(x: anchoredX, y: bannerAXOrigin.y),
                                         width: scaledWidth, height: info.bannerSize.height * scale)
                scheduleHolds(window: window, stackIndex: stackIndex, generation: gen)
                return
            }

            let bannerEl = findBannerElement(in: window) ?? window
            // Extract real test content first; fixed text is only a fallback.
            var content = extractBannerContent(from: bannerEl, knownAppName: appName(for: window))
            if testGroupID != nil {
                // Use our icon for tests even when the osascript fallback attributes the native
                // banner to Script Editor.
                content = content.map {
                    BannerContent(appName: $0.appName, title: $0.title, subtitle: $0.subtitle,
                                  body: $0.body, appIcon: NSApp.applicationIconImage)
                } ?? BannerContent(
                    appName: "NotificationNanny",
                    title: "Test Notification",
                    body: "Thank you for using NotificationNanny!",
                    appIcon: NSApp.applicationIconImage
                )
            }
            if let content {
                logger.log("Overlay: \(content.appName) — \(LogPrivacy.describe(content.title.isEmpty ? content.body : content.title))", tag: "Custom")
                hideOffscreen(window, atX: info.windowOrigin.x)

                let scaledWidth = info.bannerSize.width * scale
                let widthDelta = scaledWidth - info.bannerSize.width

                let bannerAXOrigin = CGPoint(
                    x: info.windowOrigin.x + info.bannerOffsetInWindow.x,
                    y: info.windowOrigin.y + info.bannerOffsetInWindow.y
                )

                let anchoredX: CGFloat
                switch info.placement.position {
                case .topRight, .middleRight, .bottomRight:
                    anchoredX = bannerAXOrigin.x - widthDelta
                case .topCenter, .middleCenter, .bottomCenter:
                    anchoredX = bannerAXOrigin.x - widthDelta / 2
                default:
                    anchoredX = bannerAXOrigin.x
                }
                let finalAXOrigin = CGPoint(x: anchoredX, y: bannerAXOrigin.y)

                let capturedEl = bannerEl
                let capturedName = content.appName
                let bannerBackground = testGroupID != nil
                    ? settings.effectiveBannerColor(forGroupID: testGroupID!)
                    : settings.effectiveBannerColor(for: appName(for: window))
                if bannerBackground == .clear {
                    logger.log("Custom overlay untinted — rendering with system appearance (scale=\(String(format: "%.2f", scale))×, animation=\(animation.rawValue))", tag: "Custom")
                }
                customBannerManager.showBanner(
                    content: content,
                    axTopLeft: finalAXOrigin,
                    width: scaledWidth,
                    height: info.bannerSize.height * scale,
                    scale: scale,
                    backgroundColor: bannerBackground,
                    textColor: settings.effectiveBannerTextColor,
                    redactContent: testGroupID.map { settings.effectiveBannerRedaction(forGroupID: $0) }
                        ?? settings.effectiveBannerRedaction(for: appName(for: window)),
                    autoDismissSeconds: settings.autoDismissSeconds,
                    animation: animation,
                    onOpen: { [weak self] in self?.handleBannerTap(appName: capturedName, bannerElement: capturedEl) },
                    onUnderlyingDismiss: { [weak self] in self?.retireUnderlyingWindow(window) },
                    key: key
                )
                if testGroupID == nil { overlayContent[key] = content }
                scheduleHolds(window: window, stackIndex: stackIndex, generation: gen)
                return
            }
            if attempt < 3 {
                let delay: Double = [0.05, 0.15, 0.35][attempt]
                logger.log("Content extraction retry \(attempt + 1)/3 in \(Int(delay * 1000))ms", tag: "Custom")
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self, self.isCurrentGeneration(gen, for: CFHash(window)) else { return }
                    self.repositionWindow(window, attempt: attempt + 1)
                }
                return
            }
            logger.log("Content extraction failed after 3 retries — falling back to native banner", level: .warn, tag: "Custom")
        }

        if customBannerManager.isActive(key: CFHash(window)) {
            customBannerManager.dismiss(key: CFHash(window))
            overlayContent.removeValue(forKey: CFHash(window))
        }

        if allExpired(window) {
            hideOffscreen(window, atX: info.windowOrigin.x)
            return
        }
        placeNative(window, at: info)

        scheduleHolds(window: window, stackIndex: stackIndex, generation: gen)

        if settings.autoDismissSeconds > 0, !armAutoDismiss(in: window) {
            log.debug("repositionWindow: no banner identifiers — auto-dismissing the window after \(settings.autoDismissSeconds, format: .fixed(precision: 1))s")
            scheduleAutoDismiss(window: window, info: info, generation: gen)
        }
    }

    func handleBannerTap(appName: String, bannerElement: AXUIElement) {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == appName }) {
            app.activate()
        }
        AXUIElementPerformAction(bannerElement, kAXPressAction as CFString)
    }

    private func scheduleHolds(window: AXUIElement, stackIndex: Int, generation gen: Int) {
        for delay in [0.1, 0.5, 1.0, 2.0] as [Double] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isCurrentGeneration(gen, for: CFHash(window)) else { return }
                self.snapWindow(window, stackIndex: stackIndex)
            }
        }
    }
}
