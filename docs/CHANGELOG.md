# Changelog

All notable changes to NotificationNanny are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [8.0.8] — 2027-01-01

### Fixed
- **NotificationNanny crashed at launch** when banners from two or more apps were already on screen together, for example after updating with a calendar alert up, and kept crashing until they were gone. It now starts normally and places them.

## [8.0.7] — 2027-01-01

### Added
- **Exception groups can match words in a notification.** Give a group keywords and it takes every banner whose title or text contains one of them, with or without apps. Matching ignores case and accents. A group with keywords can also hide its banners completely.
- **A self check.** Diagnostics can post one test notification and make sure NotificationNanny can still find, read and place the banner. If it can't, the menu bar menu says so and offers Run Check Again and Report a Bug. It can also run by itself after each macOS update. That's off by default, because it shows a test banner you didn't ask for.
- **An update dot.** When a newer version is out, a small amber dot appears on the menu bar icon and the menu offers to update. NotificationNanny checks at most once a week and when Settings opens.
- **What's new.** After an update, Settings shows once what changed.
- **Japanese, Dutch and Portuguese**, and labels that were still in English are now translated in every language.
- **A Permissions page** in Settings lists what NotificationNanny uses and why, and lets you allow or remove each permission where macOS allows.
- **Expanded custom banners match the native ones.** They show the same buttons in the same order, with the rest under More Actions, and Calendar's day view is drawn as on the real banner.
- **Clear All beside piles of custom banners.** A pile of two or more banners gets Notification Center's own Clear All button on the side away from the screen edge, always on screen. It clears the pile at once.

### Changed
- **The custom Notification Center opens faster and is no longer marked as beta.** It opens with the last widget pictures right away and updates them once the panel has settled.
- **Background colours show exactly as picked**, wide gamut included, with a strength slider from Glass to Exact color and a preview on light and dark. Preset colours start glassy, picked ones exact. Colours saved before keep their look. Exception group positions moved into the Position tab.
- **Test notifications can be sent one after another.** There's no hidden wait between them any more, and each gets its own number.
- **Menus and buttons hold a banner only while you use them.** Afterwards it gets its remaining time back, at least 3 seconds. A new auto dismiss time applies to banners already on screen.
- **NotificationNanny no longer asks for notification permission at launch**, and Pause during Focus is removed.

### Fixed
- **Banners from different groups piled up in one spot.** When a native banner arrived while custom banners were showing, every banner moved to the newest one's position. Each group's banners now keep their own spot.
- **Banners were sometimes not moved at all.** Notification Center can stop listing its banner window to Accessibility for a while. NotificationNanny now finds it again on its own, and the menu says so if it can't.
- **Join and other buttons on custom banners stopped working after about 5 seconds.** The real banner behind ours now stays alive while the pointer or a menu is on the custom one.
- **The control permission link didn't open on macOS 27.3**, where the permission was renamed. Settings now opens Privacy & Security and gives the steps.
- **Banners could stay off screen.** At top positions, after Snooze, Disable or screen sharing, and after a desktop switch, a banner could stay hidden. Those banners now show again, and banners whose text couldn't be read at first are read again until it appears.
- **Banners landed in the wrong place.** A burst from one app now keeps the order it was sent in, a pile taller than the screen keeps its newest banner in view, nothing moves while the display sleeps, and on macOS 14 and 15 separate banners stack by their real heights. Each display keeps its own position, and displays are matched by a key that survives restarts, presets included.
- **A banner on screen jumped back while you dragged its position in Settings**, then lagged behind and caught up with a jump. It now follows the pointer smoothly.
- **Closed banners came back**, and expired ones could show again beside a live one. Custom banners are now also sized to their text.
- **Settings didn't always apply at once.** Blur and colours now change banners already on screen, and a restart after a wake keeps deadlines and the pile's order.
- **Clearing in the custom Notification Center.** With the app filter on, a section's × and the footer × clear only the apps shown. The panel now slides fully off screen and closes promptly.
- **Backups left out the cleanup setting.** Backups now include it, older ones import it as off, and Reset turns it off. A bad display ID in preferences no longer stops NotificationNanny from launching.
- **Smaller fixes.** Custom sounds stay silent while screen sharing pauses banners, keywords are matched once a banner's text has settled, only the first app opened by a banner action is brought forward, and the cleanup setting now says it keeps each app's 25 newest.

## [8.0.6] — 2026-12-04

