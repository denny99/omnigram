import 'dart:async';

import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/toast.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Archivieren, „Chat leeren“ und „Chat löschen“ für einen Eintrag der
/// Chatliste und das Menü im Chat, aus dem
/// Kontextmenü und vom Wischen. [rooms] sind alle Räume einer Person oder
/// genau ein Raum (Gruppe, Bot-Chat). Eine Gruppe mit mehreren Personen ist
/// nie Teil eines Personen-Chats, löschen trifft also nur diesen Raum.
///
/// Was die Bridges beim Verlassen tun (mautrix bridgev2, WhatsApp und
/// Signal): Auf dem Server steht `bridge_matrix_leave: true`, so treten wir
/// in WhatsApp- und Signal-Gruppen auch im Netz aus ([leavesGroupInNetwork]).
/// Einzelchats lassen beide Connectoren in Ruhe, dort und in den übrigen
/// Netzen (Google Chat, Discord …) bleibt der Chat samt Nachrichten bestehen.
/// Die Mail-Bridge (Patch) legt dagegen alle Mails des Chats in den
/// Papierkorb.
///
/// Auf dem Server bleiben die Nachrichten im Raum. Holt eine Bridge den
/// Nutzer später zurück (neue Mail, neue Nachricht), blendet die App den
/// alten Verlauf aus ([markChatsDeleted], deleted_chats.dart).
///
/// „Chat leeren“ verbirgt den Verlauf nur in der App. Bei Mail-Chats legt
/// die Mail-Bridge danach die Mails bis zum Leeren in den Papierkorb
/// ([trashClearedMails]), erst wenn „Rückgängig“ nicht mehr geht.

/// Beigetretene Räume: nur die lassen sich archivieren.
List<Room> joinedRooms(Iterable<Room> rooms) =>
    rooms.where((r) => r.membership == Membership.join).toList();

/// Ein Eintrag gilt als archiviert, wenn alle seine Räume es sind.
bool allArchived(Iterable<Room> rooms) {
  final joined = joinedRooms(rooms);
  return joined.isNotEmpty && joined.every(isArchived);
}

/// Die Räume, an denen Archivieren ([archive] true) oder Zurückholen das
/// Tag ändern muss.
List<Room> roomsToToggleArchive(
  Iterable<Room> rooms, {
  required bool archive,
}) => joinedRooms(rooms).where((r) => isArchived(r) != archive).toList();

/// Die Räume, die „Chat löschen“ verlässt und vergisst: beigetretene und
/// Einladungen (die werden abgelehnt).
List<Room> roomsToDelete(Iterable<Room> rooms) => rooms
    .where(
      (r) =>
          r.membership == Membership.join || r.membership == Membership.invite,
    )
    .toList();

/// Eine reine Matrix-Gruppe (keine Bridge): dort heißt es weiter „Gruppe
/// verlassen“, denn Verlassen ist dort echt.
bool isPlainMatrixGroup(Room room) =>
    !room.isDirectChat && roomNetwork(room) == null && !isEmailRoom(room);

/// Netze, deren Bridge beim Verlassen einer Gruppe auch dort austritt
/// (`bridge_matrix_leave: true` auf dem Server).
const groupLeaveNetworks = {ChatNetwork.signal, ChatNetwork.whatsapp};

/// Ob „Chat löschen“ bei [room] auch im Netz aus der Gruppe austritt.
bool leavesGroupInNetwork(Room room) =>
    !room.isDirectChat && groupLeaveNetworks.contains(roomNetwork(room));

/// Netze, in denen der Chat beim Löschen bestehen bleibt (ohne Mail und
/// reines Matrix), in der Reihenfolge von [ChatNetwork].
List<ChatNetwork> remainingNetworks(Iterable<ChatNetwork?> networks) {
  final set = networks.toSet();
  return ChatNetwork.values
      .where(
        (n) =>
            set.contains(n) &&
            n != ChatNetwork.email &&
            n != ChatNetwork.matrix,
      )
      .toList();
}

String _joinNames(L10n l10n, List<String> names) => names.length < 2
    ? names.join()
    : l10n.chatListNamesAnd(
        names.sublist(0, names.length - 1).join(', '),
        names.last,
      );

String deleteChatTitle(L10n l10n, String name, {required bool group}) => group
    ? l10n.chatListDeleteGroupTitle(name)
    : l10n.chatListDeleteChatTitle(name);

