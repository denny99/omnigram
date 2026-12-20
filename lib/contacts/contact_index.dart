import 'dart:convert';
import 'dart:typed_data';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:matrix/matrix.dart';

import 'contact_book.dart';
import 'contact_merges.dart';
import 'contact_names.dart';

/// Die Netze, aus denen Chats kommen. Die Bridges auf dem eigenen Server
/// legen für jede Person einen „Ghost“ an, dessen Matrix-ID mit dem Netz
/// beginnt (@whatsapp_…, @signal_…); alles andere ist ein normaler
/// Matrix-Nutzer.
enum ChatNetwork {
  whatsapp('WhatsApp', 'whatsapp'),
  signal('Signal', 'signal'),
  telegram('Telegram', 'telegram'),
  discord('Discord', 'discord'),
  steam('Steam', 'steam'),
  teamspeak('TeamSpeak', 'teamspeak'),
  googleChat('Google Chat', 'googlechat'),
  email('E-Mail', 'email'),
  zuhause('Zuhause', 'zuhause'),
  // Messenger: Sitzungen von Claude Code (mautrix-claudecode), ein Ghost je
  // Sitzung (@claudecode_<uuid>); das Logo ist das von „An Claude“.
  claudeCode('Claude Code', 'claudecode', logo: 'claude'),
  // Messenger: Spieltisch von D&D Studio (mautrix-dndstudio), Ghosts für
  // Spielleitung und NPCs (@dndstudio_gm, @dndstudio_npc_<slug>).
  dndStudio('D&D Studio', 'dndstudio'),
  matrix('Matrix', null);

  final String label;

  /// Anfang der Ghost-IDs (`@<prefix>_…`), für Matrix keiner.
  final String? _prefix;

  /// Name des Logos unter assets/networks/, meist gleich [_prefix].
  final String? _logo;

  const ChatNetwork(this.label, this._prefix, {String? logo})
    : _logo = logo ?? _prefix;

  /// Name in der Oberfläche: übersetzt, wo er kein Eigenname ist. [label]
  /// bleibt der feste Name (Logs, Adressbuch).
  String displayName(L10n l10n) => switch (this) {
    email => l10n.networkEmail,
    zuhause => l10n.networkHome,
    _ => label,
  };

  /// Anfang der Ghost-IDs ohne `@` und `_` („whatsapp“), für Matrix null.
  String? get ghostPrefix => _prefix;

  /// Logo unter assets/networks/, für Matrix keins.
  String? get logoAsset => _logo == null ? null : 'assets/networks/$_logo.png';

  /// Chats, die keine Person sind: Jede Claude-Code-Sitzung hat ihren eigenen
  /// Ghost, und alle Sitzungen eines Projekts heißen gleich („Claude ·
  /// messenger“). Sie bleiben einzelne Räume ohne Person, werden also weder
  /// zusammengeführt noch zum Zusammenführen vorgeschlagen.
  /// Messenger: ebenso D&D Studio, dessen Ghosts (Spielleitung, NPCs) keine
  /// Personen sind.
  bool get isSessionNetwork => this == claudeCode || this == dndStudio;

  static ChatNetwork ofUserId(String userId) {
    for (final network in values) {
      final prefix = network._prefix;
      if (prefix != null && userId.startsWith('@${prefix}_')) return network;
    }
    return matrix;
  }
}

/// Das Netz eines Raums: das des Gegenübers, sonst das des ersten Ghosts
/// unter den Mitgliedern; null für reine Matrix-Räume.
///
/// Messenger: Räume mit Namen (etwa die Mail-Gruppen von matrimail)
/// bekommen vom Server keine Heroes; dann zählen die geladenen Mitglieder,
/// wie bei `isEmailRoom`. Sonst hieß der Kanal einer Mail-Gruppe „Matrix“.
ChatNetwork? roomNetwork(Room room) {
  final ids = [?room.directChatMatrixID, ...?room.summary.mHeroes];
  for (final id in ids) {
    final network = ChatNetwork.ofUserId(id);
    if (network != ChatNetwork.matrix) return network;
  }
  for (final member in room.getParticipants()) {
    final network = ChatNetwork.ofUserId(member.id);
    if (network != ChatNetwork.matrix) return network;
  }
  return null;
}

final _whatsappPhone = RegExp(r'^@whatsapp_(\d+):');
final _phoneInText = RegExp(r'\+?\d[\d \-/().]{5,}\d');
final _networkSuffix = RegExp(
  r'\s*\((WA|WhatsApp|Signal|Discord|Google Chat)\)$',
  caseSensitive: false,
);

