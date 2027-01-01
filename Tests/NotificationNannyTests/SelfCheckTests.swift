import CoreGraphics
import Foundation
import Testing
@testable import NotificationNannyCore

private func makeDefaults() -> UserDefaults {
    UserDefaults(suiteName: "NotificationNannyTests_\(UUID().uuidString)")!
}

private let old = OSRelease(version: "26.6", build: "25G84")
private let new = OSRelease(version: "26.7", build: "25H12")

@Suite("Self check OS change")
struct SelfCheckOSChangeTests {
    @Test func firstLaunch_recordsTheReleaseWithoutACheck() {
        let store = SelfCheckStore(defaults: makeDefaults())
        #expect(store.noteLaunch(on: old) == false)
        #expect(store.lastOS == old)
    }

    @Test func sameBuild_isNoChange() {
        let store = SelfCheckStore(defaults: makeDefaults())
        store.noteLaunch(on: old)
        #expect(store.noteLaunch(on: old) == false)
    }

    @Test func changedBuild_makesACheckDue() {
        let store = SelfCheckStore(defaults: makeDefaults())
        store.noteLaunch(on: old)
        #expect(store.noteLaunch(on: new) == true)
        #expect(store.lastOS == new)
    }

    @Test func aBuildChangeWithTheSameVersion_counts() {
        #expect(SelfCheck.osChanged(previous: old, current: OSRelease(version: "26.6", build: "25G90")))
        #expect(!SelfCheck.osChanged(previous: nil, current: old))
    }

    /// A check that couldn't run is still due on the next launch.
    @Test func dueCheck_survivesARelaunch() {
        let store = SelfCheckStore(defaults: makeDefaults())
        store.noteLaunch(on: old)
        store.noteLaunch(on: new)
        #expect(store.noteLaunch(on: new) == true)
        store.pending = false
        #expect(store.noteLaunch(on: new) == false)
    }

    @Test func result_roundTrips() {
        let store = SelfCheckStore(defaults: makeDefaults())
        let result = SelfCheckResult(outcome: .failed(.applied), os: new, appVersion: "9.0.0",
                                     date: Date(timeIntervalSince1970: 1_800_000_000), trigger: .manual,
                                     customBanner: true)
        store.lastResult = result
        #expect(store.lastResult == result)
    }
}

@Suite("Self check evaluation")
struct SelfCheckEvaluationTests {
    private let title = "NotificationNanny check"
    private let target = CGRect(x: 1000, y: 40, width: 372, height: 80)

    private func seen(_ handling: SelfCheck.Handling, frame: CGRect? = nil, overlay: Bool = false) -> SelfCheck.Observation {
        SelfCheck.Observation(sawBanner: true, appName: "NotificationNanny", title: title,
                              handling: handling, bannerFrame: frame, overlayShown: overlay)
    }

    @Test func notSeen_fails() {
        #expect(SelfCheck.evaluate(.init(), expectedTitle: title, bannersAllowed: true) == .failed(.sawBanner))
        #expect(SelfCheck.evaluate(.init(), expectedTitle: title, bannersAllowed: nil) == .failed(.sawBanner))
    }

