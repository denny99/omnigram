//
//  HomeWidgetControls.swift
//  Omnigram Widgets
//
//  Messenger: Steuerelemente für Control Center, Sperrbildschirm und
//  Aktionstaste. Wie sie ihre Adresse öffnen, steht in HomeWidgetOpenIntent.
//

import AppIntents
import SwiftUI
import WidgetKit

/// Das System führt `HomeWidgetOpenIntent` in der App aus, nie hier. Was dort
/// passiert, steht unter demselben Namen in AppDelegate.swift.
enum HomeWidgetOpener {
    static func open(_ url: URL) async {}
}

struct NewMessageControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "NewMessage") {
            ControlWidgetButton(action: HomeWidgetOpenIntent(HomeWidgetLink.newChat)) {
                Label("New Message", systemImage: "square.and.pencil")
            }
        }
        .displayName("New Message")
        .description("Start a new chat.")
    }
}

struct ClaudeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "OpenClaude") {
            ControlWidgetButton(action: HomeWidgetOpenIntent(HomeWidgetLink.claude)) {
                Label("Open Claude", systemImage: "asterisk")
            }
        }
        .displayName("Open Claude")
        .description("Open the Claude app.")
    }
}

struct PersonControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(
            kind: HomeWidgetControlKind.person, provider: PersonControlProvider()
        ) { shortcut in
            ControlWidgetButton(action: HomeWidgetOpenIntent(shortcut.url)) {
                Label {
                    if let name = shortcut.name { Text(name) } else { Text("Chat with …") }
                } icon: {
                    Image(systemName: "bubble.left.fill")
                }
            }
            // An der Vorlage, nicht am Text: So verdeckt das gesperrte Gerät
            // Name und Zustand.
            .privacySensitive(shortcut.name != nil)
        }
        .displayName("Chat with …")
        .description("Open the chat with a person you choose.")
        .promptsForUserConfiguration()
    }
}

struct PersonControlConfiguration: ControlConfigurationIntent {
    static let title: LocalizedStringResource = "Chat with …"

    @Parameter(title: "Person") var person: PersonEntity?
}

private struct PersonControlProvider: AppIntentControlValueProvider {
    func previewValue(configuration: PersonControlConfiguration) -> HomeWidgetSnapshot.Shortcut {
        HomeWidgetSnapshot.loggedOut.shortcut(to: nil)
    }

    func currentValue(
        configuration: PersonControlConfiguration
    ) async throws -> HomeWidgetSnapshot.Shortcut {
        // Lässt sich der Snapshot nicht lesen (vor dem ersten Entsperren), dann
        // ohne Namen.
        let snapshot = (try? HomeWidgetStore()?.load()) ?? .loggedOut
        return snapshot.shortcut(to: configuration.person?.id)
    }
}
