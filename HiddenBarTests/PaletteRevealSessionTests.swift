//
//  PaletteRevealSessionTests.swift
//  HiddenBarTests
//
//  Copyright © 2026 Console Labs. All rights reserved.
//

import XCTest

/// Contract: Return allows one app, presses its icon, and puts the restriction
/// back once its menu or panel is gone; a bar the user changed meanwhile, an
/// icon that is missing or will not press, and an engine that cannot lift
/// one app all end cleanly.
/// Serves: PaletteRevealSession.
/// Mock boundary: the engine, the Accessibility press and the window list are
/// closures; time is a manual clock.
final class PaletteRevealSessionTests: XCTestCase {

    private final class ManualTime {
        private(set) var now: TimeInterval = 0
        private var pending: [(due: TimeInterval, step: () -> Void)] = []

        func after(_ delay: TimeInterval, _ step: @escaping () -> Void) {
            pending.append((now + delay, step))
        }

        func advance(to time: TimeInterval) {
            while let next = pending.enumerated().filter({ $0.element.due <= time }).min(by: { $0.element.due < $1.element.due }) {
                pending.remove(at: next.offset)
                now = max(now, next.element.due)
                next.element.step()
            }
            now = time
        }
    }

    private var time: ManualTime!
    // What the session asked of the world, in order.
    private var log: [String] = []
    private var lift = PaletteLift.lifted
    private var allowCompletions: [(PaletteLift) -> Void] = []
    private var holdsAllow = false
    private var pressOutcomes: [PalettePressOutcome] = []
    private var menuOpen = false
    private var appActive = false
    private var results: [PaletteOpenResult] = []

    override func setUp() {
        super.setUp()
        time = ManualTime()
        log = []
        lift = .lifted
        allowCompletions = []
        holdsAllow = false
        pressOutcomes = [.pressed]
        menuOpen = false
        appActive = false
        results = []
    }

    private func makeSession() -> PaletteRevealSession {
        return PaletteRevealSession(
            now: { [unowned self] in time.now },
            after: { [unowned self] in time.after($0, $1) },
            allow: { [unowned self] bundle, done in
                log.append("allow \(bundle)")
                if holdsAllow { allowCompletions.append(done) } else { done(lift) }
            },
            press: { [unowned self] bundle, done in
                log.append("press \(bundle)")
                done(pressOutcomes.count > 1 ? pressOutcomes.removeFirst() : pressOutcomes[0])
            },
            menuIsOpen: { [unowned self] _ in menuOpen },
            appIsActive: { [unowned self] _ in appActive },
            restore: { [unowned self] in log.append("restore") })
    }

    private func open(_ session: PaletteRevealSession, _ bundle: String = "com.paste") {
        session.open(bundle: bundle) { [unowned self] in results.append($0) }
    }

    // MARK: the menu path

