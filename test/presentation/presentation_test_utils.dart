// ignore_for_file: depend_on_referenced_packages, invalid_use_of_internal_member

import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Client ohne vodozemac (prepareTestClient braucht die native Bibliothek).
Future<Client> presentationTestClient(String name) async {
  final client = Client(
    name,
    database: await MatrixSdkDatabase.init(
      name,
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    ),
  );
  client.userID = UserId('@me:x');
  return client;
}

var _n = 0;

Event ev(
  Room room,
  String sender,
  Map<String, Object?> content, {
  String type = EventTypes.Message,
  String? id,
  String? stateKey,
}) {
  _n++;
  return Event(
    type: type,
    content: content,
    eventId: EventId(id ?? '\$e$_n'),
    senderId: UserId(sender),
    originServerTs: DateTime.fromMillisecondsSinceEpoch(1000 * _n),
    room: room,
    stateKey: stateKey,
  );
}

const gm = '@dndstudio_gm:x';
const bot = '@dndstudiobot:x';

/// Ein Präsentationsraum: Marker von [markerSender], der Bot hat PL 100.
Room presentationRoom(
  Client client, {
  String markerSender = bot,
  Map<String, int>? powers,
}) {
  final room = Room(id: RoomId('!p${_n++}:x'), client: client);
  room.setState(
    ev(
      room,
      bot,
      {
        'users': powers ?? {bot: 100},
      },
      type: EventTypes.RoomPowerLevels,
      stateKey: '',
    ),
  );
  room.setState(
    ev(
      room,
      markerSender,
      {
        'version': 1,
        'kind': 'dnd-studio',
        'presenters': [bot],
        'ghost_prefix': '@dndstudio_',
      },
      type: 'com.deltastone.presentation',
      stateKey: '',
    ),
  );
  return room;
}