    @Test func failureWhilePausedForSharing_isInconclusive() {
        let moved = seen(.move(expected: target), frame: target)
        let left = seen(.move(expected: CGRect(x: 20, y: 600, width: 372, height: 80)), frame: target)
        #expect(SelfCheck.evaluate(left, expectedTitle: title, bannersAllowed: true, pausedByEnvironment: true)
                == .inconclusive(.screenSharing))
        #expect(SelfCheck.evaluate(.init(), expectedTitle: title, bannersAllowed: true, pausedByEnvironment: true)
                == .inconclusive(.screenSharing))
        #expect(SelfCheck.evaluate(moved, expectedTitle: title, bannersAllowed: true, pausedByEnvironment: true)
                == .passed)
        #expect(SelfCheck.evaluate(left, expectedTitle: title, bannersAllowed: true, pausedByEnvironment: false)
                == .failed(.applied))
    }

    @Test func screenSharingPause_blocksTheCheck() {
        #expect(SelfCheck.blocker(enabled: true, snoozed: false, accessibility: true, screenAsleepOrLocked: false,
                                  pausedByEnvironment: true) == .screenSharing)
        #expect(SelfCheck.blocker(enabled: true, snoozed: false, accessibility: true, screenAsleepOrLocked: false,
                                  pausedByEnvironment: false) == nil)
    }

    /// A real notification quoting the check's title must never be taken for it.
    @Test func ownBanner_needsTitleMarkerAndSender() {
        let senders = ["NotificationNanny", "Script Editor"]
        let marker = "(check 3F2A)"
        let ours = "NotificationNanny, \(title), This checks that your banners still work. \(marker)"
        #expect(SelfCheck.isOwnBanner(description: ours, sender: "NotificationNanny", title: title,
                                      marker: marker, senders: senders))
        #expect(SelfCheck.isOwnBanner(description: ours, sender: "script editor", title: title,
                                      marker: marker, senders: senders))
        let quoted = "Slack, Jane Doe, did you see \(title)? \(marker)"
        #expect(!SelfCheck.isOwnBanner(description: quoted, sender: "Slack", title: title,
                                       marker: marker, senders: senders))
        #expect(!SelfCheck.isOwnBanner(description: "NotificationNanny, \(title), (check 0000)",
                                       sender: "NotificationNanny", title: title, marker: marker, senders: senders))
        #expect(!SelfCheck.isOwnBanner(description: ours, sender: nil, title: title,
                                       marker: marker, senders: senders))
    }

    @Test func token_isFourHexDigits() {
        let token = SelfCheck.makeToken()
        #expect(token.count == 4)
        let hex = token.allSatisfy { $0.isHexDigit }
        #expect(hex)
    }

    @Test func notSeen_whileBannersMayBeOff_isInconclusive() {
        #expect(SelfCheck.evaluate(.init(), expectedTitle: title, bannersAllowed: false) == .inconclusive(.bannersOff))
    }

    @Test func unreadable_failsTheReadStep() {
        var o = seen(.move(expected: target), frame: target)
        o.title = nil
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .failed(.readContent))
        o.title = "Something else"
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .failed(.readContent))
        o.title = title
        o.appName = " "
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .failed(.readContent))
    }

    @Test func movedToTarget_passes() {
        let o = seen(.move(expected: target), frame: target.offsetBy(dx: 3, dy: -2))
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .passed)
    }

    @Test func leftWhereMacOSPutIt_fails() {
        let o = seen(.move(expected: CGRect(x: 20, y: 600, width: 372, height: 80)), frame: target)
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .failed(.applied))
    }

    @Test func noTarget_failsTheApplyStep() {
        let o = seen(.move(expected: nil), frame: target)
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .failed(.applied))
    }

    @Test func customBanner_passesOnlyWhenShown() {
        #expect(SelfCheck.evaluate(seen(.custom, overlay: true), expectedTitle: title, bannersAllowed: true) == .passed)
        #expect(SelfCheck.evaluate(seen(.custom), expectedTitle: title, bannersAllowed: true) == .failed(.applied))
    }

    @Test func openPanel_isInconclusive() {
        var o = seen(.move(expected: nil), frame: target)
        o.panelOpen = true
        #expect(SelfCheck.evaluate(o, expectedTitle: title, bannersAllowed: true) == .inconclusive(.panelOpen))
    }

    @Test func progress_ordersTheSteps() {
        let none = SelfCheck.progress(.init(), expectedTitle: title)
        var read = seen(.move(expected: nil))
        let readProgress = SelfCheck.progress(read, expectedTitle: title)
        read.title = nil
        let seenProgress = SelfCheck.progress(read, expectedTitle: title)
        let done = SelfCheck.progress(seen(.custom, overlay: true), expectedTitle: title)
        #expect(none < seenProgress && seenProgress < readProgress && readProgress < done)
    }

    @Test func warning_onlyForAFailureOnThisBuildAndVersion() {
        let failed = SelfCheckResult(outcome: .failed(.sawBanner), os: new, appVersion: "9.0.0",
                                     date: Date(), trigger: .osUpdate, customBanner: false)
        #expect(SelfCheck.showsWarning(failed, os: new, appVersion: "9.0.0"))
        #expect(!SelfCheck.showsWarning(failed, os: new, appVersion: "9.0.1"))
        #expect(!SelfCheck.showsWarning(failed, os: old, appVersion: "9.0.0"))
        var passed = failed
        passed.outcome = .passed
        #expect(!SelfCheck.showsWarning(passed, os: new, appVersion: "9.0.0"))
        var unclear = failed
        unclear.outcome = .inconclusive(.bannersOff)
        #expect(!SelfCheck.showsWarning(unclear, os: new, appVersion: "9.0.0"))
        #expect(!SelfCheck.showsWarning(nil, os: new, appVersion: "9.0.0"))
    }
}