/// Der Text im Bestätigungsdialog, passend zu dem, was die Bridges tun:
/// [networks] sind die Netze, in denen der Chat bleibt, [leftNetworks] die,
/// in denen wir aus der Gruppe austreten.
String deleteChatMessage({
  required L10n l10n,
  required List<ChatNetwork> networks,
  List<ChatNetwork> leftNetworks = const [],
  required bool mail,
}) {
  String names(List<ChatNetwork> list) =>
      _joinNames(l10n, [for (final n in list) n.displayName(l10n)]);
  final left = remainingNetworks(leftNetworks);
  final remaining = remainingNetworks(networks);
  return [
    l10n.chatListDeleteGone,
    if (left.isNotEmpty) l10n.chatListDeleteLeavesGroupIn(names(left)),
    if (remaining.isNotEmpty) l10n.chatListDeleteStaysIn(names(remaining)),
    if (mail) l10n.chatListDeleteMailTrash,
  ].join(' ');
}

/// Der Text im Bestätigungsdialog von „Chat leeren“; mit [mail] (ein
/// Mail-Chat ist dabei) samt dem Hinweis auf den Papierkorb im Postfach.
String clearChatMessage({required L10n l10n, required bool mail}) => [
  l10n.chatListClearMessage,
  if (mail) l10n.chatListClearMailTrash,
].join(' ');

/// Die Mail-Chats unter [rooms] mit dem Zeitpunkt, bis zu dem sie geleert
/// sind (nach [clearChatHistory] aus den Account-Daten).
Map<Room, DateTime> mailClearPoints(Iterable<Room> rooms) => {
  for (final room in rooms.where(isEmailConversation))
    room: ?chatClearedAt(room),
};

/// „Chat leeren“ bei Mail-Chats: Geht der Hinweis [toastClosed] ohne
/// „Rückgängig“ zu, legt die Mail-Bridge die Mails jedes Raums aus
/// [clearPoints] bis zu seinem Zeitpunkt in den Papierkorb des Postfachs
/// (`clear_chat`, [BridgeProvisioning.clearChat]); was danach kam, bleibt.
/// Nach „Rückgängig“ passiert nichts. Gibt false zurück, wenn es für einen
/// Raum nicht ging; geleert bleibt er trotzdem.
Future<bool> trashClearedMails(
  Map<Room, DateTime> clearPoints, {
  required Future<SnackBarClosedReason> toastClosed,
  BridgeProvisioning Function(Client client)? provisioning,
}) async {
  if (clearPoints.isEmpty) return true;
  if (await toastClosed == SnackBarClosedReason.action) return true;
  final apiFor =
      provisioning ??
      (Client client) => provisioningFor(
        client,
        networkSpecs.firstWhere((spec) => spec.slug == 'email'),
      );
  final byClient = <Client, List<Room>>{};
  for (final room in clearPoints.keys) {
    (byClient[room.client] ??= []).add(room);
  }
  var ok = true;
  for (final MapEntry(key: client, value: rooms) in byClient.entries) {
    final api = apiFor(client);
    try {
      for (final room in rooms) {
        try {
          final queued = await api.clearChat(
            room.id,
            before: clearPoints[room]!,
          );
          Logs().i(
            'Chat leeren: $queued Mails aus ${room.id} in den Papierkorb',
          );
        } catch (e, s) {
          Logs().w('Chat leeren: Mails aus ${room.id} nicht verschoben', e, s);
          ok = false;
        }
      }
    } finally {
      api.close();
    }
  }
  return ok;
}

/// Archiviert alle Räume oder holt sie zurück ([allArchived] entscheidet).
Future<void> toggleArchive(BuildContext context, Iterable<Room> rooms) async {
  final archive = !allArchived(rooms);
  final todo = roomsToToggleArchive(rooms, archive: archive);
  await showFutureLoadingDialog(
    context: context,
    future: () => setArchived(todo, archive: archive),
  );
}

/// Archiviert [rooms] ([archive]) oder holt sie zurück, ohne Oberfläche.
Future<void> setArchived(Iterable<Room> rooms, {required bool archive}) async {
  for (final room in roomsToToggleArchive(rooms, archive: archive)) {
    if (archive) {
      await room.addTag(kArchiveTag);
    } else {
      await room.removeTag(kArchiveTag);
    }
  }
}

/// Der Kern von „Chat löschen“, ohne Rückfrage: merkt [rooms] als geleert,
/// verlässt und vergisst sie. Auch für den MCP-Server.
Future<void> removeChats(Iterable<Room> rooms) async {
  final todo = roomsToDelete(rooms);
  await markChatsDeleted(todo);
  for (final room in todo) {
    await room.leave();
    try {
      await room.forget();
    } catch (e, s) {
      // Verlassen hat geklappt; der Raum fehlt dann nur im Archiv nicht.
      Logs().w('Konnte ${room.id} nicht vergessen', e, s);
    }
  }
}

