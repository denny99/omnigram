//
//  HomeWidgetProvider.swift
//  Omnigram Widgets
//
//  Messenger: Holt Snapshot und Bilder für ein Widget. Die App und die
//  Notification Service Extension stoßen das Zeichnen selbst an
//  (WidgetCenter); das Nachladen hier ist nur das Netz darunter, außer bei
//  Widgets, die den Homeserver selbst fragen (HomeWidgetRefresh).
//

import AppIntents
import ImageIO
import SwiftUI
import WidgetKit

struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    /// `nil`: gerade nicht lesbar, das Widget zeigt den Platzhalter.
    let snapshot: HomeWidgetSnapshot?
    var images = HomeWidgetImages()
}

extension HomeWidgetEntry {

    /// Snapshot und Bilder von jetzt. `images`: was das Widget in dieser Größe
    /// höchstens zeigt.
    static func load(
        in context: TimelineProviderContext, avatarSize: CGFloat = HomeWidgetImages.avatarSize,
        images: (HomeWidgetSnapshot, WidgetFamily) -> [HomeWidgetImages.Source]
    ) -> HomeWidgetEntry {
        guard let store = HomeWidgetStore() else {
            return HomeWidgetEntry(date: .now, snapshot: .loggedOut)
        }
        return HomeWidgetEntry(
            try? store.load(), from: store, in: context, avatarSize: avatarSize, images: images
        )
    }

    /// Dasselbe, `section` frisch vom Homeserver. Die Bilder kommen erst
    /// danach: Wer eben angefangen hat zu spielen, hätte sonst keins.
    static func load(
        in context: TimelineProviderContext, refreshing section: HomeWidgetRefresh.Section,
        avatarSize: CGFloat = HomeWidgetImages.avatarSize,
        images: (HomeWidgetSnapshot, WidgetFamily) -> [HomeWidgetImages.Source]
    ) async -> HomeWidgetEntry {
        guard let store = HomeWidgetStore() else {
            return HomeWidgetEntry(date: .now, snapshot: .loggedOut)
        }
        var snapshot = try? store.load()
        if let stored = snapshot {
            let fresh = await HomeWidgetRefresh().refresh(section, of: stored)
            if fresh.reads != stored.reads { store.save(fresh.reads) }
            snapshot = fresh
        }
        return HomeWidgetEntry(
            snapshot, from: store, in: context, avatarSize: avatarSize, images: images
        )
    }

    private init(
        _ snapshot: HomeWidgetSnapshot?, from store: HomeWidgetStore,
        in context: TimelineProviderContext, avatarSize: CGFloat = HomeWidgetImages.avatarSize,
        images: (HomeWidgetSnapshot, WidgetFamily) -> [HomeWidgetImages.Source]
    ) {
        date = .now
        self.snapshot = snapshot
        guard let snapshot else { return }
        self.images = HomeWidgetImages(
            images(snapshot, context.family), in: store,
            scale: context.environmentVariants.displayScale?.max() ?? 3, avatarSize: avatarSize
        )
    }

    /// Nicht lesbar ist der Snapshot nur bis zum ersten Entsperren.
    func nextReload(_ section: HomeWidgetRefresh.Section? = nil) -> Date {
        let minutes = snapshot.map { section?.reloadMinutes($0, now: date) ?? 30 } ?? 1
        return date.addingTimeInterval(minutes * 60)
    }
}

/// Für Widgets ohne Einstellung.
struct HomeWidgetProvider: TimelineProvider {

    /// Zeiten, zu denen sich die Anzeige ohne neue Daten ändert.
    var followUps: (Date) -> [Date] = { _ in [] }
    /// Was vor dem Zeichnen frisch vom Homeserver kommt.
    var refreshing: HomeWidgetRefresh.Section?
    let images: (HomeWidgetSnapshot, WidgetFamily) -> [HomeWidgetImages.Source]

    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        // Ohne Netz: Die Galerie soll nicht warten.
        completion(.load(in: context, images: images))
    }

    func getTimeline(
        in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void
    ) {
        guard let refreshing else {
            let entry = HomeWidgetEntry.load(in: context, images: images)
            return completion(timeline(entry, policy: .after(entry.nextReload())))
        }
        Task {
            let entry = await HomeWidgetEntry.load(
                in: context, refreshing: refreshing, images: images
            )
            completion(timeline(entry, policy: .after(entry.nextReload(refreshing))))
        }
    }

    private func timeline(
        _ entry: HomeWidgetEntry, policy: TimelineReloadPolicy
    ) -> Timeline<HomeWidgetEntry> {
        let later = followUps(entry.date).map {
            HomeWidgetEntry(date: $0, snapshot: entry.snapshot, images: entry.images)
        }
        return Timeline(entries: [entry] + later, policy: policy)
    }
}

