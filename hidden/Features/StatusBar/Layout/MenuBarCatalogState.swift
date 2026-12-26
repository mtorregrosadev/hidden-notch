//
//  MenuBarCatalogState.swift
//  Hidden Bar
//
//  Copyright © 2026 Console Labs. All rights reserved.
//

import Foundation

// The AppKit-free part of MenuBarItemCatalog: which apps were seen, when, in
// which section, and which of them are new since the last read.
struct MenuBarCatalogState: Equatable {
    // When each app was first read. Persisted by the catalog.
    private(set) var firstSeen: [String: Date]
    // Whether a catalog was persisted before this one. The first read of the
    // first run records every app it finds without calling any of them new:
    // upgrading must not announce the apps the user already has.
    private(set) var isSeeded: Bool
    private(set) var sections: [String: MenuBarSection] = [:]
    // The owner's name as the Accessibility read gave it, for apps that are not installed.
    private(set) var ownerNames: [String: String] = [:]

    // `firstSeen` nil means nothing was persisted yet.
    init(firstSeen: [String: Date]?) {
        self.firstSeen = firstSeen ?? [:]
        isSeeded = firstSeen != nil
    }

    // macOS's own extras are drawn by Control Center; they are not an app to
    // list, search for or announce.
    static func isCataloged(_ bundle: String) -> Bool {
        return bundle != MenuBarLayoutResolver.systemExtrasBundle
    }

    // Folds in one read taken while nothing was hidden, and returns the bundle
    // ids seen for the first time. `table` is the pinned-sections table: apps in
    // it that this read did not list are recorded too, without being new.
    mutating func apply(read: [String: MenuBarSection], ownerNames names: [String: String] = [:],
                        table: [String: MenuBarSection] = [:], now: Date) -> [String] {
        let listed = read.keys.filter(Self.isCataloged)
        let arrivals = isSeeded ? listed.filter { firstSeen[$0] == nil }.sorted() : []
        for bundle in Set(listed).union(table.keys.filter(Self.isCataloged)) where firstSeen[bundle] == nil {
            firstSeen[bundle] = now
        }
        isSeeded = true
        for (bundle, section) in table where Self.isCataloged(bundle) {
            sections[bundle] = section
        }
        for (bundle, section) in read where Self.isCataloged(bundle) {
            sections[bundle] = section
        }
        for (bundle, name) in names where Self.isCataloged(bundle) {
            ownerNames[bundle] = name
        }
        return arrivals
    }

    // The table changed (Preferences or a debug hook): its sections win for
    // the apps it names.
    mutating func apply(table: [String: MenuBarSection]) {
        for (bundle, section) in table where Self.isCataloged(bundle) && firstSeen[bundle] != nil {
            sections[bundle] = section
        }
    }

    // Every cataloged bundle, in a stable order.
    var bundles: [String] {
        return firstSeen.keys.sorted()
    }
}

/// Ephemeral identity for a single extra, never an AX element. The caller must
/// create a new process token for each observed process lifetime, not just use
/// its reusable PID. An absent identifier is deliberately not guessed from a
/// title, position or ordinal: those can change or belong to another item.
struct OverflowItemIdentity: Hashable {
    let processToken: String
    let identifier: String

    init?(processToken: String, identifier: String?) {
        guard !processToken.isEmpty, let identifier, !identifier.isEmpty else { return nil }
        self.processToken = processToken
        self.identifier = identifier
    }
}

/// Match an old snapshot to a fresh read without retaining AX handles. Input
/// order is the visual order supplied by the inventory. Duplicate identities in
/// either snapshot are ambiguous and cannot be activated. The result indexes
/// only the fresh read, which the caller must use immediately and invalidate on
/// a further inventory or process change.
/// Both snapshots must be complete. An application can reuse an identifier
/// within one process lifetime, so a match alone cannot prove item continuity.
enum OverflowItemMatcher {
    static func match(previous: [OverflowItemIdentity?], current: [OverflowItemIdentity?]) -> [Int?] {
        func counts(_ items: [OverflowItemIdentity?]) -> [OverflowItemIdentity: Int] {
            var result: [OverflowItemIdentity: Int] = [:]
            for case let item? in items { result[item, default: 0] += 1 }
            return result
        }
        let oldCounts = counts(previous)
        let newCounts = counts(current)
        var indices: [OverflowItemIdentity: Int] = [:]
        for (index, item) in current.enumerated() {
            if let item, newCounts[item] == 1 { indices[item] = index }
        }
        return previous.map { item in
            guard let item, oldCounts[item] == 1, newCounts[item] == 1 else { return nil }
            return indices[item]
        }
    }
}

/// The caller supplies one complete child read and a process-lifetime token on
/// either side. Nil from any read invalidates the snapshot, including an
/// identifier read for an unrelated sibling.
enum OverflowSnapshotReader {
    static func read<Element>(processToken: () -> String?, children: () -> [Element]?,
                              identifier: (Element) -> String?) -> (elements: [Element], identities: [OverflowItemIdentity])? {
        guard let before = processToken(), !before.isEmpty, let elements = children() else { return nil }
        var identities: [OverflowItemIdentity] = []
        for element in elements {
            guard let item = OverflowItemIdentity(processToken: before, identifier: identifier(element)) else { return nil }
            identities.append(item)
        }
        guard processToken() == before else { return nil }
        return (elements, identities)
    }
}
