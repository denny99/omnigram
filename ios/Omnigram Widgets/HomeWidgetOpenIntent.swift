//
//  HomeWidgetOpenIntent.swift
//  Omnigram Widgets
//
//  Messenger: Was ein Steuerelement im Control Center beim Antippen auslöst.
//
//  `OpenURLIntent` geht hier nicht: Es ist ein `URLRepresentableIntent`, und die
//  nehmen laut Apple nur Universal Links, kein eigenes URL-Schema. Ein
//  `OpenIntent` holt dagegen die App nach vorn und läuft in ihr. Dafür muss es zu
//  beiden Targets gehören.
//

import AppIntents

@available(iOS 18.5, *)
struct HomeWidgetOpenIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open"
    /// Nur für die Steuerelemente: In Kurzbefehlen gäbe es kein Ziel zur Auswahl.
    static let isDiscoverable = false
    /// Gesperrt erst nach dem Entsperren.
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Destination") var target: HomeWidgetDestination

    init() {}

    init(_ url: URL) {
        target = HomeWidgetDestination(id: url.absoluteString)
    }

    func perform() async throws -> some IntentResult {
        if let url = URL(string: target.id) { await HomeWidgetOpener.open(url) }
        return .result()
    }
}

/// Eine Adresse als Ziel; `OpenIntent` verlangt dafür eine Entity.
@available(iOS 18.5, *)
struct HomeWidgetDestination: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Destination")
    static let defaultQuery = HomeWidgetDestinationQuery()

    /// Die Adresse selbst.
    let id: String

    var displayRepresentation: DisplayRepresentation { "Destination" }
}

@available(iOS 18.5, *)
struct HomeWidgetDestinationQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [HomeWidgetDestination] {
        identifiers.map(HomeWidgetDestination.init)
    }
}

/// Muss dieselbe Art haben, sonst lädt `HomeWidgetsPlugin` sie nicht neu.
enum HomeWidgetControlKind {
    static let person = "ChatWithPerson"
}