### Added
- **Blur Text for each exception group.** A group can follow All apps, always blur its banners' text, or never blur it, so one app can stay private while the others show what they say.
- **Optional cleanup in the custom Notification Center.** With "Automatically remove notifications older than the 25 newest" on, each app keeps its 25 newest notifications and older ones are closed. It is off unless you turn it on, and closed notifications are gone from the system's Notification Center as well.

### Fixed
- **Some custom banners grew far too tall.** Notification Center can report a banner several times taller than what it shows, up to the full height of the screen, and the custom banner drew all of it as empty colour. When the reported height is clearly too large, a custom banner now takes the height its text and buttons need, and otherwise keeps the system's height as before.

## [8.0.5] — 2026-11-15

### Added
- **A Notification Center of its own (experimental).** With it on, clicking the clock opens NotificationNanny's list of your notifications in place of the system's panel. It is drawn like the system's, in Light and Dark Mode, with stacks, expanded groups, Show Less, Clear and Clear All, and everything you do in it goes to the real Notification Center, which stays open off screen. Rows take your banners' colour, text colour and privacy blur, and the panel has its own size, side of the screen, screen and animation. It can show when each notification arrived, filter by app, and show the real widgets, which needs Screen Recording and is off unless you turn it on. Widgets are left out otherwise.
- **The app's own buttons and inline replies on custom banners and in the custom Notification Center.** Hovering a custom banner shows the system's Options menu and chevron; opening its details shows the buttons, such as Reply, Archive or Snooze. A reply is typed into Notification Center's own field, so the app receives it as from a system banner.
- **A Notification Center tab in Settings** for all of the above.

### Changed
- **Custom banners look like the system's in every state:** hovered, with details shown, and with a reply open. The close button appears where the system's does, and an app without an icon gets the system's generic one instead of a bell.

### Fixed
- **Custom banners in Light Mode were darker than the system's on light backgrounds and lighter on dark ones.** The glass now lets as much of the background through as the system's and brightens it the same way. Measured against the real banner, the difference over eight backgrounds went from 6.2 to 3.3 levels, and from 3.3 to 3.0 in Dark Mode, where the edge now catches the light like the system's.
- **Hovering a custom banner is noticed reliably.** NotificationNanny is never the active app, and the hover macOS reports can miss an app that isn't. The close button and the new controls now follow the pointer itself.

## [8.0.4] — 2026-10-25

### Added
- **Custom banners from different exception groups pile up in their own spots.** When every banner on screen uses the custom banner, each one goes where its group puts it, so one app can show top center while another shows bottom right at the same time. If any of them is a native banner, they all share one pile as before, since macOS keeps native banners in one window.
- **Crash details in Diagnostics.** The session log is now also written to disk, and each launch keeps the previous session's file, so a bug report after NotificationNanny quit on its own still has the log from before it. Diagnostics shows the last crash macOS recorded: its date, version, exception and where in NotificationNanny it happened.

### Fixed
- **Banners stayed on the main display after Notification Center had been opened.** Whether the panel was open was guessed from Notification Center's focused window, and opening and closing it left that focus behind, so every later banner was treated as the panel and left where macOS put it. The panel is now detected reliably.
- **"Don't move Notification Center" is back, and both settings work.** On, Notification Center opens on the screen whose menu bar clock you click and is left there; it used to be pulled over to the main display. Off, it moves to the screen your banners go to and is left alone while open, where it used to be dragged to the banner position, cut off and unscrollable. macOS sizes the panel for the screen it opens on and doesn't let apps resize it, so moved to a smaller screen its bottom is still cut off. Backups carry the setting again.
- **Stacks in Notification Center slid up past the top of the screen when expanded.** Following a bottom pile of banners kept pulling the panel with it. Following now stops while the panel is open.
- **NotificationNanny was slow to take over after the Mac woke.** Right after a wake Notification Center can take several seconds to answer, and NotificationNanny waited on every call, so banners stayed in the macOS style until it recovered. Calls now give up after a second and the next pass catches up. Banners that arrived during a Focus or a screen share are taken over as soon as it ends, and after a wake NotificationNanny reconnects to Notification Center if needed.
- **On macOS in a language other than English, banners weren't closed.** Banners are closed through their Close or Clear All button, and those names were only looked for in English. Auto-dismiss never closed a banner, and closing a custom banner left the real one behind it. The names are now read from Notification Center's own translations, in every language it ships.
- **The Settings window could be shrunk until its content was cut off,** and that size came back on every launch. It now stops at a size where everything fits, and a smaller saved size is enlarged.