/// Macht aus einer Nummer, wie sie im Adressbuch steht, nur noch Ziffern mit
/// Ländervorwahl („0157 123“ → „49157123“, „0043 …“ → „43…“), damit sie sich
/// mit den Nummern aus den Ghost-IDs vergleichen lässt. Null bei allem, was
/// zu kurz für eine Telefonnummer ist.
String? normalizePhone(String number) {
  var n = number.replaceAll('(0)', '').replaceAll(RegExp(r'[\s\-()/.]'), '');
  if (n.startsWith('00')) {
    n = '+${n.substring(2)}';
  } else if (n.startsWith('0')) {
    n = '+49${n.substring(1)}';
  }
  final digits = n.replaceAll(RegExp(r'\D'), '');
  return digits.length < 6 ? null : digits;
}

/// Der Name ohne den Zusatz, den die Bridges anhängen („Anna (WA)“ → „Anna“).
String stripNetworkSuffix(String name) =>
    name.replaceFirst(_networkSuffix, '').trim();

/// Schlüssel für den Namensvergleich: ohne Netz-Zusatz, klein, Umlaute
/// gefaltet („Müller“, „Mueller“ und „Muller“ werden „muller“), ohne
/// Satzzeichen, Leerzeichen zusammengezogen. Steht als `ab:<Schlüssel>` auch
/// in den Account-Daten, darf sich also nicht leichtfertig ändern.
String contactNameKey(String name) {
  var key = stripNetworkSuffix(name).toLowerCase();
  const folds = {
    'ä': 'a', 'ae': 'a', 'ö': 'o', 'oe': 'o', 'ü': 'u', 'ue': 'u', //
    'ß': 'ss', 'é': 'e', 'è': 'e', 'ê': 'e', 'á': 'a', 'à': 'a', //
    'ó': 'o', 'ò': 'o', 'í': 'i', 'ñ': 'n', 'ç': 'c',
  };
  folds.forEach((from, to) => key = key.replaceAll(from, to));
  return key.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
}

/// Sortierschlüssel, der Umlaute wie im Telefonbuch einordnet.
String contactSortKey(String name) => name
    .toLowerCase()
    .replaceAll('ä', 'a')
    .replaceAll('ö', 'o')
    .replaceAll('ü', 'u')
    .replaceAll('ß', 'ss');