@Suite("Self check frame tolerance")
struct SelfCheckFrameToleranceTests {
    private let expected = CGRect(x: 1000, y: 40, width: 372, height: 80)

    @Test func exactAndNearFrames_match() {
        #expect(SelfCheck.frameMatches(expected, expected: expected))
        #expect(SelfCheck.frameMatches(expected.offsetBy(dx: 16, dy: 16), expected: expected))
        #expect(SelfCheck.frameMatches(expected.offsetBy(dx: -16, dy: -16), expected: expected))
    }

    @Test func framesBeyondTheTolerance_dontMatch() {
        #expect(!SelfCheck.frameMatches(expected.offsetBy(dx: 17, dy: 0), expected: expected))
        #expect(!SelfCheck.frameMatches(expected.offsetBy(dx: 0, dy: -17), expected: expected))
        #expect(!SelfCheck.frameMatches(expected.offsetBy(dx: 0, dy: 17), expected: expected))
    }

    /// A banner lower in a pile still lies inside the pile's frame.
    @Test func aBannerInsideThePile_matches() {
        let pile = CGRect(x: 1000, y: 40, width: 372, height: 260)
        #expect(SelfCheck.frameMatches(CGRect(x: 1000, y: 220, width: 372, height: 80), expected: pile))
        #expect(!SelfCheck.frameMatches(CGRect(x: 1000, y: 300, width: 372, height: 80), expected: pile))
    }

    @Test func parkedBanner_doesntMatch() {
        #expect(!SelfCheck.frameMatches(CGRect(x: 1000, y: -9999, width: 372, height: 80), expected: expected))
    }

    @Test func customTolerance_isUsed() {
        #expect(SelfCheck.frameMatches(expected.offsetBy(dx: 30, dy: 0), expected: expected, tolerance: 40))
        #expect(!SelfCheck.frameMatches(expected.offsetBy(dx: 30, dy: 0), expected: expected, tolerance: 4))
    }
}

@Suite("Self check scheduling") @MainActor
struct SelfCheckSchedulingTests {
    @MainActor
    final class Fake {
        var enabled = true
        var afterUpdates = true
        var snoozed = false
        var accessibility = true
        var attached = true
        var asleep = false
        var paused = false
        var os = old
        /// Runs inside the check, before it reports.
        var duringRun: () -> Void = {}
        var scheduled: [@MainActor () -> Void] = []
        var runs: [SelfCheck.Trigger] = []
        var outcome: SelfCheck.Outcome = .passed
        let defaults = makeDefaults()

        func controller() -> SelfCheckController {
            let env = SelfCheckController.Environment(
                isEnabled: { [unowned self] in enabled },
                runsAfterUpdates: { [unowned self] in afterUpdates },
                isSnoozed: { [unowned self] in snoozed },
                hasAccessibility: { [unowned self] in accessibility },
                isAttached: { [unowned self] in attached },
                screenAsleepOrLocked: { [unowned self] in asleep },
                isPausedByEnvironment: { [unowned self] in paused },
                currentOS: { [unowned self] in os },
                appVersion: { "9.0.0" },
                schedule: { [unowned self] _, work in scheduled.append(work) },
                run: { [unowned self] trigger, done in
                    runs.append(trigger)
                    duringRun()
                    done(SelfCheckResult(outcome: outcome, os: os, appVersion: "9.0.0", date: Date(),
                                         trigger: trigger, customBanner: false))
                })
            return SelfCheckController(store: SelfCheckStore(defaults: defaults), environment: env,
                                       logger: NannyLogger())
        }

