//
//  HomeWidgetTheme.swift
//  Omnigram Widgets
//
//  Messenger: Die Farben des App-Themes aus dem Snapshot, passend zu
//  Hell/Dunkel und zur Darstellung des Homescreens.
//

import SwiftUI
import WidgetKit

struct HomeWidgetTheme: Equatable {
    var colors = HomeWidgetColors()
    var isDark = false
    /// Getönter oder durchsichtiger Homescreen (und Sperrbildschirm des iPads):
    /// Das System ersetzt jede Farbe durch eine einzige und behält nur die
    /// Deckkraft oder die Helligkeit.
    var isAccented = false
    /// Sperrbildschirm: Dort wird aus dunkel durchsichtig, die Farben der App
    /// wären im hellen Design kaum zu sehen.
    var isVibrant = false

    func color(_ role: HomeWidgetColors.Role) -> Color {
        if isVibrant {
            return switch role {
            case .background: .clear
            case .onSurfaceVariant, .outlineVariant: .secondary
            default: .primary
            }
        }
        if let color = colors.color(role, dark: isDark) { return Color(color) }
        // Vor dem ersten Snapshot gibt es keine Farben der App.
        return switch role {
        case .background, .onPrimary, .onError: Color(uiColor: .systemBackground)
        case .surface, .primaryContainer: Color(uiColor: .secondarySystemBackground)
        case .onSurface, .onPrimaryContainer: Color(uiColor: .label)
        case .onSurfaceVariant: Color(uiColor: .secondaryLabel)
        case .outlineVariant: Color(uiColor: .separator)
        case .primary, .error, .success, .warning: Color.accentColor
        }
    }

    /// Fläche unter Text. Deckend wären Fläche und Text getönt ein einziger
    /// Fleck.
    func fill(_ color: Color) -> Color {
        isAccented ? color.opacity(0.2) : color
    }

    /// Text auf einer Fläche aus `fill`. Ohne Farben kann er so hell sein wie
    /// der übrige Text.
    func onFill(_ color: Color) -> Color {
        isAccented ? .primary : color
    }

    /// Ring, der ein Zeichen vom Bild darunter trennt; getönt nur ein Fleck.
    var ring: Color {
        isAccented ? .clear : color(.background)
    }
}

extension EnvironmentValues {
    /// Setzt `HomeWidgetFrame`.
    @Entry var homeWidgetTheme = HomeWidgetTheme()
}

extension Color {
    init(_ color: HomeWidgetColor) {
        self.init(red: color.red, green: color.green, blue: color.blue)
    }
}
