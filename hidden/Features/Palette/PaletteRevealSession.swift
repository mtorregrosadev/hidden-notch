//
//  PaletteRevealSession.swift
//  Hidden Bar
//
//  Copyright © 2026 Console Labs. All rights reserved.
//

import Foundation

/// How a palette open ended, as the palette needs to tell the user.
enum PaletteOpenResult: Equatable {
    /// The icon was pressed; its own menu or panel is up.
    case opened
    /// The app's icon was not in the menu bar after it was allowed.
    case noItem
    /// The icon is there but does not take an Accessibility press.
    case noPress
    /// The engine cannot lift the restriction for one app.
    case unavailable
    /// Presentation mode keeps this app hidden on purpose.
    case sensitive
}

/// What the engine did when asked to allow one app.
enum PaletteLift: Equatable {
    /// The restriction was changed and must be put back.
    case lifted
    /// The app is shown already (the bar is expanded, or nothing is hidden).
    case alreadyShown
    case unavailable
    /// The app is on the presentation mode's sensitive list while it is on.
    case sensitive
}

enum PalettePressOutcome: Equatable {
    case pressed
    /// No icon of the app is in the menu bar yet.
    case noItem
    case noPress
}

/// Opens one hidden app's own menu: allow that app, press its icon, watch until
/// its menu or panel is gone, then put the restriction back. The clock session
/// (NotificationCenterSession) does the same for the clock. A bar the user
/// expanded or collapsed meanwhile stays as they left it. Main queue; every
/// system read is a closure, so tests run it with fake time.
final class PaletteRevealSession {
    struct Timing: Equatable {
        /// How often an open menu is checked.
        var pollInterval: TimeInterval = 0.1
        /// macOS applies a lifted restriction a moment after it is asked; the
        /// icon is looked up after this pause.
        var liftSettle: TimeInterval = 0.05
        /// How long to look for the icon once it is allowed.
        var itemTimeout: TimeInterval = 1
        /// An app that opens a panel, not a menu, gives no menu; after this wait
        /// the session follows the app's focus instead.
        var menuAppearTimeout: TimeInterval = 0.8
        /// How long a panel that never took focus is waited for.
        var panelGrace: TimeInterval = 2
        /// A panel's longest stay.
        var panelCap: TimeInterval = 15
        /// A menu's longest stay.
        var menuCap: TimeInterval = 600
        /// The engine must answer an allow within this.
        var liftCap: TimeInterval = 5
    }

    private enum Phase {
        case idle, lifting, pressing, watching
    }

    private let timing: Timing
    private let now: () -> TimeInterval
    private let after: (TimeInterval, @escaping () -> Void) -> Void
    private let allow: (String, @escaping (PaletteLift) -> Void) -> Void
    private let press: (String, @escaping (PalettePressOutcome) -> Void) -> Void
    private let menuIsOpen: (String) -> Bool
    private let appIsActive: (String) -> Bool
    private let restore: () -> Void

    private var phase = Phase.idle
    private var session = 0
    private var bundle = ""
    private var startedAt: TimeInterval = 0
    private var liftedAt: TimeInterval = 0
    private var pressedAt: TimeInterval = 0
    // Hidden Bar changed the restriction for this open, and the user has not
    // expanded or collapsed the bar since.
    private(set) var liftedRestriction = false
    private var menuSeen = false
    private var activeSeen = false
    private var completion: ((PaletteOpenResult) -> Void)?
    /// Why the last open ended, for the debug state and tests.
    private(set) var lastEndReason: String?

    init(timing: Timing = Timing(),
         now: @escaping () -> TimeInterval,
         after: @escaping (TimeInterval, @escaping () -> Void) -> Void,
         allow: @escaping (String, @escaping (PaletteLift) -> Void) -> Void,
         press: @escaping (String, @escaping (PalettePressOutcome) -> Void) -> Void,
         menuIsOpen: @escaping (String) -> Bool,
         appIsActive: @escaping (String) -> Bool,
         restore: @escaping () -> Void) {
        self.timing = timing
        self.now = now
        self.after = after
        self.allow = allow
        self.press = press
        self.menuIsOpen = menuIsOpen
        self.appIsActive = appIsActive
        self.restore = restore
    }

    /// From the Return key until the app's menu or panel closed. Auto-collapse waits meanwhile.
    var isActive: Bool {
        return phase != .idle
    }

