// Messenger: Matrix-Gruppen und Spaces anlegen, ohne Oberfläche. Die Seite
// „Neue Gruppe“ und der MCP-Server (lib/mcp) nehmen beide diese Funktionen.
// Gruppen in einem Netz legt die Bridge an, siehe group_home.dart.

import 'package:fluffychat/utils/matrix_live_kit_calls/matrix_live_kit_call_member.dart';
import 'package:matrix/matrix.dart';

List<StateEvent> _avatarState(Uri? avatarUrl) => [
  if (avatarUrl != null)
    StateEvent(
      type: EventTypes.RoomAvatar,
      content: {'url': avatarUrl.toString()},
    ),
];

/// Legt eine reine Matrix-Gruppe an und gibt ihre Raum-ID zurück.
/// [encrypted] null heißt: verschlüsselt, wenn sie privat ist. Ohne
/// [waitForSync] kennt der Client den Raum danach womöglich noch nicht.
Future<String> createMatrixGroup(
  Client client, {
  String name = '',
  List<String> invite = const [],
  bool public = false,
  bool discoverable = false,
  Uri? avatarUrl,
  bool? encrypted,
  bool waitForSync = true,
}) => client.createGroupChat(
  enableEncryption: encrypted,
  waitForSync: waitForSync,
  visibility: discoverable ? Visibility.public : Visibility.private,
  preset: public ? CreateRoomPreset.publicChat : CreateRoomPreset.privateChat,
  invite: invite.isEmpty ? null : invite,
  groupName: name.isNotEmpty ? name : null,
  powerLevelContentOverride: public
      ? null
      : {
          'events': {MatrixRtcCallMember.eventType: 0},
        },
  initialState: _avatarState(avatarUrl),
);

/// Legt einen Space mit den Chats [roomIds] an und gibt seine Raum-ID zurück.
///
/// Nur das Kind im Space, kein m.space.parent im Chat: in Bridge-Räumen fehlt
/// dafür oft das Recht, und der Ordner ist privat. Die Chats gehen gleich beim
/// Anlegen mit: Einzeln geschrieben, begrenzt der Server nach etwa zehn
/// Ereignissen (M_LIMIT_EXCEEDED).
Future<String> createMatrixSpace(
  Client client, {
  required String name,
  Iterable<String> roomIds = const [],
  bool public = false,
  Uri? avatarUrl,
}) {
  final via = [client.userID!.domain!];
  return client.createRoom(
    preset: public ? CreateRoomPreset.publicChat : CreateRoomPreset.privateChat,
    creationContent: {'type': RoomCreationTypes.mSpace},
    visibility: public ? Visibility.public : null,
    roomAliasName: public
        ? name.trim().toLowerCase().replaceAll(' ', '_')
        : null,
    name: name.trim(),
    powerLevelContentOverride: {'events_default': 100},
    initialState: [
      ..._avatarState(avatarUrl),
      for (final id in roomIds)
        StateEvent(
          type: EventTypes.SpaceChild,
          stateKey: id,
          content: {'via': via},
        ),
    ],
  );
}

/// Ersetzt [room] durch einen neuen Raum der Version [newVersion] und lädt
/// die Mitglieder ein, wo sie nicht selbst folgen können. Gibt die ID des
/// neuen Raums zurück.
Future<String> upgradeMatrixRoom(
  Room room,
  String newVersion, {
  void Function(double progress)? onProgress,
}) async {
  final newRoomId = await room.client.upgradeRoom(room.id, newVersion);
  var newRoom = room.client.getRoomById(RoomId(newRoomId));
  while (newRoom == null) {
    await room.client.onSync.stream.first;
    newRoom = room.client.getRoomById(RoomId(newRoomId));
  }
  if (!const {
    JoinRules.invite,
    JoinRules.knock,
    JoinRules.knockRestricted,
  }.contains(room.joinRules)) {
    return newRoomId;
  }
  final users = await room.requestParticipants([
    Membership.join,
    Membership.invite,
  ]);
  users.removeWhere((user) => user.id == room.client.userID);
  for (final (i, user) in users.indexed) {
    try {
      Logs().v('Inviting...', user.id);
      await newRoom.invite(user.id);
    } on MatrixException catch (e) {
      final retryAfterMs = e.retryAfterMs;
      if (e.error != MatrixError.M_LIMIT_EXCEEDED || retryAfterMs == null) {
        rethrow;
      }
      Logs().d('Limit exceeded. Retry after $retryAfterMs');
      await Future.delayed(Duration(milliseconds: retryAfterMs));
      await newRoom.invite(user.id);
    }
    onProgress?.call(i / users.length);
  }
  return newRoomId;
}
