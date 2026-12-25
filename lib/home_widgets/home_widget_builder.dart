import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:fluffychat/config/app_colors.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/email_compose.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/pages/chat_list/space_filter_chips.dart';
import 'package:fluffychat/person_chat/delete_on_read.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:fluffychat/person_chat/disappearing_timer.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/stickers/default_sticker_packs.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/utils/plain_text_body.dart';
import 'package:fluffychat/utils/stale_last_events.dart';
import 'package:fluffychat/utils/string_color.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

import 'home_widget_link.dart';
import 'home_widget_privacy.dart';
import 'home_widget_sections.dart';
import 'home_widget_tables.dart';

/// So viele Chats stehen je Filter im Snapshot; das größte Widget zeigt
/// weniger. Je Filter, damit „E-Mail“ oder ein Space nicht leer bleibt, nur
/// weil anderswo mehr los ist.
const homeWidgetChatsPerFilter = 12;

/// So viele Personen stehen zur Auswahl.
const homeWidgetMaxPeople = 60;

const _maxBirthdays = 10;
const _birthdayDays = 60;
const _maxPreviewLength = 160;

/// Ein Bild, das die Datei nur mit seinem Namen nennt; der Schreiber holt es.
class HomeWidgetAvatar {
  final Client client;
  final Uri? mxc;

  /// Bild aus dem Adressbuch; hat wie in der App Vorrang.
  final Uint8List? bytes;

  const HomeWidgetAvatar(this.client, {this.mxc, this.bytes});

  static final _hashes = Expando<String>();

  String get fileName {
    final bytes = this.bytes;
    if (bytes != null) {
      return '${_hashes[bytes] ??= sha1.convert(bytes).toString()}.img';
    }
    return '${sha1.convert(utf8.encode('$mxc'))}.img';
  }
}

/// Der fertige Inhalt von `snapshot.json` (docs/HOME_WIDGETS.md) und was der
/// Schreiber dafür noch braucht.
class HomeWidgetSnapshot {
  final Map<String, Object?> _json;

  /// Dateiname → Bild, für alle Zeilen.
  final Map<String, HomeWidgetAvatar> avatars;

  /// Räume hinter den Zeilen, deren Zustand noch nicht aus der Datenbank
  /// geladen ist (`Room.partial`). Solange zeigen sie keine Vorschau.
  final Set<Room> partialRooms;

  const HomeWidgetSnapshot(
    this._json, {
    this.avatars = const {},
    this.partialRooms = const {},
  });

  /// Bilder, die es (noch) nicht gibt, stehen als null in der Datei.
  Map<String, Object?> toJson({
    required DateTime now,
    bool Function(String fileName)? hasAvatar,
  }) {
    Object? clean(Object? value) => switch (value) {
      Map() => {
        for (final MapEntry(:key, :value) in value.entries)
          key as String:
              key == 'avatar' &&
                  value is String &&
                  hasAvatar?.call(value) == false
              ? null
              : clean(value),
      },
      List() => value.map(clean).toList(),
      _ => value,
    };
    return {
      'version': 1,
      'generatedAt': now.millisecondsSinceEpoch,
      ...clean(_json) as Map<String, Object?>,
    };
  }
}

/// Ein Konto mit seinem Personen-Index.
typedef HomeWidgetAccount = ({Client client, PersonChatIndex index});

