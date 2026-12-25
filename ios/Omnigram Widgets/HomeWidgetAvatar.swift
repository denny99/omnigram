//
//  HomeWidgetAvatar.swift
//  Omnigram Widgets
//
//  Messenger: Rundes Bild einer Person oder eines Chats, sonst die Initialen,
//  mit dem Logo des Netzes am Rand. Spaces sind eckig wie in der App.
//

import SwiftUI
import WidgetKit

struct HomeWidgetAvatar: View {
    let avatar: HomeWidgetSnapshot.Avatar
    let image: CGImage?
    var logo: CGImage?
    /// Höchstens die `avatarSize` des Providers, sonst wird das Bild unscharf.
    let size: CGFloat
    var isSpace = false

    var body: some View {
        HomeWidgetPicture(
            avatar: avatar, image: image, size: size,
            shape: isSpace ? AnyShape(RoundedRectangle(cornerRadius: size / 4)) : AnyShape(Circle())
        )
            .privacySensitive()
            // Links wie in der App.
            .overlay(alignment: .bottomLeading) {
                if let logo {
                    HomeWidgetLogo(image: logo, size: min(size * 0.4, HomeWidgetImages.logoSize))
                        .offset(x: size * -0.08, y: size * 0.08)
                }
            }
            .accessibilityHidden(true)
    }
}

private struct HomeWidgetPicture: View {
    let avatar: HomeWidgetSnapshot.Avatar
    let image: CGImage?
    let size: CGFloat
    let shape: AnyShape

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        if let image {
            Image(decorative: image, scale: 1)
                .resizable()
                .widgetAccentedRenderingMode(.desaturated)
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(shape)
        } else {
            let tint = avatar.tint
            Text(avatar.initials)
                // Fest, weil auch das Bild nicht mit der Schrift wächst.
                .font(.system(size: size * 0.4, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(
                    theme.onFill(
                        tint.map { Color($0.foreground) } ?? theme.color(.onPrimaryContainer)
                    )
                )
                .widgetAccentable()
                .frame(width: size, height: size)
                .background(
                    theme.fill(tint.map { Color($0.background) } ?? theme.color(.primaryContainer)),
                    in: shape
                )
        }
    }
}

/// Logo eines Netzes, rund.
struct HomeWidgetLogo: View {
    let image: CGImage
    let size: CGFloat

    @Environment(\.homeWidgetTheme) private var theme

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .widgetAccentedRenderingMode(.desaturated)
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(Circle())
            .padding(1.5)
            .background(theme.ring, in: Circle())
    }
}