    // Given a hidden app
    // When Return opens it and its menu comes and goes
    // Then the app is allowed, its icon pressed, and the restriction put back only after the menu closed
    func test_allowPressWatchRestore() {
        let session = makeSession()
        open(session)
        XCTAssertEqual(log, ["allow com.paste"], "the icon is looked up after the lift has settled")
        XCTAssertTrue(session.isActive)

        time.advance(to: 0.06)
        XCTAssertEqual(log, ["allow com.paste", "press com.paste"])
        XCTAssertEqual(results, [.opened], "the palette can close as soon as the icon is pressed")

        menuOpen = true
        time.advance(to: 3)
        XCTAssertEqual(log.last, "press com.paste", "nothing is restored while the menu is up")
        XCTAssertTrue(session.isActive)

        menuOpen = false
        time.advance(to: 3.2)
        XCTAssertEqual(log, ["allow com.paste", "press com.paste", "restore"])
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.lastEndReason, "menuClosed")
        XCTAssertEqual(results, [.opened], "reported once")
    }

    // Given an app that is shown already (the bar is expanded)
    // When Return opens it
    // Then it is pressed at once and nothing is restored afterwards
    func test_alreadyShown_pressesAtOnceAndRestoresNothing() {
        lift = .alreadyShown
        let session = makeSession()
        open(session)
        XCTAssertEqual(log, ["allow com.paste", "press com.paste"])
        menuOpen = true
        time.advance(to: 1)
        menuOpen = false
        time.advance(to: 2)
        XCTAssertEqual(log, ["allow com.paste", "press com.paste"])
        XCTAssertFalse(session.isActive)
    }

    // Given the user clicked the arrow while the menu was open
    // When the menu closes
    // Then the bar stays as the user left it: no restore
    func test_userChangedBar_keepsTheBarAsLeft() {
        let session = makeSession()
        open(session)
        time.advance(to: 0.06)
        menuOpen = true
        time.advance(to: 1)
        session.userChangedBar()
        menuOpen = false
        time.advance(to: 2)
        XCTAssertFalse(log.contains("restore"))
        XCTAssertFalse(session.isActive)
    }

    // Given a menu left open past the cap
    // When the cap passes
    // Then the app is hidden again like after a normal close, so it does not stay in a collapsed bar for ever
    func test_menuCap_putsTheRestrictionBack() {
        let session = makeSession()
        open(session)
        time.advance(to: 0.06)
        menuOpen = true
        time.advance(to: 700)
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.lastEndReason, "menuCap")
        XCTAssertEqual(log, ["allow com.paste", "press com.paste", "restore"])
    }

    // Given the user changed the bar while a menu was open past the cap
    // When the cap passes
    // Then the bar stays as they left it
    func test_menuCap_keepsABarTheUserChanged() {
        let session = makeSession()
        open(session)
        time.advance(to: 0.06)
        menuOpen = true
        time.advance(to: 1)
        session.userChangedBar()
        time.advance(to: 700)
        XCTAssertEqual(session.lastEndReason, "menuCap")
        XCTAssertFalse(log.contains("restore"))
    }

    // MARK: apps that open a panel

    // Given an app that opens a panel, not a menu (Dropbox)
    // When the panel takes focus and later loses it
    // Then the restriction comes back at that point
    func test_panelApp_restoresWhenItLosesFocus() {
        let session = makeSession()
        open(session)
        time.advance(to: 0.06)
        appActive = true
        time.advance(to: 5)
        XCTAssertTrue(session.isActive, "the panel still has focus")
        appActive = false
        time.advance(to: 5.3)
        XCTAssertEqual(log.last, "restore")
        XCTAssertEqual(session.lastEndReason, "panelClosed")
    }

    // Given a panel that keeps focus for ever
    // When 15 seconds pass
    // Then the session ends and puts the restriction back
    func test_panelCap_putsTheRestrictionBackAfter15Seconds() {
        let session = makeSession()
        open(session)
        time.advance(to: 0.06)
        appActive = true
        time.advance(to: 14)
        XCTAssertTrue(session.isActive)
        time.advance(to: 16.2)
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.lastEndReason, "panelCap")
        XCTAssertEqual(log, ["allow com.paste", "press com.paste", "restore"])
    }

    // Given a press that opened neither a menu nor a panel
    // When the grace period passes
    // Then the restriction comes back
    func test_nothingShown_restores() {
        let session = makeSession()
        open(session)
        time.advance(to: 4)
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(session.lastEndReason, "nothingShown")
        XCTAssertEqual(log.last, "restore")
    }

    // MARK: failures

    // Given an app whose icon is not in the bar yet
    // When the icon appears within the timeout
    // Then the press is retried and succeeds
    func test_missingIcon_isRetriedUntilItAppears() {
        pressOutcomes = [.noItem, .noItem, .pressed]
        let session = makeSession()
        open(session)
        time.advance(to: 1)
        XCTAssertEqual(log.filter { $0 == "press com.paste" }.count, 3)
        XCTAssertEqual(results, [.opened])
        _ = session
    }

    // Given an app whose icon never appears
    // When the item timeout passes
    // Then the open fails with noItem and the restriction is back
    func test_noItem_failsAndRestores() {
        pressOutcomes = [.noItem]
        let session = makeSession()
        open(session)
        time.advance(to: 3)
        XCTAssertEqual(results, [.noItem])
        XCTAssertEqual(log.last, "restore")
        XCTAssertFalse(session.isActive)
    }

    // Given an icon that takes no Accessibility press
    // When Return opens it
    // Then the open fails with noPress, once, and the restriction is back
    func test_noPress_failsAndRestores() {
        pressOutcomes = [.noPress]
        let session = makeSession()
        open(session)
        time.advance(to: 1)
        XCTAssertEqual(results, [.noPress])
        XCTAssertEqual(log, ["allow com.paste", "press com.paste", "restore"])
        XCTAssertFalse(session.isActive)
    }

    // Given an engine that cannot lift one app
    // When Return opens it
    // Then it fails at once, presses nothing and restores nothing
    func test_unavailableEngine_failsWithoutPressing() {
        lift = .unavailable
        let session = makeSession()
        open(session)
        XCTAssertEqual(results, [.unavailable])
        XCTAssertEqual(log, ["allow com.paste"])
        XCTAssertFalse(session.isActive)
    }

    // Given an engine that keeps the app hidden for presentation mode
    // When Return opens it
    // Then the session ends as sensitive, presses nothing and restores nothing
    func test_sensitiveApp_endsWithoutPressing() {
        lift = .sensitive
        let session = makeSession()
        open(session)
        XCTAssertEqual(results, [.sensitive])
        XCTAssertEqual(log, ["allow com.paste"])
        XCTAssertFalse(session.isActive)
    }

    // Given an engine that never answers the allow
    // When the lift cap passes
    // Then the session gives up, so auto-collapse is not held back for ever
    func test_allowThatNeverAnswers_timesOut() {
        holdsAllow = true
        let session = makeSession()
        open(session)
        XCTAssertTrue(session.isActive)
        time.advance(to: 6)
        XCTAssertFalse(session.isActive)
        XCTAssertEqual(results, [.unavailable])
        allowCompletions.forEach { $0(.lifted) }
        XCTAssertEqual(log, ["allow com.paste", "restore"], "a late lift is put back, nothing is pressed")
    }

    // MARK: overlapping opens

    // Given an open still watching its menu
    // When a second app is opened
    // Then the first is put back before the second is allowed
    func test_aSecondOpen_restoresTheFirst() {
        let session = makeSession()
        open(session, "com.one")
        time.advance(to: 0.06)
        menuOpen = true
        time.advance(to: 0.5)
        open(session, "com.two")
        XCTAssertEqual(log, ["allow com.one", "press com.one", "restore", "allow com.two"])
        time.advance(to: 1.5)
        XCTAssertEqual(log.last, "press com.two")
    }
}

