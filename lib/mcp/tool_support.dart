import 'dart:io';

import 'package:fluffychat/contacts/contact_book.dart';
import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/contact_merges.dart';
import 'package:fluffychat/contacts/steam_friends.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_file_extension.dart';
import 'package:fluffychat/utils/other_party_can_receive.dart';
import 'package:flutter/foundation.dart';
import 'package:matrix/matrix.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import 'chat_media.dart';
import 'mcp_protocol.dart';

/// Was jedes Werkzeug beim Aufruf bekommt.
class ToolContext {
  final Client client;

  /// Deutsche Raumnamen und Platzhalter wie in der App.
  final MatrixLocalizations i18n;

  /// Englische Texte: Fehler und Gründe aus der App, die Claude liest.
  final L10n l10n;

  const ToolContext(this.client, this.i18n, this.l10n);
}

typedef ToolHandler =
    Future<McpToolResult> Function(ToolContext context, ToolArgs args);

/// Ein Werkzeug samt dem, was es tut. So gibt es keine Beschreibung ohne
/// Umsetzung.
class ToolEntry {
  final McpTool tool;
  final ToolHandler run;

  const ToolEntry(this.tool, this.run);
}

/// Liest nur.
const readOnlyTool = {
  'readOnlyHint': true,
  'destructiveHint': false,
  'openWorldHint': false,
};

/// Ändert nur die eigene Ansicht; andere merken nichts.
const privateTool = {
  'readOnlyHint': false,
  'destructiveHint': false,
  'idempotentHint': true,
  'openWorldHint': false,
};

/// Andere sehen das Ergebnis.
const visibleTool = {
  'readOnlyHint': false,
  'destructiveHint': false,
  'idempotentHint': false,
  'openWorldHint': true,
};

/// Löscht, entfernt oder sperrt; lässt sich nicht oder schwer zurückholen.
const destructiveTool = {
  'readOnlyHint': false,
  'destructiveHint': true,
  'idempotentHint': false,
  'openWorldHint': true,
};

/// Baut das JSON-Schema eines Werkzeugs.
Map<String, Object?> schema(
  Map<String, Object?> properties, [
  List<String> required = const [],
]) => {
  'type': 'object',
  'properties': properties,
  if (required.isNotEmpty) 'required': required,
};

Map<String, Object?> stringArg(String description, {List<String>? values}) => {
  'type': 'string',
  'description': description,
  'enum': ?values,
};

Map<String, Object?> boolArg(String description) => {
  'type': 'boolean',
  'description': description,
};

Map<String, Object?> intArg(String description, {int? min, int? max}) => {
  'type': 'integer',
  'description': description,
  'minimum': ?min,
  'maximum': ?max,
};

Map<String, Object?> listArg(String description) => {
  'type': 'array',
  'items': {'type': 'string'},
  'description': description,
};

final roomIdArg = stringArg('Room ID from list_chats or find_contact (!…).');
final eventIdArg = stringArg('event_id of the message from read_messages.');

/// Die Argumente eines Aufrufs, geprüft beim Lesen.
class ToolArgs {
  final Map<String, Object?> raw;

  const ToolArgs(this.raw);

  bool has(String key) => raw[key] != null;

  String string(String key) {
    final value = raw[key];
    if (value is! String || value.trim().isEmpty) {
      throw McpToolException('Missing required string argument "$key".');
    }
    return value;
  }

  String? optionalString(String key) {
    final value = raw[key];
    if (value == null) return null;
    if (value is! String) {
      throw McpToolException('Argument "$key" must be a string.');
    }
    return value;
  }

  bool? optionalBool(String key) {
    final value = raw[key];
    if (value == null) return null;
    if (value is! bool) {
      throw McpToolException('Argument "$key" must be a boolean.');
    }
    return value;
  }

  bool flag(String key) => optionalBool(key) ?? false;

  bool boolean(String key) =>
      optionalBool(key) ??
      (throw McpToolException('Missing required boolean argument "$key".'));