/// Ein Eintrag mit der Einstellung des Widgets.
struct HomeWidgetConfiguredEntry<Intent: WidgetConfigurationIntent>: TimelineEntry {
    let base: HomeWidgetEntry
    let configuration: Intent

    var date: Date { base.date }
}

/// Für Widgets mit Einstellung.
struct HomeWidgetConfiguredProvider<Intent: WidgetConfigurationIntent>: AppIntentTimelineProvider {

    var avatarSize = HomeWidgetImages.avatarSize
    /// Zeiten, zu denen sich die Anzeige ohne neue Daten ändert.
    var followUps: (HomeWidgetSnapshot, Date) -> [Date] = { _, _ in [] }
    /// Was vor dem Zeichnen frisch vom Homeserver kommt.
    var refreshing: HomeWidgetRefresh.Section?
    let images: (HomeWidgetSnapshot, Intent, WidgetFamily) -> [HomeWidgetImages.Source]

    func placeholder(in context: Context) -> HomeWidgetConfiguredEntry<Intent> {
        HomeWidgetConfiguredEntry(
            base: HomeWidgetEntry(date: .now, snapshot: nil), configuration: Intent()
        )
    }

    func snapshot(
        for configuration: Intent, in context: Context
    ) async -> HomeWidgetConfiguredEntry<Intent> {
        HomeWidgetConfiguredEntry(
            base: .load(in: context, avatarSize: avatarSize) { snapshot, family in
                images(snapshot, configuration, family)
            },
            configuration: configuration
        )
    }

    func timeline(
        for configuration: Intent, in context: Context
    ) async -> Timeline<HomeWidgetConfiguredEntry<Intent>> {
        guard let refreshing else {
            let entry = await snapshot(for: configuration, in: context)
            return timeline(entry, reload: entry.base.nextReload())
        }
        let base = await HomeWidgetEntry.load(
            in: context, refreshing: refreshing, avatarSize: avatarSize
        ) { images($0, configuration, $1) }
        return timeline(
            HomeWidgetConfiguredEntry(base: base, configuration: configuration),
            reload: base.nextReload(refreshing)
        )
    }

    private func timeline(
        _ entry: HomeWidgetConfiguredEntry<Intent>, reload: Date
    ) -> Timeline<HomeWidgetConfiguredEntry<Intent>> {
        let base = entry.base
        let later = (base.snapshot.map { followUps($0, base.date) } ?? []).map {
            HomeWidgetConfiguredEntry(
                base: HomeWidgetEntry(date: $0, snapshot: base.snapshot, images: base.images),
                configuration: entry.configuration
            )
        }
        return Timeline(entries: [entry] + later, policy: .after(reload))
    }
}

/// Die Bilder eines Eintrags, schon auf Anzeigegröße verkleinert: Widgets haben
/// etwa 30 MB Speicher, ein einziges Foto in voller Größe sprengt das.
struct HomeWidgetImages {

    enum Source: Hashable {
        /// Dateiname unter `avatars/`.
        case avatar(String)
        /// Dateiname unter `logos/`.
        case logo(String)
    }

    /// Größte Kantenlänge in Punkt, in der ein Widget ein Bild zeigt. Für
    /// größere Bilder nimmt der Provider `avatarSize`.
    static let avatarSize: CGFloat = 48
    static let logoSize: CGFloat = 24

    private var images: [Source: CGImage] = [:]

    init() {}

    init(
        _ sources: [Source], in store: HomeWidgetStore, scale: CGFloat,
        avatarSize: CGFloat = Self.avatarSize
    ) {
        for source in Set(sources) {
            images[source] = switch source {
            case .avatar(let name):
                Self.load(store.avatar(name), pixels: avatarSize * scale)
            case .logo(let name):
                Self.load(store.logo(name), pixels: Self.logoSize * scale)
            }
        }
    }

    subscript(source: Source?) -> CGImage? {
        source.flatMap { images[$0] }
    }

    /// `pixels` gilt für die kurze Seite, denn das Bild füllt später ein
    /// Quadrat.
    static func load(_ url: URL, pixels: CGFloat) -> CGImage? {
        let lazy = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, lazy) else { return nil }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, lazy) as? [CFString: Any]
        let width = info?[kCGImagePropertyPixelWidth] as? CGFloat ?? 1
        let height = info?[kCGImagePropertyPixelHeight] as? CGFloat ?? 1
        // Ein Panorama darf den Rahmen nicht sprengen.
        let ratio = min(max(width, height) / max(min(width, height), 1), 3)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((pixels * ratio).rounded(.up)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

extension HomeWidgetSnapshot.Avatar {
    var source: HomeWidgetImages.Source? { file.map { .avatar($0) } }
}

extension HomeWidgetSnapshot.Row {
    /// Das Logo des Netzes am Bild.
    var logoSource: HomeWidgetImages.Source? { network.map { .logo("\($0).png") } }
    var imageSources: [HomeWidgetImages.Source] { [avatar.source, logoSource].compactMap { $0 } }
}