    /// `completion` runs once: `.opened` as soon as the icon is pressed, or the
    /// reason nothing opened.
    func open(bundle newBundle: String, completion newCompletion: @escaping (PaletteOpenResult) -> Void) {
        if isActive {
            end(.unavailable, "superseded")
        }
        session += 1
        let id = session
        bundle = newBundle
        completion = newCompletion
        startedAt = now()
        liftedRestriction = false
        menuSeen = false
        activeSeen = false
        phase = .lifting
        after(timing.liftCap) { [weak self] in
            guard let self = self, id == self.session, self.phase == .lifting else { return }
            self.end(.unavailable, "liftTimeout")
        }
        allow(newBundle) { [weak self] lift in
            guard let self = self else { return }
            guard id == self.session, self.phase == .lifting else {
                // The session gave up (lift cap) or was superseded before the engine
                // answered, but the engine still recorded the app as allowed and
                // nobody else will end it. A live session that lifted its own app
                // is left alone.
                if lift == .lifted, !(self.isActive && self.liftedRestriction) { self.restore() }
                return
            }
            switch lift {
            case .unavailable:
                self.end(.unavailable, "unavailable")
            case .sensitive:
                self.end(.sensitive, "sensitive")
            case .lifted:
                self.liftedRestriction = true
                self.phase = .pressing
                self.liftedAt = self.now()
                self.after(self.timing.liftSettle) { [weak self] in self?.pressIcon(id) }
            case .alreadyShown:
                self.phase = .pressing
                self.liftedAt = self.now()
                self.pressIcon(id)
            }
        }
    }

    /// The user expanded or collapsed the bar: it stays as they left it.
    func userChangedBar() {
        liftedRestriction = false
    }

    private func pressIcon(_ id: Int) {
        guard id == session, phase == .pressing else { return }
        press(bundle) { [weak self] outcome in
            guard let self = self, id == self.session, self.phase == .pressing else { return }
            switch outcome {
            case .pressed:
                self.phase = .watching
                self.pressedAt = self.now()
                self.finishCompletion(.opened)
                self.poll(id)
            case .noItem:
                guard self.now() - self.liftedAt < self.timing.itemTimeout else { return self.end(.noItem, "noItem") }
                self.after(self.timing.pollInterval) { [weak self] in self?.pressIcon(id) }
            case .noPress:
                self.end(.noPress, "noPress")
            }
        }
    }

    private func poll(_ id: Int) {
        guard id == session, phase == .watching else { return }
        let elapsed = now() - pressedAt
        if menuIsOpen(bundle) {
            menuSeen = true
        } else if menuSeen {
            return end(.opened, "menuClosed")
        }
        if menuSeen {
            if elapsed >= timing.menuCap { return end(.opened, "menuCap") }
        } else if elapsed >= timing.menuAppearTimeout {
            // A panel, not a menu: it lasts while the app keeps focus.
            if appIsActive(bundle) {
                activeSeen = true
            } else if activeSeen {
                return end(.opened, "panelClosed")
            } else if elapsed >= timing.menuAppearTimeout + timing.panelGrace {
                return end(.opened, "nothingShown")
            }
            if elapsed >= timing.panelCap { return end(.opened, "panelCap") }
        }
        after(timing.pollInterval) { [weak self] in self?.poll(id) }
    }

    private func finishCompletion(_ result: PaletteOpenResult) {
        let done = completion
        completion = nil
        done?(result)
    }

    /// Every ending, the caps included, goes through here: the one app is hidden again
    /// when Hidden Bar lifted it and the user has not changed the bar since.
    private func end(_ result: PaletteOpenResult, _ reason: String) {
        let restores = liftedRestriction
        lastEndReason = reason
        phase = .idle
        liftedRestriction = false
        if restores {
            restore()
        }
        finishCompletion(result)
    }

    #if DEBUG
    var debugState: [String: Any] {
        return ["active": isActive, "bundle": bundle, "liftedRestriction": liftedRestriction,
                "menuSeen": menuSeen, "activeSeen": activeSeen, "lastEndReason": lastEndReason ?? "none"]
    }
    #endif
}

/// Pure coordination for a future per-item overflow reveal. The host owns the
/// actual reveal lease. The host must atomically validate its lease ID and
/// visibility revision before applying a reveal or release, make releases
/// idempotent, and call revealFinished at most once per reveal request. The
/// host must synchronize user visibility changes with the revision. No UI or
/// engine uses this yet.
struct OverflowRevealMachine {
    struct Item: Equatable {
        let owner: String
        /// An opaque identity that the host must resolve again after revealing.
        let identity: String
    }