  int? optionalInt(String key) {
    final value = raw[key];
    if (value == null) return null;
    if (value is! num || value != value.roundToDouble()) {
      throw McpToolException('Argument "$key" must be an integer.');
    }
    return value.toInt();
  }

  double number(String key) {
    final value = raw[key];
    if (value is! num) {
      throw McpToolException('Missing required number argument "$key".');
    }
    return value.toDouble();
  }

  List<String> strings(String key) {
    final value = raw[key];
    if (value == null) return const [];
    if (value is! List || value.any((v) => v is! String || v.trim().isEmpty)) {
      throw McpToolException(
        'Argument "$key" must be a list of non-empty strings.',
      );
    }
    return {for (final v in value) (v as String).trim()}.toList();
  }

  List<String> requiredStrings(String key) {
    final list = strings(key);
    if (list.isEmpty) {
      throw McpToolException('"$key" must be a non-empty list of strings.');
    }
    return list;
  }

  /// Einer der Werte aus [values] (Name → Wert), null ohne Argument.
  T? choice<T>(String key, Map<String, T> values) {
    final value = optionalString(key);
    if (value == null) return null;
    if (!values.containsKey(value)) {
      throw McpToolException(
        'Argument "$key" must be one of: ${values.keys.join(', ')}.',
      );
    }
    return values[value];
  }
}

/// Der Raum aus [key]; wirft, wenn der Client ihn nicht kennt.
Room roomOf(ToolContext context, ToolArgs args, [String key = 'room_id']) =>
    roomById(context, args.string(key));

Room roomById(ToolContext context, String roomId) {
  final room = context.client.getRoomById(RoomId(roomId));
  if (room == null) {
    throw McpToolException(
      'Unknown room_id $roomId. Use list_chats or find_contact to get one.',
    );
  }
  return room;
}

/// Wie [roomOf], aber nur beigetretene Räume, samt allen Zuständen
/// (Rechte, Bridge-Info), die sonst erst beim Öffnen des Chats geladen
/// werden.
Future<Room> joinedRoomOf(
  ToolContext context,
  ToolArgs args, [
  String key = 'room_id',
]) => _joined(roomOf(context, args, key));

Future<Room> joinedRoomById(ToolContext context, String roomId) =>
    _joined(roomById(context, roomId));

Future<Room> _joined(Room room) async {
  if (room.membership != Membership.join) {
    throw McpToolException(
      'The user has not joined ${room.id} (membership: '
      '${room.membership.name}).',
    );
  }
  await room.postLoad();
  return room;
}

/// Wirft, wenn man in [room] nichts schreiben kann, wie das Eingabefeld.
void requireCanWrite(Room room) {
  if (!room.canSendDefaultMessages) {
    throw const McpToolException(
      'The user is not allowed to send messages in this room.',
    );
  }
  if (!room.otherPartyCanReceiveMessages) {
    throw const McpToolException(
      'Nobody else in this encrypted room has a device that can receive '
      'messages.',
    );
  }
}

void requireState(Room room, String type, String what) {
  if (!room.canChangeStateEvent(type)) {
    throw McpToolException('The user is not allowed to change $what here.');
  }
}

Future<Event> eventOf(Room room, String eventId) async {
  final event = await room.getEventById(EventId(eventId));
  if (event == null || (event.roomId != null && event.roomId != room.id)) {
    throw McpToolException('Event $eventId not found in this room.');
  }
  return event;
}

/// Prüft eine Matrix-ID (`@name:server`).
UserId userIdOf(String value) {
  final id = value.trim();
  if (!id.startsWith('@') || !id.isValidMatrixIdStrict()) {
    throw McpToolException(
      '"$value" is not a Matrix user ID (@name:server). Get user IDs from '
      'find_contact, get_chat or search_directory.',
    );
  }
  return UserId(id);
}

/// Die ID eines gesendeten Ereignisses; das SDK meldet einen Fehlschlag auch
/// als null.
String sentId(String? eventId) =>
    eventId ?? (throw const McpToolException('Sending failed.'));

