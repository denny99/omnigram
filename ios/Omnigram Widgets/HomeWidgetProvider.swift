//
//  HomeWidgetProvider.swift
//  Omnigram Widgets
//
//  Messenger: Holt Snapshot und Bilder für ein Widget. Die App und die
//  Notification Service Extension stoßen das Zeichnen selbst an
//  (WidgetCenter); das Nachladen hier ist nur das Netz darunter.
//

import ImageIO
import SwiftUI
import WidgetKit

struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    /// `nil`: gerade nicht lesbar, das Widget zeigt den Platzhalter.
    let snapshot: HomeWidgetSnapshot?
    var images = HomeWidgetImages()
}

struct HomeWidgetProvider: TimelineProvider {

    /// Die Bilder, die das Widget in dieser Größe höchstens zeigt.
    let images: (HomeWidgetSnapshot, WidgetFamily) -> [HomeWidgetImages.Source]

    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(date: .now, snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        completion(entry(in: context))
    }

    func getTimeline(
        in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void
    ) {
        let entry = entry(in: context)
        let minutes = entry.snapshot == nil ? 1.0 : 30
        completion(
            Timeline(entries: [entry], policy: .after(entry.date.addingTimeInterval(minutes * 60)))
        )
    }

    private func entry(in context: Context) -> HomeWidgetEntry {
        guard let store = HomeWidgetStore() else {
            return HomeWidgetEntry(date: .now, snapshot: .loggedOut)
        }
        guard let snapshot = try? store.load() else {
            return HomeWidgetEntry(date: .now, snapshot: nil)
        }
        let scale = context.environmentVariants.displayScale?.max() ?? 3
        return HomeWidgetEntry(
            date: .now, snapshot: snapshot,
            images: HomeWidgetImages(images(snapshot, context.family), in: store, scale: scale)
        )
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

    /// Größte Kantenlänge in Punkt, in der ein Widget ein Bild zeigt.
    static let avatarSize: CGFloat = 48
    static let logoSize: CGFloat = 24

    private var images: [Source: CGImage] = [:]

    init() {}

    init(_ sources: [Source], in store: HomeWidgetStore, scale: CGFloat) {
        for source in Set(sources) {
            images[source] = switch source {
            case .avatar(let name):
                Self.load(store.avatar(name), pixels: Self.avatarSize * scale)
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
    private static func load(_ url: URL, pixels: CGFloat) -> CGImage? {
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
