//
//  TableActivities.swift
//  Runner
//
//  Messenger: Startet, ändert und beendet die Live Activity „Spieltisch“. Sie
//  hängt am Snapshot der Homescreen-Widgets: Nach jedem Schreiben (`reload`)
//  und beim Wechsel in den Vordergrund wird sie nachgezogen. Im Hintergrund
//  bekommt sie nichts Neues, Pushes gibt es dafür nicht.
//
//  Die Regeln stehen in TableActivityState.swift, gezeichnet wird in den
//  Widgets (TableLiveActivity.swift).
//

import ActivityKit
import UIKit

@available(iOS 18.5, *)
@MainActor
final class TableActivities {
  private typealias TableActivity = Activity<TableActivityAttributes>

  private static let shared = TableActivities()
  private static let memoryKey = "table_activity"

  /// Nacheinander: Sonst startete ein zweiter Lauf, während der erste noch
  /// beendet.
  private var last: Task<Void, Never>?

  nonisolated static func sync() {
    Task { @MainActor in shared.enqueue() }
  }

  private func enqueue() {
    let previous = last
    last = Task {
      await previous?.value
      await run()
    }
  }

  private func run() async {
    // Nicht lesbar (vor dem ersten Entsperren) heißt nicht abgemeldet.
    guard let snapshot = await Self.loadSnapshot() else { return }
    let known = TableActivity.activities
    let running = known.filter {
      $0.activityState != .ended && $0.activityState != .dismissed
    }
    let ended = known.filter { $0.activityState == .ended }
    let presence: TableActivityPresence =
      !running.isEmpty ? .running : !ended.isEmpty ? .ended : .none

    var memory = Self.loadMemory()
    let step = memory.step(
      snapshot, presence: presence,
      isAllowed: ActivityAuthorizationInfo().areActivitiesEnabled,
      isForeground: UIApplication.shared.applicationState == .active, now: Date())
    // Vor dem Beenden merken: Bricht iOS die App dabei ab, hielte sie es sonst
    // für weggewischt.
    Self.save(memory)

    switch step {
    case .nothing:
      break
    case .end:
      await Self.end(known)
    case .show(let state, let staleAt):
      let content = ActivityContent(state: state, staleDate: staleAt)
      if let activity = running.first {
        await Self.end(running.dropFirst() + ended)
        if activity.content.state != state || activity.content.staleDate != staleAt {
          await activity.update(content)
        }
        return
      }
      await Self.end(ended)
      do {
        _ = try TableActivity.request(attributes: TableActivityAttributes(), content: content)
      } catch {
        NSLog("Live Activity nicht gestartet: %@", error.localizedDescription)
        memory.failed()
        Self.save(memory)
      }
    }
  }

  /// Sofort: Sonst blieben die Namen bis zu vier Stunden auf dem
  /// Sperrbildschirm.
  private static func end(_ activities: some Sequence<TableActivity>) async {
    for activity in activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }

  /// Nicht auf dem Hauptthread: Der Snapshot hat alle Chats.
  private nonisolated static func loadSnapshot() async -> HomeWidgetSnapshot? {
    try? HomeWidgetStore()?.load()
  }

  private static func loadMemory() -> TableActivityMemory {
    UserDefaults.standard.data(forKey: memoryKey)
      .flatMap { try? JSONDecoder().decode(TableActivityMemory.self, from: $0) } ?? .init()
  }

  private static func save(_ memory: TableActivityMemory) {
    UserDefaults.standard.set(try? JSONEncoder().encode(memory), forKey: memoryKey)
  }
}