/// Das Netz eines Raums aus dem, was geladen ist: Gegenüber, Heroes und
/// Mitglieder, sonst die Bridge-Info. Räume mit Namen haben keine Heroes,
/// deshalb reicht der Blick darauf nicht.
ChatNetwork networkOfRoom(Room room) {
  final partner = directChatPartner(room);
  if (partner != null) return ChatNetwork.ofUserId(partner);
  return roomNetwork(room) ?? bridgeInfoNetwork(room) ?? ChatNetwork.matrix;
}

/// Das Netz aus der Bridge-Info (`m.bridge`), etwa `whatsapp`, `signal` oder
/// `discordgo` unter `protocol.id`.
ChatNetwork? bridgeInfoNetwork(Room room) {
  for (final type in const ['m.bridge', 'uk.half-shot.bridge']) {
    for (final state
        in room.states[type]?.values ?? const <StrippedStateEvent>[]) {
      final protocol = state.content['protocol'];
      final id = protocol is Map ? protocol['id'] : null;
      if (id is! String) continue;
      for (final network in ChatNetwork.values) {
        final prefix = network.ghostPrefix;
        if (prefix != null && id.startsWith(prefix)) return network;
      }
    }
  }
  return null;
}

/// [networkOfRoom] für Aktionen, bei denen es stimmen muss: lädt vorher
/// Zustände und Mitglieder nach.
Future<ChatNetwork> resolveNetwork(Room room) async {
  await room.postLoad();
  final known = networkOfRoom(room);
  if (known != ChatNetwork.matrix) return known;
  final members = await room.requestParticipants(const [
    Membership.join,
    Membership.invite,
  ], true);
  for (final member in members) {
    final network = ChatNetwork.ofUserId(member.id);
    if (network != ChatNetwork.matrix) return network;
  }
  return ChatNetwork.matrix;
}

/// Namen für das Argument „network“: `whatsapp`, `signal`, …, `matrix`.
final networkArgValues = {
  for (final network in ChatNetwork.values)
    if (!network.isSessionNetwork) network.ghostPrefix ?? 'matrix': network,
};

/// Fehler der App als englischer Satz.
String errorText(ToolContext context, Object error) => switch (error) {
  final McpToolException e => e.message,
  final LocalizedError e => e.message(context.l10n),
  final MatrixException e => '${e.errcode}: ${e.errorMessage}',
  final e => '$e',
};

/// Führt [action] aus und macht aus jedem Fehler einen lesbaren.
Future<T> readable<T>(ToolContext context, Future<T> Function() action) async {
  try {
    return await action();
  } on McpToolException {
    rethrow;
  } catch (e) {
    throw McpToolException(errorText(context, e));
  }
}

/// Die Provisioning-API einer Bridge; tauscht der Test aus.
BridgeProvisioning Function(Client client, NetworkSpec spec) provisioningOf =
    provisioningFor;

/// Größte Datei, die ein Werkzeug von der Platte liest.
const _maxFileBytes = 200 * 1024 * 1024;

const filePathHint =
    'Absolute path of a file in the user\'s Downloads folder; other folders '
    'are refused, so copy other files there first.';

/// Der Ordner, aus dem Werkzeuge Dateien lesen; tauscht der Test aus.
Future<String> Function() uploadFolder = () async =>
    (await mediaDownloadFolder()).parent.path;

/// Liest die Datei [path] zum Hochladen. Auf dem Mac läuft die App in der
/// Sandbox und kommt nur an den Downloads-Ordner; sonst sagt der Fehler, was
/// zu tun ist.
Future<MatrixFile> readUploadFile(String path, {bool image = false}) async {
  if (!p.isAbsolute(path)) {
    throw McpToolException('"$path" is not an absolute path.');
  }
  final file = File(path);
  final List<int> bytes;
  try {
    // Nur Downloads, auch ohne Sandbox und über Links: Sonst ließen sich etwa
    // Schlüssel oder die Datenbank der App verschicken.
    final folder = await uploadFolder();
    if (!p.isWithin(folder, await file.resolveSymbolicLinks())) {
      throw McpToolException(
        '$path is not in the Downloads folder ($folder). Copy the file there '
        'first.',
      );
    }
    if (await file.length() > _maxFileBytes) {
      throw McpToolException('$path is larger than 200 MB.');
    }
    bytes = await file.readAsBytes();
  } on FileSystemException catch (e) {
    throw McpToolException(
      'Cannot read $path (${e.osError?.message ?? e.message}). On the Mac the '
      'app is sandboxed: copy the file into the user\'s Downloads folder and '
      'pass that path.',
    );
  }
  final mimeType = lookupMimeType(path, headerBytes: bytes.take(64).toList());
  if (image && !(mimeType?.startsWith('image/') ?? false)) {
    throw McpToolException('$path is not an image.');
  }
  return MatrixFile(
    bytes: Uint8List.fromList(bytes),
    name: p.basename(path),
    mimeType: mimeType,
  ).detectFileType;
}

