import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/contacts/person_actions.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/room_display_name.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/matrix_locals.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_text_input_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Messenger (Umbenennen): fragt nach einem eigenen Namen für die Person oder
/// Gruppe mit den Schlüsseln [keys] (siehe `ContactNames`) und speichert ihn.
/// Ein leeres Feld bringt [originalName] zurück. True, wenn gespeichert.
Future<bool> showRenameDialog(
  BuildContext context, {
  required Client client,
  required Set<String> keys,
  required String name,
  required String originalName,
}) async {
  final l10n = L10n.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final input = await showTextInputDialog(
    context: context,
    title: l10n.contactsRename,
    message: l10n.contactsRenameMessage,
    okLabel: l10n.save,
    hintText: originalName,
    initialText: name,
    maxLength: 100,
    autocorrect: false,
  );
  if (input == null) return false;
  try {
    await saveCustomName(
      client,
      keys,
      name: input,
      originalName: originalName,
    );
  } catch (e, s) {
    Logs().w('Eigener Name nicht gespeichert', e, s);
    messenger.showSnackBar(SnackBar(content: Text(l10n.contactsSaveFailed)));
    return false;
  }
  return true;
}

/// Wie [showRenameDialog] für einen Raum: ein Einzelchat benennt die Person
/// um, eine Gruppe nur den Raum.
Future<bool> showRenameRoomDialog(BuildContext context, Room room) {
  final i18n = MatrixLocals(L10n.of(context));
  final person = PersonChats.existing(
    room.client,
  )?.index.value.byRoomId[room.id]?.person;
  return showRenameDialog(
    context,
    client: room.client,
    keys: person?.keys ?? {directChatPartner(room) ?? room.id},
    name: person?.name ?? room.getDisplayNameWithoutBots(i18n),
    originalName: person?.originalName ?? room.getNetworkDisplayName(i18n),
  );
}
