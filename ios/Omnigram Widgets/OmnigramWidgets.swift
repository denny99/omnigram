//
//  OmnigramWidgets.swift
//  Omnigram Widgets
//
//  Messenger: Die Homescreen-Widgets. Sie zeichnen nur, was die App nach
//  docs/HOME_WIDGETS.md in die App Group schreibt.
//

import SwiftUI
import WidgetKit

@main
struct OmnigramWidgets: WidgetBundle {
    // Höchstens zehn, alles Weitere eingeschachtelt.
    var body: some Widget {
        ChatListWidget()
        PeopleWidget()
        SpacesWidget()
        UnreadWidget()
        BirthdaysWidget()
        DiceWidget()
        GamingWidget()
        NetworksWidget()
        TableWidget()
        HouseWidget()
        OmnigramControls().body
    }
}

/// Steuerelemente und Live Activity.
struct OmnigramControls: WidgetBundle {
    var body: some Widget {
        NewMessageControl()
        PersonControl()
        ClaudeControl()
        TableLiveActivity()
    }
}