/// Lädt das Bild [path] hoch (unverschlüsselt, wie jedes Profilbild).
Future<Uri> uploadAvatar(Client client, String path) async {
  final file = await readUploadFile(path, image: true);
  return client.uploadContent(
    file.bytes,
    filename: file.name,
    contentType: file.mimeType,
  );
}

/// Das Adressbuch, ohne je die Systemabfrage auszulösen: Claude soll im
/// Hintergrund keinen Dialog aufpoppen lassen.
Future<ContactBookLoad> quietAddressBook() async {
  final cached = ContactBook.cached;
  if (cached != null) return cached;
  try {
    final status = await ContactBook.status();
    if (status == ContactBookStatus.authorized ||
        status == ContactBookStatus.limited) {
      return await ContactBook.load();
    }
    return const ContactBookLoad([], ContactBookProblem.denied);
  } catch (_) {
    return const ContactBookLoad([], ContactBookProblem.unavailable);
  }
}

/// Alle Personen wie auf der Seite „Kontakte“, samt Steam-Freunden ohne Chat.
Future<List<ContactPerson>> allPeople(Client client) async => buildContactIndex(
  client,
  (await quietAddressBook()).entries,
  ContactMerges.of(client),
  SteamFriends.pendingContacts(client),
).people;

/// Name eines Raums wie in der Chatliste.
String roomName(ToolContext context, Room room) =>
    room.getDisplayNameWithoutBots(context.i18n);

/// So lange wartet [waitUntil] höchstens auf den Sync.
@visibleForTesting
Duration syncTimeout = const Duration(seconds: 10);

/// Wartet, bis der Sync die Änderung gebracht hat ([done]). Rechte stehen in
/// einem gemeinsamen Zustand: Ohne das Warten überschriebe der nächste Aufruf
/// den vorigen. Läuft die Zeit ab, ist das kein Fehler, der Server hat die
/// Änderung schon angenommen.
Future<void> waitUntil(Client client, bool Function() done) async {
  if (done()) return;
  try {
    await client.onSync.stream.firstWhere((_) => done()).timeout(syncTimeout);
  } catch (_) {
    // Abgelaufen oder Strom beendet.
  }
}

/// Macht [roomId] zum Kind von [space]. Anders als `setSpaceChild` des SDK
/// kein Fehler, wenn im Chat selbst das Recht für m.space.parent fehlt, wie
/// in Bridge-Räumen üblich.
Future<void> addToSpace(Room space, String roomId) async {
  if (!space.isSpace) {
    throw McpToolException('${space.id} is not a space.');
  }
  await space.postLoad();
  requireState(space, EventTypes.SpaceChild, 'the chats of this space');
  final content = {
    'via': [space.client.userID!.domain!],
  };
  await space.client.setRoomStateWithKey(
    space.id,
    EventTypes.SpaceChild,
    roomId,
    content,
  );
  final child = space.client.getRoomById(RoomId(roomId));
  if (child?.canChangeStateEvent(EventTypes.SpaceParent) ?? false) {
    try {
      await space.client.setRoomStateWithKey(
        child!.id,
        EventTypes.SpaceParent,
        space.id,
        content,
      );
    } catch (e, s) {
      Logs().w('MCP: m.space.parent in $roomId', e, s);
    }
  }
}