    enum Phase: Equatable { case idle, revealing, pressing, watching }
    enum Outcome: Equatable { case accepted, unavailable, cancelled, timedOut }
    enum Effect: Equatable {
        case reveal(id: Int, item: Item, revision: Int)
        case press(id: Int, item: Item)
        case release(id: Int, revision: Int)
        case completed(id: Int, outcome: Outcome)
        case ended(id: Int)
    }

    private(set) var phase: Phase = .idle
    private(set) var revision = 0
    private var nextID = 0
    private var activeID: Int?
    private var item: Item?
    private var revealRevision: Int?
    private var leaseRevision: Int?

    mutating func open(_ item: Item) -> [Effect] {
        var effects = finish(.cancelled)
        nextID += 1
        let id = nextID
        activeID = id
        self.item = item
        revealRevision = revision
        phase = .revealing
        effects.append(.reveal(id: id, item: item, revision: revision))
        return effects
    }

    /// The user remains in charge even if an earlier reveal finishes later.
    mutating func userChangedVisibility() -> [Effect] {
        revision += 1
        return finish(.cancelled)
    }

    /// `changed` means a temporary reveal was acquired, not merely requested.
    /// Late releases must be idempotent and compare revision at the host.
    mutating func revealFinished(id: Int, requestedRevision: Int, changed: Bool, available: Bool) -> [Effect] {
        guard activeID == id else {
            return changed ? [.release(id: id, revision: requestedRevision)] : []
        }
        // A duplicate callback must never release the currently held lease.
        guard phase == .revealing, revealRevision == requestedRevision else { return [] }
        guard available else {
            if changed { leaseRevision = requestedRevision }
            return finish(.unavailable)
        }
        if changed { leaseRevision = requestedRevision }
        guard let item else { return finish(.unavailable) }
        phase = .pressing
        return [.press(id: id, item: item)]
    }

    /// Acceptance means the action was sent; the host must separately observe
    /// when the actual menu or popover has closed before calling presentationEnded.
    mutating func pressFinished(id: Int, accepted: Bool) -> [Effect] {
        guard activeID == id, phase == .pressing else { return [] }
        guard accepted else { return finish(.unavailable) }
        phase = .watching
        return [.completed(id: id, outcome: .accepted)]
    }

    mutating func presentationEnded(id: Int) -> [Effect] {
        guard activeID == id, phase == .watching else { return [] }
        return finish(nil)
    }

    /// Timers must name their phase as well as their session; a reveal deadline
    /// cannot terminate the later press or presentation watch. A host must also
    /// invalidate or guard an in-flight press before restoring after timeout.
    mutating func timeout(id: Int, phase expectedPhase: Phase) -> [Effect] {
        guard activeID == id, phase == expectedPhase, phase != .idle else { return [] }
        return finish(.timedOut)
    }

    mutating func cancel() -> [Effect] { finish(.cancelled) }

    private mutating func finish(_ outcome: Outcome?) -> [Effect] {
        guard let id = activeID else { return [] }
        var effects: [Effect] = []
        if let leaseRevision { effects.append(.release(id: id, revision: leaseRevision)) }
        // Acceptance was already reported when entering watching.
        if phase != .watching, let outcome { effects.append(.completed(id: id, outcome: outcome)) }
        effects.append(.ended(id: id))
        activeID = nil
        item = nil
        revealRevision = nil
        leaseRevision = nil
        phase = .idle
        return effects
    }
}

/// Coordinates one temporary reveal. The host serializes every call and every
/// callback on the main queue, and performs AX work away from that queue.
/// A pending AX action cannot be retracted; cancellation waits for its result
/// before restoring. If it is accepted, the host must observe presentation
/// closure even after cancellation or timeout. A timeout reports failure but
/// does not force restoration while an action can still open a menu. A hard
/// limit eventually restores the lease; an AX call already dispatched may
/// still act afterward and cannot be cancelled by this coordinator.
/// The host must retain this coordinator until it becomes idle and ensure
/// callbacks eventually arrive. It is not safe to drop it while a lease exists.
final class OverflowRevealCoordinator {
    enum Result: Equatable { case accepted, unavailable, cancelled, timedOut }
    typealias Lease = UInt64
    typealias Press = (_ completion: @escaping (Bool) -> Void) -> Void

