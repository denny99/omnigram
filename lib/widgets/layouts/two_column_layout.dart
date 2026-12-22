// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:fluffychat/config/themes.dart';
import 'package:material_ui/material_ui.dart';

class TwoColumnLayout extends StatelessWidget {
  final Widget mainView;
  final Widget sideView;
  final bool hasNavigationRail;

  /// Messenger: Die linke Spalte darf in mittleren Fenstern schmal werden
  /// ([FluffyThemes.isCompactChatList]); nur für die Chatliste.
  final bool compactMainView;

  const TwoColumnLayout({
    super.key,
    required this.mainView,
    required this.sideView,
    this.hasNavigationRail = true,
    this.compactMainView = false,
  });
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // Messenger: kein eigener ScaffoldMessenger. Sonst erreichen Leisten der
    // ganzen App (laufende Sprachnachricht) die zweispaltige Ansicht nicht.
    return Scaffold(
      body: Row(
        children: [
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: const BoxDecoration(),
            width:
                (compactMainView && FluffyThemes.isCompactChatList(context)
                    ? FluffyThemes.compactChatListWidth
                    : FluffyThemes.columnWidth) +
                (hasNavigationRail ? FluffyThemes.navRailWidth : 0),
            child: mainView,
          ),
          Container(width: 1.0, color: theme.dividerColor),
          Expanded(child: ClipRRect(child: sideView)),
        ],
      ),
    );
  }
}
