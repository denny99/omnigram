//
//  TableActivityAttributes.swift
//  Omnigram Widgets
//
//  Messenger: Verbindet App (startet) und Widgets (zeichnen) der Live Activity
//  „Spieltisch“; gehört deshalb zu beiden Targets.
//

import ActivityKit

/// Ohne feste Angaben: Auch der Tisch kann wechseln, alles steht im Zustand.
@available(iOS 18.5, *)
struct TableActivityAttributes: ActivityAttributes {
    typealias ContentState = TableActivityState
}