        /// Simulates a launch on `old` followed by one on `new`.
        func afterUpdate() -> SelfCheckController {
            SelfCheckStore(defaults: defaults).noteLaunch(on: old)
            os = new
            return controller()
        }

        func fireScheduled() {
            let work = scheduled
            scheduled.removeAll()
            work.forEach { $0() }
        }
    }

    @Test func firstLaunch_schedulesNothing() {
        let fake = Fake()
        let c = fake.controller()
        c.launch()
        #expect(fake.scheduled.isEmpty)
    }

    @Test func sameBuild_schedulesNothing() {
        let fake = Fake()
        SelfCheckStore(defaults: fake.defaults).noteLaunch(on: old)
        fake.controller().launch()
        #expect(fake.scheduled.isEmpty)
    }

    @Test func update_runsOneCheckAfterTheDelay() {
        let fake = Fake()
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.count == 1)
        #expect(fake.runs.isEmpty)
        fake.fireScheduled()
        #expect(fake.runs == [.osUpdate])
        #expect(c.lastResult?.outcome == .passed)
        // Done for this update: further opportunities and launches don't check again.
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
        fake.controller().launch()
        #expect(fake.scheduled.isEmpty)
    }

    @Test func automaticCheckOff_skipsThisUpdate_evenWhenTurnedOnLater() {
        let fake = Fake()
        fake.afterUpdates = false
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.isEmpty)
        fake.afterUpdates = true
        c.opportunity()
        fake.controller().launch()
        #expect(fake.scheduled.isEmpty)
        #expect(fake.runs.isEmpty)
        // A check by hand still runs.
        c.runNow()
        #expect(fake.runs == [.manual])
    }

    @Test func automaticCheckTurnedOffWhileWaiting_doesntRun() {
        let fake = Fake()
        let c = fake.afterUpdate()
        c.launch()
        fake.afterUpdates = false
        fake.fireScheduled()
        #expect(fake.runs.isEmpty)
    }

    @Test func disabled_doesntSchedule_untilTurnedOn() {
        let fake = Fake()
        fake.enabled = false
        let c = fake.afterUpdate()
        c.launch()
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
        fake.enabled = true
        c.opportunity()
        #expect(fake.scheduled.count == 1)
    }

    @Test func snoozed_doesntSchedule() {
        let fake = Fake()
        fake.snoozed = true
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.isEmpty)
        #expect(c.blocker == .snoozed)
    }

    @Test func withoutAccessibilityOrWhileLocked_doesntSchedule() {
        let fake = Fake()
        fake.accessibility = false
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.isEmpty)
        fake.accessibility = true
        fake.asleep = true
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
        fake.asleep = false
        c.opportunity()
        #expect(fake.scheduled.count == 1)
    }

    @Test func waitsForTheEngineToAttach() {
        let fake = Fake()
        fake.attached = false
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.isEmpty)
        fake.attached = true
        c.opportunity()
        #expect(fake.scheduled.count == 1)
    }

    @Test func snoozedDuringTheDelay_waitsForTheNextOpportunity() {
        let fake = Fake()
        let c = fake.afterUpdate()
        c.launch()
        fake.snoozed = true
        fake.fireScheduled()
        #expect(fake.runs.isEmpty)
        fake.snoozed = false
        c.opportunity()
        fake.fireScheduled()
        #expect(fake.runs == [.osUpdate])
    }

    @Test func repeatedOpportunities_scheduleOnce() {
        let fake = Fake()
        let c = fake.afterUpdate()
        c.launch()
        c.opportunity()
        c.opportunity()
        #expect(fake.scheduled.count == 1)
    }

    @Test func manualRun_refusedWhileDisabled_allowedOtherwise() {
        let fake = Fake()
        fake.enabled = false
        let c = fake.controller()
        #expect(c.runNow() == .disabled)
        #expect(fake.runs.isEmpty)
        fake.enabled = true
        #expect(c.runNow() == nil)
        #expect(fake.runs == [.manual])
    }

    /// A Focus hides the banner, so the first automatic miss retries instead of warning.
    @Test func automaticMiss_retriesOnce_thenFails() {
        let fake = Fake()
        fake.outcome = .failed(.sawBanner)
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        #expect(c.lastResult?.outcome == .inconclusive(.bannerMissed))
        #expect(c.warning == nil)
        #expect(SelfCheckStore(defaults: fake.defaults).pending)
        // The retry waits for the next opportunity, here the next launch.
        #expect(fake.scheduled.isEmpty)
        let next = fake.controller()
        next.launch()
        fake.fireScheduled()
        #expect(fake.runs == [.osUpdate, .osUpdate])
        #expect(next.lastResult?.outcome == .failed(.sawBanner))
        #expect(next.warning != nil)
        next.opportunity()
        fake.controller().launch()
        #expect(fake.scheduled.isEmpty)
    }

    @Test func automaticRetry_waitsForAWakeNotASettingsChange() {
        let fake = Fake()
        fake.outcome = .failed(.sawBanner)
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        #expect(c.lastResult?.outcome == .inconclusive(.bannerMissed))
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
        c.opportunity(fresh: true)
        #expect(fake.scheduled.count == 1)
    }

    @Test func manualMiss_failsAtOnce() {
        let fake = Fake()
        fake.outcome = .failed(.sawBanner)
        let c = fake.controller()
        c.runNow()
        #expect(c.lastResult?.outcome == .failed(.sawBanner))
    }

    @Test func aNewUpdate_resetsTheRetry() {
        let fake = Fake()
        fake.outcome = .failed(.sawBanner)
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        let store = SelfCheckStore(defaults: fake.defaults)
        #expect(store.missRetried)
        store.noteLaunch(on: OSRelease(version: "26.8", build: "25J1"))
        #expect(!store.missRetried && !store.rearmed && store.pending)
    }

    @Test func manualRunDuringTheLaunchDelay_replacesTheAutomaticOne() {
        let fake = Fake()
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.count == 1)
        c.runNow()
        fake.fireScheduled()
        #expect(fake.runs == [.manual])
        #expect(!SelfCheckStore(defaults: fake.defaults).pending)
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
    }

    @Test func failedManualRun_keepsTheAutomaticCheckDue() {
        let fake = Fake()
        fake.outcome = .failed(.applied)
        let c = fake.afterUpdate()
        c.launch()
        c.runNow()
        fake.fireScheduled()
        #expect(fake.runs == [.manual, .osUpdate])
    }

    @Test func discardedAutomaticRun_isArmedAgainOnlyOnce() {
        let fake = Fake()
        fake.outcome = .failed(.applied)
        fake.duringRun = { fake.snoozed = true }
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        #expect(c.lastResult == nil)
        #expect(SelfCheckStore(defaults: fake.defaults).pending)
        fake.snoozed = false
        c.opportunity()
        fake.fireScheduled()
        #expect(fake.runs == [.osUpdate, .osUpdate])
        fake.snoozed = false
        c.opportunity()
        #expect(fake.scheduled.isEmpty)
        #expect(!SelfCheckStore(defaults: fake.defaults).pending)
    }

    @Test func screenSharingDuringTheAutomaticRun_armsItAgain() {
        let fake = Fake()
        fake.outcome = .inconclusive(.screenSharing)
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        #expect(c.lastResult?.outcome == .inconclusive(.screenSharing))
        fake.outcome = .passed
        c.opportunity()
        fake.fireScheduled()
        #expect(fake.runs == [.osUpdate, .osUpdate])
        #expect(c.lastResult?.outcome == .passed)
    }

    @Test func screenSharing_blocksTheAutomaticCheck() {
        let fake = Fake()
        fake.paused = true
        let c = fake.afterUpdate()
        c.launch()
        #expect(fake.scheduled.isEmpty)
        #expect(c.runNow() == .screenSharing)
        fake.paused = false
        c.opportunity()
        #expect(fake.scheduled.count == 1)
    }

    @Test func failure_showsAWarning_andIsStored() {
        let fake = Fake()
        fake.outcome = .failed(.applied)
        let c = fake.afterUpdate()
        c.launch()
        fake.fireScheduled()
        #expect(c.warning?.outcome == .failed(.applied))
        #expect(SelfCheckStore(defaults: fake.defaults).lastResult?.outcome == .failed(.applied))
        fake.outcome = .passed
        c.runNow()
        #expect(c.warning == nil)
    }
}