final class OverflowRevealMachineTests: XCTestCase {
    private let first = OverflowRevealMachine.Item(owner: "app", identity: "first")
    private let second = OverflowRevealMachine.Item(owner: "app", identity: "second")

    func testSelectedItemIsPressedAndLeaseReleasedAfterPresentation() {
        var machine = OverflowRevealMachine()
        XCTAssertEqual(machine.open(second), [.reveal(id: 1, item: second, revision: 0)])
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true),
                       [.press(id: 1, item: second)])
        XCTAssertEqual(machine.pressFinished(id: 1, accepted: true), [.completed(id: 1, outcome: .accepted)])
        XCTAssertEqual(machine.presentationEnded(id: 1), [.release(id: 1, revision: 0), .ended(id: 1)])
        XCTAssertEqual(machine.phase, .idle)
    }

    func testUserChangeInvalidatesRestorationAndCancelsPendingPress() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        _ = machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true)
        XCTAssertEqual(machine.userChangedVisibility(), [.release(id: 1, revision: 0), .completed(id: 1, outcome: .cancelled), .ended(id: 1)])
        XCTAssertEqual(machine.revision, 1)
        XCTAssertEqual(machine.pressFinished(id: 1, accepted: true), [])
    }

    func testTimeoutAndLateRevealUseOldLeaseAndCannotEndNewSession() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        XCTAssertEqual(machine.timeout(id: 1, phase: .revealing), [.completed(id: 1, outcome: .timedOut), .ended(id: 1)])
        _ = machine.userChangedVisibility()
        XCTAssertEqual(machine.open(second), [.reveal(id: 2, item: second, revision: 1)])
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true),
                       [.release(id: 1, revision: 0)])
        XCTAssertEqual(machine.timeout(id: 1, phase: .revealing), [])
        XCTAssertEqual(machine.phase, .revealing)
    }

    func testUnavailableAfterChangedRevealReleasesAndReportsFailure() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: false),
                       [.release(id: 1, revision: 0), .completed(id: 1, outcome: .unavailable), .ended(id: 1)])
    }

    func testReplacingAnActiveSessionReleasesPriorLease() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        _ = machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true)
        XCTAssertEqual(machine.open(second), [.release(id: 1, revision: 0), .completed(id: 1, outcome: .cancelled), .ended(id: 1),
                                              .reveal(id: 2, item: second, revision: 0)])
    }

    func testUserChangeWhileRevealPendingPreventsLatePress() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        XCTAssertEqual(machine.userChangedVisibility(), [.completed(id: 1, outcome: .cancelled), .ended(id: 1)])
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true),
                       [.release(id: 1, revision: 0)])
        XCTAssertEqual(machine.phase, .idle)
    }

    func testAlreadyVisibleItemRequiresNoRestoration() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        _ = machine.revealFinished(id: 1, requestedRevision: 0, changed: false, available: true)
        XCTAssertEqual(machine.pressFinished(id: 1, accepted: false), [.completed(id: 1, outcome: .unavailable), .ended(id: 1)])
    }


    func testOldPhaseDeadlineCannotCloseAnOpenPresentation() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        _ = machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true)
        _ = machine.pressFinished(id: 1, accepted: true)
        XCTAssertEqual(machine.timeout(id: 1, phase: .revealing), [])
        XCTAssertEqual(machine.timeout(id: 1, phase: .pressing), [])
        XCTAssertEqual(machine.phase, .watching)
        XCTAssertEqual(machine.presentationEnded(id: 1), [.release(id: 1, revision: 0), .ended(id: 1)])
    }

    func testWrongRevisionAndDuplicateRevealCallbackAreIgnored() {
        var machine = OverflowRevealMachine()
        _ = machine.open(first)
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 1, changed: true, available: true), [])
        XCTAssertEqual(machine.phase, .revealing)
        _ = machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true)
        XCTAssertEqual(machine.revealFinished(id: 1, requestedRevision: 0, changed: true, available: true), [])
        XCTAssertEqual(machine.cancel(), [.release(id: 1, revision: 0), .completed(id: 1, outcome: .cancelled), .ended(id: 1)])
    }

}