## [8.0.3] — 2026-10-04

### Added
- **Stacking order for custom banners.** The Banner tab has a new Stacking setting: newest notification on top, as before, or newest at the bottom with the oldest on top. It orders the pile by when each notification arrived. It only applies to the custom banner; macOS lays out its own banner pile and always puts the newest on top.
- **Settings follow Light Mode** (#37). The Settings window was always dark, whatever the system appearance. It now follows it: a light window, sidebar and cards in Light Mode, with the same graphite look as before in Dark Mode. Text that was a fixed light grey (muted labels, the activity log) uses the system's label colours in Light Mode, so it stays readable, and the animation preview shows a light banner, as macOS does.
- **Light Mode colours.** Large accent areas in light mode (the Send Test Notification button, switches, segmented controls, a selected chip or group) are graphite, where the deep amber read as brown on white, and the selected sidebar item is a neutral grey with an amber icon instead of a tan wash. Small accents such as links and icons stay amber. Dark Mode is unchanged.
- **Appearance setting.** General has a new Appearance row to keep the Settings window in Light or Dark regardless of macOS, or to follow the system, which is the default. Banners are not affected: they always follow macOS, as the system banners do. The Exceptions tab's "Appearance" label is now translated too.

### Fixed
- **Banner piles move smoothly.** When a notification joined or left a pile, the system banners dipped and snapped back, and the ones above a closed notification dropped into its place in one step. NotificationNanny now follows macOS's own slide frame by frame, so the banner in the corner stays put while the others glide, and a pile that has to move as a whole glides there. Custom banners glide into place too, and one that is closing keeps its spot until it has gone, so the next one no longer slides underneath it.
- **Notifications at a bottom position piled up off the bottom of the screen.** Persistent notifications stay until closed, and macOS lays them out downward from the newest one, so with a bottom position every further notification pushed the older ones further off the screen. They are now placed as one pile that grows upward from the corner, and the pile is kept on screen as a whole: whatever the position or offset, if it would run off an edge, everything moves back together. Custom banners now show every notification in the pile, each as its own banner, where before only the newest was visible and the rest stayed hidden.
- **With auto-dismiss on, notifications could stop appearing altogether.** Since macOS 26 every banner lives in one shared window, but auto-dismiss hid that whole window and kept it hidden, so every notification after the first dismissed one stayed out of sight until macOS happened to replace the window. The timer was also per window, so it could fire seconds into a newer banner. Auto-dismiss now closes just the banner it was started for, the same as clicking its close button, and each banner gets its own full delay. Closing a custom banner closes the notification behind it the same way. Auto-dismissed notifications no longer stay in Notification Center afterwards.
- **The Settings window could open as tall as the screen, or taller.** It resized itself to the full height of whatever the tab contained, and a leftover size lock from before 8.0.0 kept pulling it back to 660x640, so the size you set did not stick either. The window now opens at a compact 640x480, can be resized freely down to 620x440, and keeps the size you choose. Sizes saved by earlier versions are not reused, so everyone starts from the new default once.
- **Test notifications show NotificationNanny's icon.** Without notification permission a test is sent through AppleScript, which macOS shows as coming from Script Editor, so the test banner carried Script Editor's icon. A custom banner now always uses NotificationNanny's icon for a test, and if notification permission was never answered, sending a test asks for it, so the system banner shows the right icon too.

## [8.0.2] — 2026-09-24

### Fixed
- **Custom banners showed a bell instead of the app's icon.** The icon is found from the app name Notification Center shows, and the lookup only tried `<name>.app` in four folders, so it failed for apps whose name differs from their file name (Find My, Voice Memos), apps in subfolders, and Safari. It now searches an index of installed apps by every name they can be shown under.
- **A custom banner could show another app's icon, or the bell for every notification.** Since macOS 26 all banners share one window, and the app name was cached per window, so the first banner's app stuck to the ones after it. The name is now read again for every new banner.
- A failed icon lookup was never retried, so an app installed after NotificationNanny started kept the bell until relaunch. It is now retried after 30 seconds.

## [8.0.1] — 2026-09-23

### Fixed
- **The custom banner now looks like the real one.** Picking any banner animation other than Default replaces the system banner with NotificationNanny's own, and that banner never matched. It was darker, it showed an app name row and a timestamp that macOS does not have, in Light Mode it stayed dark, and no colour setting could make it look like Notification Center (#27). It is now a replica of the macOS 26 banner, measured against the real one over eight backdrops in both Light and Dark Mode: the same Liquid Glass background, corner radius, icon size, text layout and text colour. Tinted banners work as before.
- **Long notifications are no longer cut off in the custom banner.** It was always 62pt tall. It now takes the height of the banner it replaces, so titles wrap to two lines and bodies to three, as they do in Notification Center.
- **Subtitles get their own line** instead of being run into the body.
- The close button appears over the top left corner on hover, where macOS puts it, and the custom banner no longer casts a dark outline.
- **Send Test Notification** with a custom banner showed placeholder text and a bell instead of the test notification's real title and app icon.

### Added
- `scripts/banner-lab` captures the real banner and the custom one in the same spot and scores the difference pixel by pixel, so the replica can be checked again after a macOS update.

### Changed
- Before macOS 26 the custom banner uses the new layout on the previous background material, since Liquid Glass does not exist there.

## [8.0.0] — 2026-09-20

### Fixed
- **Banners not repositioned at all on macOS 26.6 and later** — since macOS 26 a banner is no longer its own window. It is a SwiftUI view inside a single fullscreen `AXSystemDialog` host that persists between notifications, so `kAXWindowCreatedNotification`, the event the engine had always treated as "a banner arrived", stopped firing entirely. Measured on 27.0: zero window-created events per banner against three layout-changed events. The only thing still repositioning anything was an accident, where an unrelated element's destroy event triggered a sweep that happened to catch a banner, which is why the failure looked intermittent rather than total. The observer now also subscribes to `kAXLayoutChangedNotification` and sweeps on it, coalesced. Reports on other tools concluded Apple had made this impossible; the host window is in fact still position-settable and the write holds, the arrival signal simply moved.
- **Settings window could not be resized** — `minSize` and `maxSize` were both pinned to 660x640, so every tab was locked to the height of whichever needed the most room. The Position tab uses roughly half of that, and the rest was dead space that could not be reclaimed. Now resizable with a 620x440 floor, a smaller default, and the chosen size is remembered across launches.
- **Scaling a live banner squished it**, and dragging the position tile did AX work on every frame.
- **The screen preview counted the menu bar twice**, so the previewed position drifted from where banners actually landed.
- **The app picker in Exceptions put checkmarks on the wrong rows** after clicking.
- Info.plist's minimum macOS version no longer disagrees with the Homebrew cask's `depends_on` requirement, now guarded by a CI check.

### Added
- **Localization** — the interface is available in English, German, Spanish, French, and Italian, switchable from General without relaunching.
- **Hiding the menu bar icon now asks first** and tells you how to get back in, since it otherwise removes the only visible route to Settings.
- Screen previews are drawn as true-to-scale representations of your actual displays, so the preview matches where a banner really lands.

### Changed
- New graphite and amber palette throughout, plus a custom bell glyph in place of the SF Symbol.
- The position controls sit beside the preview, and the separate offset sliders are gone; drag the banner on the preview instead.
- Import and Export folded into General, the assigned-apps picker rebuilt, and per-group settings consolidated.
- Custom banners no longer redraw on every drag frame, and dragging no longer saturates the main thread.
- The release workflow's cask bump finally lands. Every run from 7.3.1 to 7.7.0 failed at its final step: the `release` event checks out a detached HEAD, so a bare `git push` had nothing to push to and `Casks/notificationnanny.rb` was never updated, leaving the bump to be done by hand. It now pushes explicitly to `main`. The zip upload also uses `--clobber`, so the job can be re-run after a later step fails instead of colliding with the asset it already attached.
- `dev.sh` and `build-app.sh` now share one bundle assembly step. They had drifted, and `dev.sh` was producing bundles with no menu-bar artwork and no localizations.
- Building now requires full Xcode. The Command Line Tools stopped shipping the SwiftUI macro plugin in their 27.0 release.
- `CONTRIBUTING.md` is gone; setup, toolchain requirements and coding conventions now live in `ARCHITECTURE.md`, which is the single document for how the project works and builds.

## [7.7.0] — 2026-08-10

### Added
- **Custom banner text color** — a global override for the custom renderer's text (title, body, app name, timestamp). Leaving it unset keeps text on the system's adaptive `.primary`/`.secondary`/`.tertiary` styles rather than a fixed color, so it stays legible against the banner's own light/dark-adaptive background (see the Fixed entry below). Configurable from the Banner tab next to Background Color.
- Universal (arm64 + x86_64) release builds — the release workflow now builds with `UNIVERSAL=1` and verifies both architectures are present with `lipo` before packaging, so Intel Macs installing via Homebrew get a binary that actually launches. (Previously, only arm64 was shipped; Intel installs failed with "unsupported.") Building a universal artifact requires full Xcode (not Command Line Tools) — see `docs/RELEASING.md`.

### Fixed
- **Persistent-style notifications not repositioned** — macOS renders "Persistent" notification style (System Settings → Notifications → app → Notification style) with the `AXNotificationCenterAlert`/`AlertStack` accessibility subrole instead of the `AXNotificationCenterBanner`/`BannerStack` subrole used by "Temporary" style. NotificationNanny only recognized the Banner subroles, so Persistent notifications were never identified as banners — the app name couldn't be resolved, the readiness gate never passed, and after retries were exhausted the notification was left exactly where macOS natively placed it (not the cursor's screen, not the user's configured position). Both Alert subroles are now recognized.
- **Custom banner color mismatch on non-default animations** — picking any banner animation other than Default forces the custom-overlay rendering path even with no tint set. That overlay forced a `.darkAqua` appearance and painted a flat black overlay to approximate the native banner's look — correct-looking only when the system happened to already be in Dark Mode. In Light Mode, picking an animation swapped a light native banner for a dark custom one. The overlay's background now inherits the system's actual current appearance instead of a hardcoded approximation.
- `depends_on macos: ">= :sonoma"` in the Homebrew cask used a deprecated string-comparison form, printing a verbose warning on every `brew` invocation involving the tap. Changed to the plain-symbol form (`depends_on macos: :sonoma`), same minimum-version meaning.

### Changed
- `NotificationNannyCore`'s 31 source files, previously flat, are now grouped into `Engine/`, `Models/`, `UI/{SettingsView,MenuBar,Overlay}/`, `System/`, and `Diagnostics/` (file moves only — no logic changes). See `docs/ARCHITECTURE.md` for the updated module map.
- Two previously silent skip paths (an unrecognized-subrole large NC window, and readiness-gate exhaustion) now log a user-visible reason including the AX subrole, so a future diagnostics paste can distinguish "genuinely not a banner" from "a subrole we don't recognize yet" without needing a live repro. The readiness-gate log also reports elapsed time since the last display wake / screen-configuration-change event, to help tell a recognition gap apart from an AX-service warm-up timing issue.

## [7.6.1] — 2026-07-17

### Fixed
- **Saved position silently reverting to the default corner** — per-screen placements and the forced-display override were keyed by the raw `CGDirectDisplayID`, which macOS can reassign to the same physical monitor across sleep/wake or a dock reconnect. When that happened the saved entry was orphaned and lookups fell back to the default position. Placements and display overrides are now keyed by a persistent per-monitor identifier (`CGDisplayCreateUUIDFromDisplayID`) that survives those reassignments, with a one-time migration of existing settings.
- **Dismissing a custom banner revealed the native notification underneath** — the custom overlay only parked the real Notification Center banner off-screen under a few short-lived holds, so once the overlay was closed (✕, tap-to-open, or auto-dismiss) the native banner popped back into view. Dismissing the overlay now retires the underlying banner too.

### Added
- Display-topology logging (`Display`-tagged) on every screen-configuration change and wake — records each connected display's ID and stable key so a diagnostics report reveals whether macOS reassigned a monitor's display ID, and a one-time log line when legacy settings are migrated to the stable keys.

### Changed
- `didChangeScreenParametersNotification` handling is now debounced, collapsing the 2–3 events macOS fires per topology change into a single repositioning sweep against the settled layout.

## [7.6.0] — 2026-06-26

### Added
- **Apply a report** (Diagnostics → Developer) — paste a diagnostics report and the app takes over the settings it describes (default position, behavior toggles, auto-dismiss, banner scale) for local reproduction of a user's configuration.
- Diagnostics report now includes the user's **default position** and a **Behavior** summary of every key toggle (`protectDesktopWidgets`, `holdWhileAsleep`, `avoidNCPanel`, `followActiveScreen`, `pauseWhileStreaming`, `pauseDuringFocus`), so bug reports state up front whether a given path is even active.
- User-visible (`Widget`-tagged) logging when desktop widgets are protected, when a display-sleep park leaves them in place, and when the safety net refuses to park one.

### Changed
- Simplified the Diagnostics tab to a single **Copy Diagnostics** action (settings + system info + activity log in one paste); moved the activity log and edge-case tools under a collapsed **Developer** section.

### Fixed
- **Desktop widgets disappearing after display sleep** — `handleDisplaySleep` parked every Notification Center window off-screen, including desktop widgets, which the wake path then refused to restore (the widget-protection guard skips them), stranding them until the widget shelf was re-edited. Sleep now leaves protected widgets in place.
- **Notification Center panel replaced by a stale custom banner** — with "don't move Notification Center" off, the panel was rendered through the custom-overlay path and showed the last notification instead of the real panel. The panel now always uses the native move path, so it appears genuinely at the configured position.
- Added a central guard so no off-screen park can ever strand a protected widget, regardless of code path.

## [7.5.0] — 2026-06-18

### Added
- **Pause during Focus / Do Not Disturb** — optional toggle (General tab) that leaves banners untouched while any macOS Focus mode is active. Backed by `FocusModeMonitor`, which reads the Focus assertion store and caches the result (1s) so the hot reposition path stays cheap.
- **Don't move desktop widgets** — new toggle (default on) that detects widget/NC-chrome windows (small windows with no banner subrole) and leaves them where the user placed them instead of repositioning them.

### Changed
- Backup/restore export now carries the `protectDesktopWidgets` and `pauseDuringFocus` toggles. Both decode as optional, so older backups still import cleanly (absent values fall back to defaults).
- Extracted the log-entry row into its own `LogEntryRow` view; expanded notification testing/debugging tools in the Diagnostics tab.

## [7.3.x] — 2026-06-10 → 2026-06-17

### Added
- **Snooze / pause for N minutes** — temporarily suspend all repositioning with an auto-resume timer; surfaced in the menu bar and the Diagnostics report.
- Export schema versioning (`schemaVersion`) for future-proof backups.
- Diagnostics tab consolidating health checks, the activity log, and edge-case tools (AX-tree dump, back-to-back burst test); "Report a bug" auto-attaches diagnostics.

### Changed
- AX primitives extracted to an `AXUIElement` extension (`AXSupport.swift`), shared by the repositioner and `AppNameResolver`.

### Fixed
- Cluster of back-to-back / rapid-notification races: per-window generation counter, test-banner identity, readiness gate ("second message wasn't custom"), overlay content refresh, and a transient width clamp.
- Title/body extraction now uses `AXStaticText` children (handles commas in sender names and wrapped bodies).
- Screen-reconfiguration handling re-evaluates banners on display connect/disconnect/mirror.

## [7.0.0 – 7.2.1] — 2026-06-01 → 2026-06-05

### Added
- **Banner tint** — overlay any color on the banner background (presets or full color picker).
- **Appear animations** — Default, Slide, Bounce, Fade, Scale; selectable globally and per group.
- Per-group banner color independent of the global tint; per-group test button.

### Changed
- `SettingsView` split into eight per-tab view files.
- `BannerTint` value type replaces the `bannerColorR/G/B` optional triple.
- `PrivateWindowAPI` namespace isolates all private CGS/SkyLight SPI; dead scale-gauntlet code removed.

## [6.x] — 2026-05-07 → 2026-06-01

### Added
- Per-app rules (Exceptions): named groups with their own position, display, banner mode, scale, and tint.
- Per-exception screen selection; in-app Homebrew auto-updater with live output; update checker.
- App-icon display, banner stacking, pause-while-screen-sharing, hold-while-display-asleep.
- Accessibility permission monitoring; injectable settings via `NotificationSettingsProviding`.

## [3.0.0 – 5.0.0] — 2026-05-07

### Added
- Presets: save and recall named configurations (up to 5).
- Notification stacking for multiple simultaneous banners.

### Changed
- Removed global hotkeys; fixed a launch hang.

## [0.1.0 – 2.1.0]

Initial public releases: menu-bar app that repositions macOS notification banners to a
user-chosen anchor on any display via the Accessibility API.

[7.6.1]: https://github.com/chessper53/NotificationNanny/releases/latest
[7.3.x]: https://github.com/chessper53/NotificationNanny/releases
[7.0.0 – 7.2.1]: https://github.com/chessper53/NotificationNanny/releases
[6.x]: https://github.com/chessper53/NotificationNanny/releases
[3.0.0 – 5.0.0]: https://github.com/chessper53/NotificationNanny/releases
[0.1.0 – 2.1.0]: https://github.com/chessper53/NotificationNanny/releases