    private enum Phase { case idle, acquiring, settling, pressing, watching }
    private let acquire: () -> Lease?
    private let release: (Lease) -> Void
    private let after: (TimeInterval, @escaping () -> Void) -> Void
    private let press: Press
    private let watch: (@escaping () -> Void) -> Void
    private let settleDelay: TimeInterval
    private let hardLimit: TimeInterval
    private let hardLimitReached: (Lease) -> Void
    private var phase: Phase = .idle
    private var generation = 0
    private var lease: Lease?
    private var cancelled = false
    private var completion: ((Result) -> Void)?

    init(settleDelay: TimeInterval, hardLimit: TimeInterval = 600,
         hardLimitReached: @escaping (Lease) -> Void = { _ in }, acquire: @escaping () -> Lease?, release: @escaping (Lease) -> Void,
         after: @escaping (TimeInterval, @escaping () -> Void) -> Void,
         press: @escaping Press, watch: @escaping (@escaping () -> Void) -> Void) {
        self.settleDelay = settleDelay
        self.hardLimit = hardLimit
        self.hardLimitReached = hardLimitReached
        self.acquire = acquire
        self.release = release
        self.after = after
        self.press = press
        self.watch = watch
    }

    var isActive: Bool {
        precondition(Thread.isMainThread, "Overflow reveal coordination requires the main thread")
        return phase != .idle
    }
    /// Opaque token for associating an external deadline with this open.
    var deadlineToken: Int? { isActive ? generation : nil }

    /// Rejects overlapping requests rather than restoring an in-flight press.
    func open(completion: @escaping (Result) -> Void) {
        precondition(Thread.isMainThread, "Overflow reveal coordination requires the main thread")
        guard phase == .idle else { completion(.unavailable); return }
        generation += 1
        let id = generation
        self.completion = completion
        cancelled = false
        phase = .acquiring
        let acquired = acquire()
        guard generation == id, phase == .acquiring else {
            if let acquired { release(acquired) }
            return
        }
        guard let acquired else { endAndComplete(.unavailable); return }
        lease = acquired
        phase = .settling
        after(hardLimit) { [weak self] in self?.forceEnd(id) }
        after(settleDelay) { [weak self] in self?.startPress(id) }
    }

    func cancel() {
        stop(.cancelled)
    }

    /// A stale deadline cannot end a newer open. This does not force a release
    /// while a press or presentation is in flight.
    func timeout(token: Int) {
        precondition(Thread.isMainThread, "Overflow reveal coordination requires the main thread")
        guard generation == token else { return }
        stop(.timedOut)
    }

    private func stop(_ result: Result) {
        precondition(Thread.isMainThread, "Overflow reveal coordination requires the main thread")
        guard phase != .idle, !cancelled else { return }
        cancelled = true
        if phase == .acquiring || phase == .settling {
            endAndComplete(result)
            return
        }
        finishCompletion(result)
        // A dispatched press must finish; an accepted press must be watched.
    }

    private func startPress(_ id: Int) {
        precondition(Thread.isMainThread, "Overflow reveal coordination requires the main thread")
        guard id == generation, phase == .settling, !cancelled else { return }
        phase = .pressing
        press { [weak self] accepted in
            precondition(Thread.isMainThread, "Overflow reveal callbacks require the main thread")
            guard let self, self.generation == id, self.phase == .pressing else { return }
            guard accepted else {
                self.endAndComplete(self.cancelled ? nil : .unavailable)
                return
            }
            self.phase = .watching
            if !self.cancelled { self.finishCompletion(.accepted) }
            guard self.generation == id, self.phase == .watching else { return }
            self.watch { [weak self] in
                precondition(Thread.isMainThread, "Overflow reveal callbacks require the main thread")
                guard let self, self.generation == id, self.phase == .watching else { return }
                self.end()
            }
        }
    }

    private func finishCompletion(_ result: Result) {
        let callback = completion
        completion = nil
        callback?(result)
    }

    private func forceEnd(_ id: Int) {
        precondition(Thread.isMainThread, "Overflow reveal callbacks require the main thread")
        guard generation == id, phase != .idle, let owned = lease else { return }
        endAndComplete(.timedOut)
        hardLimitReached(owned)
    }

    private func endAndComplete(_ result: Result?) {
        let callback = completion
        completion = nil
        end()
        if let result { callback?(result) }
    }

    private func end() {
        let owned = lease
        lease = nil
        phase = .idle
        cancelled = false
        generation += 1
        if let owned { release(owned) }
    }
}