/// Baut den Snapshot. Ohne [accounts] ist niemand angemeldet.
///
/// Was [privacy] verbietet, steht gar nicht erst drin. [networks] und
/// [reminder] holt der Aufrufer, sie stehen nicht in den Räumen, ebenso
/// [chatTables], dafür muss er den Verlauf lesen.
HomeWidgetSnapshot buildHomeWidgetSnapshot({
  required List<HomeWidgetAccount> accounts,
  required L10n l10n,
  required HomeWidgetPrivacy privacy,
  required ColorScheme light,
  required ColorScheme dark,
  required DateTime now,
  List<Map<String, Object?>> networks = const [],
  Map<String, Object?>? reminder,
  List<HomeWidgetChatTable> chatTables = const [],
}) {
  final base = {
    'locale': l10n.localeName,
    'colors': {
      'light': _colors(light, Brightness.light),
      'dark': _colors(dark, Brightness.dark),
    },
    'strings': homeWidgetStrings(l10n),
  };
  if (accounts.isEmpty) {
    return HomeWidgetSnapshot({'state': 'loggedOut', ...base});
  }

  final avatars = <String, HomeWidgetAvatar>{};
  String? avatar(HomeWidgetAvatar image) {
    if (image.mxc == null && image.bytes == null) return null;
    avatars[image.fileName] = image;
    return image.fileName;
  }

  final entries = [
    for (final account in accounts) ..._entriesOf(account, l10n),
  ];
  // List.sort ist nicht stabil: bei gleicher Zeit zählt die alte Reihenfolge.
  final order = {for (final (i, entry) in entries.indexed) entry: i};
  entries.sort((a, b) {
    final byTime = b.time.compareTo(a.time);
    return byTime != 0 ? byTime : order[a]!.compareTo(order[b]!);
  });

  final unreadEntries = entries.where((e) => e.unread > 0).toList();
  final unread = {
    'chats': unreadEntries.length,
    'mentions': unreadEntries.where((e) => e.mention).length,
    'rooms': [
      for (final entry in unreadEntries)
        for (final room in entry.rooms) '${entry.client.clientName}|${room.id}',
    ]..sort(),
    'times': {
      for (final entry in unreadEntries)
        for (final room in entry.rooms.where(countsAsUnreadChat))
          '${entry.client.clientName}|${room.id}': _notifiedAt(room),
    },
  };

  final builtInFilters = [
    {'id': 'all', 'title': l10n.homeWidgetFilterAll},
    {'id': 'unread', 'title': l10n.unread},
  ];
  if (privacy == HomeWidgetPrivacy.counts) {
    return HomeWidgetSnapshot({
      'state': 'ready',
      'privacy': privacy.name,
      ...base,
      'unread': unread,
      'filters': builtInFilters,
      'chats': const <Object>[],
      'people': const <Object>[],
      'spaces': const <Object>[],
      'birthdays': const <Object>[],
      'networks': networks,
      'reminder': reminder,
      'gaming': null,
      'tables': const <Object>[],
      'table': null,
      'home': null,
    });
  }

  final filters = <String, String>{
    if (entries.any((e) => e.filters.contains('mail')))
      'mail': l10n.networkEmail,
    for (final id
        in entries
            .expand((e) => e.filters)
            .where((f) => f.startsWith('mail:'))
            .toSet()
            .sorted())
      id: id.substring('mail:'.length),
    if (entries.any((e) => e.filters.contains('claude')))
      'claude': ChatNetwork.claudeCode.displayName(l10n),
  };
  final spaces = <Map<String, Object?>>[];
  for (final (:client, index: _) in accounts) {
    for (final space in topLevelSpaces(client)) {
      final id = _spaceFilter(space);
      final title = space.getDisplayNameWithoutBots(MatrixLocals(l10n));
      filters[id] = title;
      spaces.add({
        'id': '${client.clientName}|${space.id}',
        'client': client.clientName,
        'title': title,
        'unread': unreadEntries.where((e) => e.filters.contains(id)).length,
        'avatar': avatar(HomeWidgetAvatar(client, mxc: space.avatar)),
        ...homeWidgetLetters(title),
        'url': HomeWidgetLink.space(space),
      });
    }
  }

  final tables = homeWidgetTables(
    accounts,
    chatTables,
    l10n,
    withText: privacy == HomeWidgetPrivacy.full,
  );

  final shown = <_Entry>{
    ...entries.take(homeWidgetChatsPerFilter),
    ...unreadEntries.take(homeWidgetChatsPerFilter),
    for (final id in filters.keys)
      ...entries
          .where((e) => e.filters.contains(id))
          .take(homeWidgetChatsPerFilter),
  };
  final persons = entries.where((e) => e.person != null);
  final people = [
    ...persons.where((e) => e.favourite),
    ...persons.whereNot((e) => e.favourite),
  ].take(homeWidgetMaxPeople).toList();

  Map<String, Object?> row(_Entry e) => {
    'id': '${e.client.clientName}|${e.key}',
    'client': e.client.clientName,
    'roomIds': e.rooms.map((r) => r.id).toList(),
    'title': e.title,
    'preview': privacy == HomeWidgetPrivacy.full
        ? homeWidgetPreview(e.previewRoom, l10n)
        : null,
    'noPreviewRooms': [
      for (final room in e.rooms)
        if (!homeWidgetMayPreview(room)) room.id,
    ],
    'time': e.time,
    'unread': e.unread,
    'mention': e.mention,
    'muted': e.muted,
    'favourite': e.favourite,
    'network': e.network,
    'filters': e.filters.sorted(),
    'avatar': avatar(e.avatar),
    ...homeWidgetLetters(e.title),
    'url': HomeWidgetLink.room(e.previewRoom),
  };

  return HomeWidgetSnapshot(
    {
      'state': 'ready',
      'privacy': privacy.name,
      ...base,
      'unread': unread,
      'filters': [
        ...builtInFilters,
        for (final MapEntry(:key, :value) in filters.entries)
          {'id': key, 'title': value},
      ],
      'chats': entries.where(shown.contains).map(row).toList(),
      'people': people.map(row).toList(),
      'spaces': spaces,
      'birthdays': _birthdays(accounts, now, avatar),
      'networks': networks,
      'reminder': reminder,
      'gaming': homeWidgetGaming(accounts, l10n, now, avatar),
      'tables': tables,
      // Der Tisch für die Live-Anzeige: nur einer mit Werten.
      'table': tables.firstWhereOrNull((t) => t['kind'] == 'stage'),
      'home': homeWidgetHome(
        accounts,
        withText: privacy == HomeWidgetPrivacy.full,
      ),
    },
    avatars: avatars,
    partialRooms: {
      for (final entry in {...shown, ...people})
        ...entry.rooms.where((r) => r.partial),
    },
  );
}