/// Kehrt mautrix' `id.EncodeUserLocalpart` um: `_x` ist ein Großbuchstabe,
/// `__` ein Unterstrich, `=hh` ein Byte in Hex, alles andere steht für sich.
/// Null, wenn [encoded] so nicht entstanden sein kann.
String? decodeUserLocalpart(String encoded) {
  final bytes = <int>[];
  for (var i = 0; i < encoded.length; i++) {
    final c = encoded.codeUnitAt(i);
    if (c == 0x5f) {
      if (i + 1 >= encoded.length) return null;
      final next = encoded.codeUnitAt(++i);
      if (next == 0x5f) {
        bytes.add(0x5f);
      } else if (next >= 0x61 && next <= 0x7a) {
        bytes.add(next - 0x20);
      } else {
        return null;
      }
    } else if (c == 0x3d) {
      if (i + 2 >= encoded.length) return null;
      final value = int.tryParse(encoded.substring(i + 1, i + 3), radix: 16);
      if (value == null) return null;
      bytes.add(value);
      i += 2;
    } else if (c > 0x7f) {
      return null;
    } else {
      bytes.add(c);
    }
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}

/// Die Adresse hinter einem Ghost der Mail-Bridge, klein geschrieben, sonst
/// null. matrimail nennt den Ghost einer Adresse `email:<Adresse>` und legt
/// ihn nach der Vorlage `email_{{.}}` an, kodiert wie [decodeUserLocalpart]
/// (`@email_email=3aanna=40x.de:server` ist anna@x.de).
String? emailOfGhost(String userId) {
  final localpart = userId.localpart;
  if (localpart == null || !localpart.startsWith('email_')) return null;
  final id = decodeUserLocalpart(localpart.substring('email_'.length));
  if (id == null || !id.startsWith('email:')) return null;
  final address = id.substring('email:'.length).trim().toLowerCase();
  return address.contains('@') ? address : null;
}

/// Ob der Ghost [userId] eine Sammeladresse der Mail-Bridge ist
/// (GitHub-, Forge- und andere Benachrichtigungen, no-reply). matrimail
/// bildet für Absender hinter einer Sammeladresse den Ghost aus Adresse und
/// Name (`notifications@github.com#marvin-seith`, pkg/email/collective.go im
/// Patch „kontakte“); Adressen ohne Namen erkennt das Muster des
/// Local-Parts wie dort. Auf solche Mails kann man nicht antworten.
bool isCollectiveMailGhost(String userId) {
  final address = emailOfGhost(userId);
  if (address == null) return false;
  if (address.contains('#')) return true;
  final at = address.lastIndexOf('@');
  final local = address.substring(0, at);
  final domain = address.substring(at + 1);
  if (domain.startsWith('noreply.') || domain.startsWith('no-reply.')) {
    return true;
  }
  return _collectiveLocalPart.hasMatch(local);
}

final _collectiveLocalPart = RegExp(
  r'(^|[-_.+])(no-?reply|do-?not-?reply|dont-?reply|notifications?|notify|'
  r'alerts?|mailer-daemon|bounces?)([-_.+]|$)',
);

/// Die Adressen aus dem Adressbuch, klein und ohne Doppelte, zu denen es noch
/// keinen Mail-Chat gibt (für „E-Mail an …“ im Kanal-Menü).
List<String> addressesWithoutEmailChat(
  Iterable<String> entryEmails,
  Iterable<String> chatUserIds,
) {
  final chatted = {for (final id in chatUserIds) ?emailOfGhost(id)};
  return {
    for (final email in entryEmails) email.trim().toLowerCase(),
  }.where((e) => e.contains('@') && !chatted.contains(e)).toList();
}

/// Das Gegenüber eines Einzelchats, ohne Bridge-Bot. Bridges markieren ihre
/// Einzelchats nicht immer als m.direct, daher zählt auch ein Raum mit genau
/// einem anderen Mitglied (plus Bot).
String? directChatPartner(Room room) {
  if (room.isSpace || isTeamSpeakChannel(room)) return null;
  final me = room.client.userID;
  final direct = room.directChatMatrixID;
  if (direct != null && direct != me && !isBridgeBot(direct)) {
    return _namedForSomethingElse(room, direct) ? null : direct;
  }
  var members = room.summary.mHeroes ?? const <String>[];
  if (members.isEmpty) {
    members = room
        .getParticipants(const [Membership.join])
        .map((u) => u.id)
        .toList();
  }
  final others = members
      .where((id) => id.isNotEmpty && id != me && !isBridgeBot(id))
      .toList();
  if (others.length != 1) return null;
  final bots = members.where(isBridgeBot).length;
  final joined = room.summary.mJoinedMemberCount ?? 0;
  if (joined - bots > 2) return null;
  return _namedForSomethingElse(room, others.single) ? null : others.single;
}

/// Messenger: Ein Raum mit eigenem Namen, der mit dem Gegenüber nichts zu tun
/// hat, ist kein Einzelchat, auch wenn außer einem selbst nur eine Person
/// drin ist. So der Chat eines Google-Meet-Termins („F&E Förderung … -
/// 9. Dez.“), den Google Chat als Einzelchat führt; er hing sonst als Kanal
/// an der Person. Einzelchats der Bridges tragen keinen Namen oder den des
/// Gegenübers (Anzeigename, Nummer, Mail-Adresse). Ist der Anzeigename nicht
/// geladen, bleibt es beim Einzelchat.
bool _namedForSomethingElse(Room room, String partner) {
  final name = contactNameKey(room.name);
  if (name.isEmpty) return false;
  final displayName = room
      .getState(EventTypes.RoomMember, partner)
      ?.content
      .tryGet<String>('displayname');
  final email = emailOfGhost(partner);
  if (displayName == null && email == null) return false;
  for (final other in [?displayName, ?email]) {
    final key = contactNameKey(other);
    if (key.isEmpty) continue;
    if (name == key || name.contains(key) || key.contains(name)) return false;
  }
  return true;
}

/// Die Telefonnummer (nur Ziffern, mit Ländervorwahl) des Gegenübers, soweit
/// die Bridge sie verrät: WhatsApp in der Ghost-ID, Signal im Raumthema
/// (Bridge-Option number_in_topic).
String? chatPhoneDigits(Room room, String userId) {
  final whatsapp = _whatsappPhone.firstMatch(userId);
  if (whatsapp != null) return whatsapp.group(1);
  if (ChatNetwork.ofUserId(userId) == ChatNetwork.signal) {
    final match = _phoneInText.firstMatch(room.topic);
    if (match != null) return normalizePhone(match.group(0)!);
  }
  return null;
}

/// Die Nummer für den Anruf-Knopf im Chat, null wenn keine bekannt ist.
String? directChatPhoneDigits(Room room) {
  final partner = directChatPartner(room);
  return partner == null ? null : chatPhoneDigits(room, partner);
}

/// Ein Einzelchat mit einer Person in einem Netz.
class ContactChat {
  final ChatNetwork network;
  final Room room;
  final String userId;
  final String name;
  final Uri? avatarUrl;
  final String? phoneDigits;

  const ContactChat({
    required this.network,
    required this.room,
    required this.userId,
    required this.name,
    this.avatarUrl,
    this.phoneDigits,
  });

  static ContactChat? fromRoom(Room room) {
    final partner = directChatPartner(room);
    if (partner == null) return null;
    final network = ChatNetwork.ofUserId(partner);
    // Messenger: eine Claude-Code-Sitzung ist keine Person, siehe
    // [ChatNetwork.isSessionNetwork].
    if (network.isSessionNetwork) return null;
    final user = room.getState(EventTypes.RoomMember, partner)?.asUser(room);
    final name = stripNetworkSuffix(
      user?.displayName ?? room.getNetworkDisplayName(),
    );
    return ContactChat(
      network: network,
      room: room,
      userId: partner,
      name: name.isEmpty ? partner : name,
      avatarUrl: user?.avatarUrl ?? room.avatar,
      phoneDigits: chatPhoneDigits(room, partner),
    );
  }
}

/// Eine Person: ein Eintrag aus dem Adressbuch mit den Chats, die zu ihr
/// passen, oder ein Chat-Gegenüber ohne Adressbuch-Eintrag (Discord- und
/// Google-Chat-Freunde haben meist keinen).
/// Jemand in einem Netz, mit dem es noch keinen Chat gibt (ein Steam-Freund).
/// Er ist eine Person wie die mit Chat und lässt sich zusammenführen; der
/// Schlüssel ist die Matrix-ID, die sein Ghost bekommt, also dieselbe wie
/// später die des Chats.
class PendingContact {
  final String userId;
  final String name;
  final ChatNetwork network;

  const PendingContact(this.userId, this.name, this.network);
}

class ContactPerson {
  /// Der Name aus dem Adressbuch oder dem Netz.
  final String originalName;

  /// Messenger (Umbenennen): der selbst vergebene Name, siehe [ContactNames].
  String? get customName => _customName;
  String? _customName;

  String get name => _customName ?? originalName;

  final ContactBookEntry? entry;
  final List<ContactPhone> phones;
  final List<ContactChat> chats = [];
  final List<PendingContact> pending = [];
  String get sortKey => _sortKey;
  String _sortKey;

  ContactPerson._(this.originalName, this.entry, this.phones)
    : _sortKey = contactSortKey(originalName);

  void _rename(String? name) {
    _customName = name;
    _sortKey = contactSortKey(this.name);
  }

  /// [unnamed] ist der Name für einen Eintrag ohne Namen, Nummer und
  /// Adresse (in der Sprache der App, vom Aufrufer mit Context).
  factory ContactPerson.fromEntry(
    ContactBookEntry entry, [
    String unnamed = '',
  ]) {
    final name = entry.displayName.trim().isNotEmpty
        ? entry.displayName.trim()
        : entry.phones.isNotEmpty
        ? entry.phones.first.value
        : entry.emails.isNotEmpty
        ? entry.emails.first
        : unnamed;
    return ContactPerson._(name, entry, List.of(entry.phones));
  }

  factory ContactPerson.fromChat(ContactChat chat) =>
      ContactPerson._(chat.name, null, []);

  factory ContactPerson.fromPending(PendingContact contact) =>
      ContactPerson._(contact.name, null, []);

  Uint8List? get thumbnail => entry?.thumbnail;

  /// Messenger (Geburtstag): hat die Person heute ([now], sonst jetzt)
  /// Geburtstag laut Adressbuch?
  bool hasBirthdayToday([DateTime? now]) =>
      entry?.birthday?.isOn(now ?? DateTime.now()) ?? false;

  /// Adressen aus dem Adressbuch ohne Mail-Chat, siehe [addressesWithoutEmailChat].
  List<String> get emailsWithoutChat => addressesWithoutEmailChat(
    entry?.emails ?? const <String>[],
    chats.map((c) => c.userId),
  );

  /// Das Profilbild aus einem der Chats, wenn das Adressbuch keins hat.
  Uri? get avatarUrl => chats
      .map((c) => c.avatarUrl)
      .firstWhere((u) => u != null, orElse: () => null);

  /// Die Netze in fester Reihenfolge, jedes nur einmal.
  List<ChatNetwork> get networks => ChatNetwork.values
      .where((n) => chats.any((c) => c.network == n))
      .toList();

  /// Schlüssel für die Account-Daten: `ab:<Name>` für den Adressbuch-Eintrag
  /// und die Matrix-IDs aller Chats (siehe ContactMerges).
  Set<String> get keys => {
    if (entry != null) 'ab:${contactNameKey(entry!.displayName)}',
    for (final chat in chats) chat.userId,
    for (final contact in pending) contact.userId,
  };

  /// Die Namen, unter denen die Person vorkommt, für die Vorschläge.
  Set<String> get nameKeys => {
    if (entry != null) contactNameKey(entry!.displayName),
    for (final chat in chats) contactNameKey(chat.name),
    for (final contact in pending) contactNameKey(contact.name),
  }..remove('');

  void _addChat(ContactChat chat) {
    if (chats.any((c) => c.room.id == chat.room.id)) return;
    chats.add(chat);
    chats.sort((a, b) => a.network.index.compareTo(b.network.index));
    final digits = chat.phoneDigits;
    if (digits != null &&
        !phones.any((p) => normalizePhone(p.value) == digits)) {
      phones.add(ContactPhone(label: chat.network.label, value: '+$digits'));
    }
  }

  bool matches(String query) {
    if (query.isEmpty) return true;
    final key = contactSortKey(query);
    if (sortKey.contains(key)) return true;
    // Umbenannte findet man auch unter dem ursprünglichen Namen.
    if (_customName != null && contactSortKey(originalName).contains(key)) {
      return true;
    }
    final digits = query.replaceAll(RegExp(r'\D'), '');
    if (digits.length >= 3) {
      return phones.any(
        (p) => p.value.replaceAll(RegExp(r'\D'), '').contains(digits),
      );
    }
    return false;
  }
}

/// Die Liste der Personen und die Vorschläge, wer dieselbe Person sein
/// könnte (gleicher Name, aber kein sicherer Beweis).
class ContactIndex {
  final List<ContactPerson> people;
  final List<List<ContactPerson>> suggestions;

  const ContactIndex(this.people, this.suggestions);
}

final _discordUser = RegExp(r'discord(?:app)?\.com/users/(\d+)');

/// Was ein Adressbuch-Eintrag über Chats verrät: Matrix-IDs aus dem Link
/// „Messenger“ (matrix:u/…) oder einem matrix.to-Link, Discord-Kennungen aus
/// dem Profil, Nummern aus den WhatsApp- und Signal-Profilen. Genau das
/// schreibt die App beim Ergänzen hinein, so halten Zusammenführungen über
/// iCloud auf allen Geräten.
({Set<String> userIds, Set<String> localparts, Set<String> phones}) _entryLinks(
  ContactBookEntry entry,
) {
  final userIds = <String>{};
  final localparts = <String>{};
  final phones = <String>{
    for (final phone in entry.phones) ?normalizePhone(phone.value),
  };
  for (final url in entry.urls) {
    final userId = _userIdOfLink(url.value);
    if (userId != null) userIds.add(userId);
  }
  for (final profile in entry.socialProfiles) {
    switch (profile.service.toLowerCase()) {
      case 'matrix':
        if (profile.username.isValidMatrixIdStrict()) {
          userIds.add(profile.username);
        }
        final userId = _userIdOfLink(profile.url);
        if (userId != null) userIds.add(userId);
      case 'whatsapp' || 'signal' || 'telegram':
        final digits =
            normalizePhone(profile.username) ?? normalizePhone(profile.url);
        if (digits != null) phones.add(digits);
      case 'discord':
        final id = _discordUser.firstMatch(profile.url)?.group(1);
        if (id != null) localparts.add('discord_$id');
    }
  }
  return (userIds: userIds, localparts: localparts, phones: phones);
}

String? _userIdOfLink(String link) {
  String? id;
  if (link.startsWith('matrix:u/')) {
    id = '@${link.substring('matrix:u/'.length).split('?').first}';
  } else if (link.startsWith('https://matrix.to/#/@')) {
    id = link.substring('https://matrix.to/#/'.length).split('?').first;
  }
  if (id == null) return null;
  id = Uri.decodeComponent(id);
  return id.isValidMatrixIdStrict() ? id : null;
}

/// Union-Find über Adressbuch-Einträge und Chat-Gegenüber. Zwei Teile mit je
/// einem eigenen Adressbuch-Eintrag werden nie verbunden: doppelte Einträge
/// zusammenzulegen ist Sache der Kontakte-App.
///
/// Messenger (Trennen): Teile, zwischen denen ein abgelehntes Paar liegt
/// ([ContactMerges.rejected]), werden auch nie verbunden, weder über eine
/// Nummer noch über das Adressbuch oder eine Gruppe.
class _Groups {
  final ContactMerges merges;
  final _parent = <int>[];
  final _entry = <ContactBookEntry?>[];

  /// Schlüssel (wie [ContactPerson.keys]) je Wurzel.
  final _keys = <Set<String>>[];

  _Groups([this.merges = ContactMerges.empty]);

  int add(ContactBookEntry? entry, String? key) {
    _parent.add(_parent.length);
    _entry.add(entry);
    _keys.add({?key});
    return _parent.length - 1;
  }

  int find(int x) {
    while (_parent[x] != x) {
      _parent[x] = _parent[_parent[x]];
      x = _parent[x];
    }
    return x;
  }

  void union(int a, int b) {
    a = find(a);
    b = find(b);
    if (a == b) return;
    if (_entry[a] != null && _entry[b] != null) return;
    if (merges.isRejected(_keys[a], _keys[b])) return;
    if (_entry[b] != null) {
      _parent[a] = b;
      _keys[b].addAll(_keys[a]);
    } else {
      _parent[b] = a;
      _keys[a].addAll(_keys[b]);
    }
  }
}

/// Führt Adressbuch und Einzelchats aus allen Netzen zu einer Liste von
/// Personen zusammen.
///
/// Von selbst nur bei sicheren Beweisen: dieselbe Telefonnummer, oder der
/// Adressbuch-Eintrag trägt schon einen Verweis auf den Matrix-Nutzer (siehe
/// [_entryLinks]). Dazu kommen die von Hand bestätigten Gruppen aus
/// [merges]. Gleiche Namen allein reichen nicht, „Anna“ gibt es oft; sie
/// werden zu Vorschlägen, die man bestätigt oder ablehnt.
///
/// [unnamed]: Name für Adressbuch-Einträge ganz ohne Namen, Nummer und
/// Adresse (`L10n.contactsUnnamed`). Zu sehen sind solche Einträge nur in der
/// Kontaktliste; wer ohne Context baut (Index der Chats, Siri, MCP), lässt
/// ihn leer.
ContactIndex buildContactIndex(
  Client client,
  List<ContactBookEntry> book, [
  ContactMerges merges = ContactMerges.empty,
  List<PendingContact> pending = const [],
  String unnamed = '',
]) {
  final groups = _Groups(merges);
  final entryNodes = <int>[];
  final byPhone = <String, int>{};
  final byUserId = <String, int>{};
  final byLocalpart = <String, int>{};
  final byAbKey = <String, int>{};
  final byEmail = <String, int>{};

  for (final entry in book) {
    final abKey = contactNameKey(entry.displayName);
    final node = groups.add(entry, abKey.isEmpty ? null : 'ab:$abKey');
    entryNodes.add(node);
    final links = _entryLinks(entry);
    for (final digits in links.phones) {
      byPhone.putIfAbsent(digits, () => node);
    }
    for (final userId in links.userIds) {
      byUserId.putIfAbsent(userId, () => node);
    }
    for (final localpart in links.localparts) {
      byLocalpart.putIfAbsent(localpart, () => node);
    }
    for (final email in entry.emails) {
      final address = email.trim().toLowerCase();
      if (address.contains('@')) byEmail.putIfAbsent(address, () => node);
    }
    final key = contactNameKey(entry.displayName);
    if (key.isNotEmpty) byAbKey.putIfAbsent('ab:$key', () => node);
  }

  // Ein Knoten je Gegenüber; mehrere Räume mit demselben Ghost sind eine
  // Person.
  final chatNodes = <String, int>{};
  final chatsOf = <int, List<ContactChat>>{};
  final chats = client.rooms
      .where((room) => room.membership == Membership.join)
      .map(ContactChat.fromRoom)
      .whereType<ContactChat>();
  for (final chat in chats) {
    final node = chatNodes.putIfAbsent(
      chat.userId,
      () => groups.add(null, chat.userId),
    );
    (chatsOf[node] ??= []).add(chat);
  }

  // Kontakte ohne Chat (Steam-Freunde): eigene Knoten, wenn es den Chat
  // nicht doch schon gibt.
  final pendingNodes = <String, int>{};
  final pendingOf = <int, PendingContact>{};
  for (final contact in pending) {
    if (chatNodes.containsKey(contact.userId) ||
        pendingNodes.containsKey(contact.userId)) {
      continue;
    }
    final node = groups.add(null, contact.userId);
    pendingNodes[contact.userId] = node;
    pendingOf[node] = contact;
  }

  // 1. Verweise aus dem Adressbuch, auch die Mail-Adresse eines Mail-Chats.
  chatNodes.forEach((userId, node) {
    final target =
        byUserId[userId] ??
        byLocalpart[userId.localpart] ??
        byEmail[emailOfGhost(userId)];
    if (target != null) groups.union(target, node);
  });
  // 2. Telefonnummern, auch zwischen Chats (WhatsApp und Signal mit derselben
  // Nummer).
  chatsOf.forEach((node, list) {
    for (final digits in list.map((c) => c.phoneDigits).nonNulls) {
      final target = byPhone.putIfAbsent(digits, () => node);
      groups.union(target, node);
    }
  });
  // 3. Von Hand bestätigte Gruppen.
  for (final group in merges.groups) {
    final nodes = group
        .map(
          (key) => key.startsWith('ab:')
              ? byAbKey[key]
              : chatNodes[key] ?? pendingNodes[key],
        )
        .nonNulls
        .toList();
    for (final node in nodes.skip(1)) {
      groups.union(nodes.first, node);
    }
  }

  final persons = <int, ContactPerson>{};
  for (var i = 0; i < book.length; i++) {
    persons[groups.find(entryNodes[i])] = ContactPerson.fromEntry(
      book[i],
      unnamed,
    );
  }
  chatsOf.forEach((node, list) {
    final person = persons[groups.find(node)] ??= ContactPerson.fromChat(
      list.first,
    );
    list.forEach(person._addChat);
  });
  pendingOf.forEach((node, contact) {
    final person = persons[groups.find(node)] ??= ContactPerson.fromPending(
      contact,
    );
    person.pending.add(contact);
  });
  final names = ContactNames.of(client);
  if (names.names.isNotEmpty) {
    for (final person in persons.values) {
      person._rename(names.nameOf(person.keys));
    }
  }

  final people = persons.values.toList()
    ..sort((a, b) => a.sortKey.compareTo(b.sortKey));
  return ContactIndex(people, _suggestions(people, merges));
}

/// Personen mit gleichem Namen als Vorschlag. Höchstens ein Adressbuch-Eintrag
/// je Vorschlag, keine abgelehnten Paare, jede Person nur in einem Vorschlag.
List<List<ContactPerson>> _suggestions(
  List<ContactPerson> people,
  ContactMerges merges,
) {
  final byName = <String, List<ContactPerson>>{};
  for (final person in people) {
    for (final key in person.nameKeys) {
      (byName[key] ??= []).add(person);
    }
  }
  final used = <ContactPerson>{};
  final suggestions = <List<ContactPerson>>[];
  for (final candidates in byName.values) {
    if (candidates.length < 2) continue;
    final clusters = <List<ContactPerson>>[];
    for (final person in candidates) {
      if (used.contains(person)) continue;
      final cluster = clusters.firstWhere(
        (c) =>
            !(person.entry != null && c.any((p) => p.entry != null)) &&
            !c.any((p) => merges.isRejected(p.keys, person.keys)),
        orElse: () {
          final c = <ContactPerson>[];
          clusters.add(c);
          return c;
        },
      );
      cluster.add(person);
    }
    for (final cluster in clusters.where((c) => c.length > 1)) {
      used.addAll(cluster);
      suggestions.add(cluster);
    }
  }
  suggestions.sort((a, b) => a.first.sortKey.compareTo(b.first.sortKey));
  return suggestions;
}

/// Was die App über die Chats einer Person ins Adressbuch schreiben würde,
/// ohne das, was der Eintrag schon hat. Ohne Eintrag alles, samt Name.
final _phoneLikeName = RegExp(r'^\+?[\d\s\-/().]{6,}$');

ContactAddition addressBookAddition(ContactPerson person) {
  final entry = person.entry;
  final phones = <String>[];
  final profiles = <ContactSocialProfile>[];
  final urls = <ContactUrl>[];
  final seen = <String>{};
  for (final chat in person.chats) {
    if (!seen.add(chat.userId)) continue;
    final digits = chat.phoneDigits;
    final localpart = chat.userId.localpart ?? '';
    final profile = switch (chat.network) {
      ChatNetwork.whatsapp when digits != null => ContactSocialProfile(
        service: 'WhatsApp',
        username: '+$digits',
        url: 'https://wa.me/$digits',
      ),
      ChatNetwork.signal when digits != null => ContactSocialProfile(
        service: 'Signal',
        username: '+$digits',
        url: 'https://signal.me/#p/+$digits',
      ),
      ChatNetwork.discord => ContactSocialProfile(
        service: 'Discord',
        username: chat.name,
        url:
            'https://discord.com/users/${localpart.replaceFirst('discord_', '')}',
      ),
      ChatNetwork.steam => ContactSocialProfile(
        service: 'Steam',
        username: chat.name,
      ),
      ChatNetwork.teamspeak => ContactSocialProfile(
        service: 'TeamSpeak',
        username: chat.name,
      ),
      ChatNetwork.googleChat => ContactSocialProfile(
        service: 'Google Chat',
        username: chat.name,
      ),
      ChatNetwork.matrix => ContactSocialProfile(
        service: 'Matrix',
        username: chat.userId,
        url: 'https://matrix.to/#/${chat.userId}',
      ),
      _ => null,
    };
    if (chat.network == ChatNetwork.whatsapp &&
        digits != null &&
        !phones.contains('+$digits') &&
        !(entry?.phones.any((p) => normalizePhone(p.value) == digits) ??
            false)) {
      phones.add('+$digits');
    }
    if (profile != null && !_hasProfile(entry, profile)) profiles.add(profile);
    final link = 'matrix:u/${chat.userId.substring(1)}?action=chat';
    if (!(entry?.urls.any((u) => _userIdOfLink(u.value) == chat.userId) ??
        false)) {
      urls.add(
        ContactUrl(
          label: 'Messenger',
          value: link,
          description: 'Link zum ${chat.network.label}-Chat in Messenger',
        ),
      );
    }
  }
  // Heißt die Person nur wie ihre Nummer (WhatsApp ohne Namen, Chats über
  // die anonyme LID ohne Nummer im Konto), wird die Nummer zur Telefonnummer
  // und der Kontakt bleibt ohne Namen; das Adressbuch zeigt dann die Nummer.
  final nameDigits = _phoneLikeName.hasMatch(person.originalName.trim())
      ? normalizePhone(person.originalName)
      : null;
  if (nameDigits != null) {
    if (!phones.contains('+$nameDigits') &&
        !(entry?.phones.any((p) => normalizePhone(p.value) == nameDigits) ??
            false)) {
      phones.add('+$nameDigits');
    }
    if (person.chats.any((c) => c.network == ChatNetwork.whatsapp)) {
      final profile = ContactSocialProfile(
        service: 'WhatsApp',
        username: '+$nameDigits',
        url: 'https://wa.me/$nameDigits',
      );
      if (!profiles.any((p) => p.service == 'WhatsApp') &&
          !_hasProfile(entry, profile)) {
        profiles.add(profile);
      }
    }
  }
  final parts = person.name.trim().split(RegExp(r'\s+'));
  // Nur die Nummer als Name, auch kein eigener: der Kontakt bleibt ohne.
  final nameless = nameDigits != null && person.customName == null;
  return ContactAddition(
    givenName: nameless && entry == null
        ? ''
        : entry != null || parts.length < 2
        ? person.name
        : parts.sublist(0, parts.length - 1).join(' '),
    familyName: nameless || entry != null || parts.length < 2 ? '' : parts.last,
    phones: phones,
    socialProfiles: profiles,
    urls: urls,
  );
}

bool _hasProfile(ContactBookEntry? entry, ContactSocialProfile profile) =>
    entry?.socialProfiles.any(
      (p) =>
          p.service.toLowerCase() == profile.service.toLowerCase() &&
          ((profile.url.isNotEmpty && p.url == profile.url) ||
              p.username.toLowerCase() == profile.username.toLowerCase()),
    ) ??
    false;

/// Der Einzelchat mit einem Nutzer, auch wenn die Bridge ihn nicht als
/// m.direct markiert hat. Für die Links „Messenger“ aus dem Adressbuch.
Room? findDirectChat(Client client, String userId) {
  final direct = client.getDirectChatFromUserId(UserId(userId));
  if (direct != null) return client.getRoomById(direct);
  for (final room in client.rooms) {
    if (room.membership == Membership.join &&
        directChatPartner(room) == userId) {
      return room;
    }
  }
  return null;
}