/// Fragt nach und verlässt und vergisst dann alle Räume des Eintrags.
Future<void> deleteChats(
  BuildContext context,
  Iterable<Room> rooms, {
  String? name,
}) async {
  final todo = roomsToDelete(rooms);
  if (todo.isEmpty) return;
  final group = todo.length == 1 && !todo.single.isDirectChat;
  final l10n = L10n.of(context);
  final confirmed = await showOkCancelAlertDialog(
    context: context,
    title: deleteChatTitle(
      l10n,
      name ?? todo.first.getDisplayNameWithoutBots(),
      group: group,
    ),
    message: deleteChatMessage(
      l10n: l10n,
      networks: [
        for (final r in todo)
          if (!leavesGroupInNetwork(r)) ?roomNetwork(r),
      ],
      leftNetworks: [
        for (final r in todo)
          if (leavesGroupInNetwork(r)) ?roomNetwork(r),
      ],
      mail: todo.any(isEmailConversation),
    ),
    okLabel: l10n.delete,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  if (confirmed != OkCancelResult.ok || !context.mounted) return;
  // Vor dem Warten holen: Der Eintrag (und mit ihm [context] beim Wischen)
  // verschwindet aus der Liste, sobald der Raum verlassen ist.
  final router = GoRouter.of(context);
  // Ist der Chat gerade offen (Spaltenansicht am Mac), schließt er nach dem
  // Löschen mit. Jetzt prüfen: Die offene Seite gibt ihre Räume frei, sobald
  // sie verschwinden.
  final open = OpenPersonChat.roomIds.value;
  final wasOpen = todo.any((room) => open.contains(room.id));
  final result = await showFutureLoadingDialog(
    context: context,
    future: () => removeChats(todo),
  );
  if (!result.isError && wasOpen) router.go('/rooms');
}

/// Fragt nach und leert dann alle beigetretenen Räume des Eintrags, nur in
/// der App ([clearChatHistory]): Auf dem Server und für die anderen bleibt
/// der Verlauf. Danach ein Hinweis mit „Rückgängig“; ist er ohne zu, kommen
/// bei Mail-Chats die Mails in den Papierkorb ([trashClearedMails]).
Future<void> clearChats(
  BuildContext context,
  Iterable<Room> rooms, {
  String? name,
}) async {
  final todo = joinedRooms(rooms);
  if (todo.isEmpty) return;
  final group = todo.length == 1 && !todo.single.isDirectChat;
  final l10n = L10n.of(context);
  final title = name ?? todo.first.getDisplayNameWithoutBots();
  final confirmed = await showOkCancelAlertDialog(
    context: context,
    title: group
        ? l10n.chatListClearGroupTitle(title)
        : l10n.chatListClearChatTitle(title),
    message: clearChatMessage(l10n: l10n, mail: todo.any(isEmailConversation)),
    okLabel: l10n.chatListClearConfirm,
    cancelLabel: l10n.cancel,
    isDestructive: true,
  );
  if (confirmed != OkCancelResult.ok || !context.mounted) return;
  // Vor dem Warten holen: Beim Wischen kann der Eintrag inzwischen weg sein.
  final messenger = ScaffoldMessenger.of(context);
  final result = await showFutureLoadingDialog(
    context: context,
    future: () => clearChatHistory(todo),
  );
  final previous = result.asValue?.value;
  if (previous == null) return;
  _rebuildIndexes(todo);
  // Jetzt lesen: der Zeitpunkt, den das Leeren eben geschrieben hat.
  final mails = mailClearPoints(todo);
  final toast = messenger.showToast(
    l10n.chatListCleared,
    icon: Icons.cleaning_services_outlined,
    action: SnackBarAction(
      label: l10n.undo,
      onPressed: () => unawaited(
        restoreClearedChats(previous)
            .then((_) => _rebuildIndexes(todo))
            .catchError((Object e, StackTrace s) {
              Logs().w('Leeren nicht rückgängig gemacht', e, s);
              messenger.showToast(l10n.oopsSomethingWentWrong, error: true);
            }),
      ),
    ),
  );
  if (mails.isEmpty) return;
  // Nicht darauf warten: Der Hinweis steht noch eine Weile.
  unawaited(
    trashClearedMails(mails, toastClosed: toast.closed).then((ok) {
      if (!ok && messenger.mounted) {
        messenger.showToast(l10n.chatListClearMailTrashFailed, error: true);
      }
    }),
  );
}

/// Chatliste und offener Chat zeigen das Leeren sofort, nicht erst nach dem
/// nächsten Sync.
void _rebuildIndexes(Iterable<Room> rooms) {
  for (final client in {for (final r in rooms) r.client}) {
    PersonChats.of(client).rebuild();
  }
}