/// Eine Zeile der Chatliste: eine Person mit allen Räumen oder ein Raum.
class _Entry {
  final Client client;
  final String key;
  final String title;
  final ContactPerson? person;
  final List<Room> rooms;
  final Room previewRoom;
  final String? network;
  final bool muted;
  final Set<String> filters;

  _Entry({
    required this.client,
    required this.key,
    required this.title,
    required this.rooms,
    required this.previewRoom,
    required this.network,
    required this.muted,
    required this.filters,
    this.person,
  });

  /// Ohne Nachricht 0, also ganz unten: `latestEventReceivedTime` wäre dann
  /// die aktuelle Zeit.
  late final int time =
      previewRoom.lastEvent?.originServerTs.millisecondsSinceEpoch ?? 0;

  late final int unread = rooms
      .where(countsAsUnreadChat)
      .fold(0, (sum, room) => sum + max(1, room.notificationCount));

  late final bool mention = rooms.any((r) => r.highlightCount > 0);

  late final bool favourite = rooms.any((r) => r.isFavourite);

  HomeWidgetAvatar get avatar => HomeWidgetAvatar(
    client,
    bytes: person?.thumbnail,
    mxc: person?.avatarUrl ?? previewRoom.avatar,
  );
}

/// Zeit der letzten Nachricht von [room], wenn der Server sie als ungelesene
/// Mitteilung führt: Führt er sie nicht mehr, ist der Raum gelesen (Widgets auf
/// dem iPhone). Sonst null, etwa bei „als ungelesen markiert“.
int? _notifiedAt(Room room) {
  final last = room.lastEvent;
  if (last == null ||
      room.markedUnread ||
      room.notificationCount == 0 ||
      !room.client.isLogged()) {
    return null;
  }
  return room.client.pushruleEvaluator.match(last).notify
      ? last.originServerTs.millisecondsSinceEpoch
      : null;
}

/// Was die Chatliste ohne Filter zeigt (`ChatListController.filteredRooms`).
bool _isListed(Room room) =>
    !room.isSpace &&
    (room.membership == Membership.join ||
        room.membership == Membership.invite) &&
    !isStickerRoom(room) &&
    !isArchived(room) &&
    (!isBridgeBotChat(room) || room.isUnreadOrInvited);

List<_Entry> _entriesOf(HomeWidgetAccount account, L10n l10n) {
  final (:client, :index) = account;
  final spacesOfRoom = <String, Set<String>>{};
  for (final space in topLevelSpaces(client)) {
    for (final id in _roomIdsIn(space)) {
      (spacesOfRoom[id] ??= {}).add(_spaceFilter(space));
    }
  }
  Set<String> filtersOf(Iterable<Room> rooms) => {
    for (final room in rooms) ...{
      ...?spacesOfRoom[room.id],
      if (isEmailRoom(room)) ...{
        'mail',
        if (mailboxOfRoom(room) case final mailbox?) 'mail:$mailbox',
      },
      if (roomNetwork(room) == ChatNetwork.claudeCode) 'claude',
    },
  };

  return [
    for (final entry in index.collapse(client.rooms.where(_isListed)))
      switch (entry) {
        PersonChat() => _Entry(
          client: client,
          key: entry.key,
          title: entry.name,
          person: entry.person,
          rooms: entry.rooms.toList(),
          previewRoom: entry.previewChat.room,
          network: _logo(entry.badgeNetwork),
          muted: entry.isMuted,
          filters: filtersOf(entry.rooms),
        ),
        Room() => _Entry(
          client: client,
          key: entry.id,
          title: entry.getDisplayNameWithoutBots(MatrixLocals(l10n)),
          rooms: [entry],
          previewRoom: entry,
          network: _logo(roomNetwork(entry)),
          muted: entry.pushRuleState != PushRuleState.notify,
          filters: filtersOf([entry]),
        ),
        _ => throw StateError('Unbekannter Eintrag der Chatliste: $entry'),
      },
  ];
}