final class OverflowRevealCoordinatorTests: XCTestCase {
    func testAcceptedPressHoldsLeaseUntilPresentationCloses() {
        var scheduled: (() -> Void)?
        var pressDone: ((Bool) -> Void)?
        var closed: (() -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        let subject = OverflowRevealCoordinator(settleDelay: 0.1, acquire: { 7 }, release: { released.append($0) },
            after: { _, block in scheduled = block }, press: { pressDone = $0 }, watch: { closed = $0 })
        subject.open { results.append($0) }
        scheduled?()
        pressDone?(true)
        XCTAssertEqual(results, [.accepted])
        XCTAssertTrue(released.isEmpty)
        XCTAssertTrue(subject.isActive)
        closed?()
        XCTAssertEqual(released, [7])
        XCTAssertFalse(subject.isActive)
        closed?()
        XCTAssertEqual(released, [7])
    }

    func testCancellationDuringPressWaitsForItsResultAndPresentation() {
        var scheduled: (() -> Void)?
        var pressDone: ((Bool) -> Void)?
        var closed: (() -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        let subject = OverflowRevealCoordinator(settleDelay: 0, acquire: { 1 }, release: { released.append($0) },
            after: { _, block in scheduled = block }, press: { pressDone = $0 }, watch: { closed = $0 })
        subject.open { results.append($0) }
        scheduled?()
        subject.cancel()
        XCTAssertEqual(results, [.cancelled])
        XCTAssertTrue(released.isEmpty)
        subject.open { results.append($0) }
        XCTAssertEqual(results, [.cancelled, .unavailable])
        pressDone?(true)
        XCTAssertTrue(released.isEmpty)
        closed?()
        XCTAssertEqual(released, [1])
        XCTAssertFalse(subject.isActive)
    }

    func testCancellationBeforePressRestoresAndInvalidatesTimer() {
        var scheduled: (() -> Void)?
        var presses = 0
        var released: [UInt64] = []
        let subject = OverflowRevealCoordinator(settleDelay: 1, acquire: { 3 }, release: { released.append($0) },
            after: { _, block in scheduled = block }, press: { _ in presses += 1 }, watch: { _ in XCTFail("no press") })
        subject.open { _ in }
        subject.cancel()
        scheduled?()
        XCTAssertEqual(presses, 0)
        XCTAssertEqual(released, [3])
    }

    func testRejectedPressRestoresOnceAndIgnoresDuplicateCallback() {
        var scheduled: (() -> Void)?
        var pressDone: ((Bool) -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        let subject = OverflowRevealCoordinator(settleDelay: 0, acquire: { 4 }, release: { released.append($0) },
            after: { _, block in scheduled = block }, press: { pressDone = $0 }, watch: { _ in XCTFail("rejected") })
        subject.open { results.append($0) }
        scheduled?()
        pressDone?(false)
        pressDone?(true)
        XCTAssertEqual(results, [.unavailable])
        XCTAssertEqual(released, [4])
    }

    func testStaleDeadlineCannotCancelNewOpenAndTimeoutWaitsForPress() {
        var scheduled: (() -> Void)?
        var pressDone: ((Bool) -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        let subject = OverflowRevealCoordinator(settleDelay: 0, acquire: { 5 }, release: { released.append($0) },
            after: { _, block in scheduled = block }, press: { pressDone = $0 }, watch: { _ in XCTFail("rejected") })
        subject.open { results.append($0) }
        let old = subject.deadlineToken!
        subject.cancel()
        subject.open { results.append($0) }
        subject.timeout(token: old)
        scheduled?()
        subject.timeout(token: subject.deadlineToken!)
        XCTAssertEqual(results, [.cancelled, .timedOut])
        XCTAssertEqual(released, [5])
        XCTAssertTrue(subject.isActive)
        pressDone?(false)
        XCTAssertEqual(released, [5, 5])
        XCTAssertFalse(subject.isActive)
    }

    func testHardLimitRestoresWhenPressNeverReturnsAndIgnoresLateAnswer() {
        var steps: [TimeInterval: () -> Void] = [:]
        var pressDone: ((Bool) -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        var limits = 0
        let subject = OverflowRevealCoordinator(settleDelay: 1, hardLimit: 10, hardLimitReached: { _ in limits += 1 },
            acquire: { 8 }, release: { released.append($0) }, after: { steps[$0] = $1 },
            press: { pressDone = $0 }, watch: { _ in XCTFail("late answer") })
        subject.open { results.append($0) }
        steps[1]?()
        steps[10]?()
        XCTAssertEqual(results, [.timedOut])
        XCTAssertEqual(released, [8])
        XCTAssertEqual(limits, 1)
        pressDone?(true)
        XCTAssertEqual(released, [8])
        XCTAssertFalse(subject.isActive)
    }

    func testHardLimitRestoresWhenPresentationNeverCloses() {
        var steps: [TimeInterval: () -> Void] = [:]
        var closed: (() -> Void)?
        var released: [UInt64] = []
        var results: [OverflowRevealCoordinator.Result] = []
        let subject = OverflowRevealCoordinator(settleDelay: 1, hardLimit: 10,
            acquire: { 9 }, release: { released.append($0) }, after: { steps[$0] = $1 },
            press: { $0(true) }, watch: { closed = $0 })
        subject.open { results.append($0) }
        steps[1]?()
        XCTAssertEqual(results, [.accepted])
        steps[10]?()
        XCTAssertEqual(released, [9])
        closed?()
        XCTAssertEqual(released, [9])
        XCTAssertEqual(results, [.accepted])
    }

    func testOldHardLimitCannotEndANewerSession() {
        var hardLimits: [() -> Void] = []
        var settle: (() -> Void)?
        var released: [UInt64] = []
        let subject = OverflowRevealCoordinator(settleDelay: 1, hardLimit: 10,
            acquire: { 2 }, release: { released.append($0) },
            after: { delay, step in if delay == 10 { hardLimits.append(step) } else { settle = step } },
            press: { _ in }, watch: { _ in })
        subject.open { _ in }
        subject.cancel()
        subject.open { _ in }
        hardLimits[0]()
        XCTAssertTrue(subject.isActive)
        XCTAssertEqual(released, [2])
        settle?()
        hardLimits[1]()
        XCTAssertFalse(subject.isActive)
        XCTAssertEqual(released, [2, 2])
    }

    func testTimeoutCompletionCanOpenANewSessionWithoutLosingItsLease() {
        var hardLimits: [() -> Void] = []
        var released: [UInt64] = []
        var nextLease: UInt64 = 0
        var subject: OverflowRevealCoordinator!
        subject = OverflowRevealCoordinator(settleDelay: 1, hardLimit: 10,
            acquire: { nextLease += 1; return nextLease }, release: { released.append($0) },
            after: { delay, step in if delay == 10 { hardLimits.append(step) } },
            press: { _ in }, watch: { _ in })
        subject.open { result in
            if result == .timedOut { subject.open { _ in } }
        }
        hardLimits[0]()
        XCTAssertEqual(released, [1])
        XCTAssertTrue(subject.isActive)
        hardLimits[1]()
        XCTAssertEqual(released, [1, 2])
        XCTAssertFalse(subject.isActive)
    }

    func testReentrantOpenDuringAcquireIsRejected() {
        var subject: OverflowRevealCoordinator!
        var attempts = 0
        var inner: [OverflowRevealCoordinator.Result] = []
        subject = OverflowRevealCoordinator(settleDelay: 1,
            acquire: {
                attempts += 1
                subject.open { inner.append($0) }
                return 1
            }, release: { _ in }, after: { _, _ in }, press: { _ in }, watch: { _ in })
        subject.open { _ in }
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(inner, [.unavailable])
        subject.cancel()
    }
}