String _spaceFilter(Room space) =>
    'space:${space.client.clientName}|${space.id}';

/// Alle Räume in [space], auch die in Unter-Spaces.
Set<String> _roomIdsIn(Room space) {
  final result = <String>{};
  final open = [space];
  final seen = <String>{space.id};
  while (open.isNotEmpty) {
    for (final child in open.removeLast().spaceChildren) {
      final id = child.roomId;
      if (id == null || !seen.add(id)) continue;
      final room = space.client.getRoomById(RoomId(id));
      room != null && room.isSpace ? open.add(room) : result.add(id);
    }
  }
  return result;
}

String? _logo(ChatNetwork? network) =>
    network?.logoAsset?.split('/').last.replaceAll('.png', '');

/// Darf eine Nachricht aus [room] in ein Widget? Nicht aus Chats mit
/// selbstlöschenden Nachrichten, nicht bei „Nach dem Lesen löschen“ und
/// nicht, solange der Zustand des Raums (mit dem Timer) nicht geladen ist.
bool homeWidgetMayPreview(Room room) =>
    !room.partial &&
    disappearingTimerOf(room) == null &&
    !isDeleteOnReadContent(room.lastEvent?.content ?? const {});

/// Die Vorschau wie in der Chatliste (`ChatListItem`), eine Zeile.
String? homeWidgetPreview(Room room, L10n l10n) {
  if (room.membership == Membership.invite) {
    return room.isDirectChat ? l10n.newChatRequest : l10n.inviteGroupChat;
  }
  final event = room.lastEvent;
  if (event == null ||
      !homeWidgetMayPreview(room) ||
      event.isCleared ||
      StaleLastEvents.isHiddenPreview(event)) {
    return null;
  }
  if (StaleLastEvents.isPlaceholder(event) ||
      StaleLastEvents.isUndecryptable(event)) {
    return '…';
  }
  var body = event.calcLocalizedPlainText(
    MatrixLocals(l10n),
    hideReply: true,
    hideEdit: true,
    removeMarkdown: true,
  );
  if (!room.isDirectChat || room.directChatMatrixID != event.senderId) {
    body = l10n.senderMessage(
      event.senderId == room.client.userID
          ? l10n.you
          : event.senderFromMemoryOrFallback.calcCleanDisplayname(),
      body,
    );
  }
  body = withoutNetworkSuffix(body).replaceAll(RegExp(r'\s+'), ' ').trim();
  if (body.isEmpty) return null;
  final characters = body.characters;
  return characters.length <= _maxPreviewLength
      ? body
      : '${characters.take(_maxPreviewLength)}…';
}

List<Map<String, Object?>> _birthdays(
  List<HomeWidgetAccount> accounts,
  DateTime now,
  String? Function(HomeWidgetAvatar) avatar,
) {
  final result = <(int, Map<String, Object?>)>[];
  final seen = <String>{};
  for (final (:client, :index) in accounts) {
    final people = [
      for (final chat in index.byKey.values)
        if (chat.person case final person?)
          (person, HomeWidgetLink.room(chat.previewChat.room)),
      for (final MapEntry(:key, value: person) in index.withoutChat.entries)
        (person, HomeWidgetLink.person(key, client)),
    ];
    for (final (person, url) in people) {
      final entry = person.entry;
      final birthday = entry?.birthday;
      if (entry == null || birthday == null) continue;
      final days = birthday.daysUntil(now);
      if (days > _birthdayDays || !seen.add(entry.id)) continue;
      result.add((
        days,
        {
          'title': person.name,
          'month': birthday.month,
          'day': birthday.day,
          'year': birthday.year,
          'avatar': avatar(
            HomeWidgetAvatar(
              client,
              bytes: person.thumbnail,
              mxc: person.avatarUrl,
            ),
          ),
          ...homeWidgetLetters(person.name),
          'url': url,
        },
      ));
    }
  }
  return result
      .sorted((a, b) {
        final byDay = a.$1.compareTo(b.$1);
        return byDay != 0
            ? byDay
            : (a.$2['title'] as String).compareTo(b.$2['title'] as String);
      })
      .take(_maxBirthdays)
      .map((e) => e.$2)
      .toList();
}

/// Ersatz für ein fehlendes Bild, wie `Avatar` ihn zeichnet.
Map<String, Object?> homeWidgetLetters(String title) {
  final letters = avatarFallbackLetters(title);
  final scheme = letters.colorScheme;
  return {
    'initials': letters,
    'tint': {
      'background': _hex(scheme.primaryContainer),
      'foreground': _hex(scheme.onPrimaryContainer),
    },
  };
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

Map<String, String> _colors(ColorScheme scheme, Brightness brightness) {
  final own = AppColors.from(scheme, brightness);
  return {
    'background': _hex(scheme.surface),
    'surface': _hex(scheme.surfaceContainer),
    'onSurface': _hex(scheme.onSurface),
    'onSurfaceVariant': _hex(scheme.onSurfaceVariant),
    'primary': _hex(scheme.primary),
    'onPrimary': _hex(scheme.onPrimary),
    'primaryContainer': _hex(scheme.primaryContainer),
    'onPrimaryContainer': _hex(scheme.onPrimaryContainer),
    'error': _hex(scheme.error),
    'onError': _hex(scheme.onError),
    'success': _hex(own.success),
    'warning': _hex(own.warning),
    'outlineVariant': _hex(scheme.outlineVariant),
  };
}

/// Alle Texte der Widgets in der Sprache der App. Platzhalter wie `{time}`
/// füllt das Widget.
Map<String, String> homeWidgetStrings(L10n l10n) => {
  'chats': l10n.chats,
  'people': l10n.homeWidgetPeople,
  'spaces': l10n.homeWidgetSpaces,
  'unread': l10n.unread,
  'birthdays': l10n.homeWidgetBirthdays,
  'gaming': l10n.homeWidgetGaming,
  'networks': l10n.homeWidgetNetworks,
  'table': l10n.homeWidgetTable,
  'tables': l10n.homeWidgetTables,
  'offer': l10n.homeWidgetOffer,
  'dice': l10n.homeWidgetDice,
  'home': l10n.networkHome,
  'newChat': l10n.newChat,
  'noChats': l10n.homeWidgetNoChats,
  'noSpaces': l10n.homeWidgetNoSpaces,
  'gone': l10n.homeWidgetGone,
  'allRead': l10n.homeWidgetAllRead,
  'hidden': l10n.homeWidgetHidden,
  'loggedOut': l10n.homeWidgetLoggedOut,
  'updated': l10n.homeWidgetUpdated('{time}'),
  'noPreview': l10n.homeWidgetNewMessage,
  'noBirthdays': l10n.homeWidgetNoBirthdays,
  'turnsAge': l10n.homeWidgetTurnsAge('{age}'),
  'nobodyPlaying': l10n.homeWidgetNobodyPlaying,
  'voice': l10n.homeWidgetVoice,
  'connected': l10n.networkConnected,
  'disconnected': l10n.homeWidgetDisconnected,
  'unknown': l10n.homeWidgetUnknown,
  'allConnected': l10n.homeWidgetAllConnected,
  'noTable': l10n.homeWidgetNoTable,
  'tablePaused': l10n.presentationPaused,
  'turn': l10n.presentationSpotlightTurn('{name}'),
  'doing.speaking': l10n.presentationGmSpeaking,
  'doing.drawing': l10n.presentationGmDrawing,
  'doing.sound': l10n.presentationGmSound,
  'doing.writing': l10n.presentationGmTyping,
  'doing.reading': l10n.presentationGmReading,
  'doing.thinking': l10n.presentationGmThinking,
  'roll': l10n.homeWidgetRoll,
  'homePv': l10n.homeWidgetPv,
  'homeBattery': l10n.homeWidgetBattery,
  'homeLights': l10n.homeWidgetLights,
  'homeCovers': l10n.homeWidgetCovers,
  'homeClimate': l10n.homeWidgetClimate,
  'homeExposed': l10n.homeWidgetExposed,
  'homeNothing': l10n.homeWidgetNoHome,
};
