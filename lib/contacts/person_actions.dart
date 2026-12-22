import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:matrix/matrix.dart';

import 'contact_index.dart';
import 'contact_merges.dart';
import 'contact_names.dart';

// Messenger: Personen umbenennen, zusammenführen und trennen, ohne
// Oberfläche. Die Kontakte-Seiten und der MCP-Server (lib/mcp) nehmen beide
// diese Funktionen. Alles liegt in den Account-Daten, gilt also auf allen
// Geräten; Netze und Adressbuch erfahren nichts davon.

/// Gibt der Person oder Gruppe mit den Schlüsseln [keys] den eigenen Namen
/// [name]; leer oder gleich [originalName] nimmt ihn zurück.
Future<void> saveCustomName(
  Client client,
  Set<String> keys, {
  required String name,
  required String originalName,
}) async {
  final trimmed = name.trim();
  await ContactNames.of(
    client,
  ).withName(keys, trimmed == originalName ? null : trimmed).save(client);
  // Nicht auf den Sync warten: Chatliste und Chat gleich neu ordnen.
  PersonChats.existing(client)?.rebuild();
}

/// Führt [person] und [other] zu einer Person zusammen; eine frühere
/// Trennung der beiden gilt nicht mehr.
Future<void> mergePeople(
  Client client,
  ContactPerson person,
  ContactPerson other,
) async {
  await ContactMerges.of(client)
      .withoutRejectedBetween(person.keys, other.keys)
      .withGroup({...person.keys, ...other.keys})
      .save(client);
  await ContactNames.of(client)
      .withName({
        ...person.keys,
        ...other.keys,
      }, person.customName ?? other.customName)
      .save(client);
  PersonChats.existing(client)?.rebuild();
}

/// Löst den Teil [key] (siehe [ContactPerson.keys]) aus [person]. Ein eigener
/// Name bleibt bei der Person, der gelöste Teil heißt wieder wie im Netz oder
/// Adressbuch.
Future<void> splitFromPerson(
  Client client,
  ContactPerson person,
  String key,
) async {
  await ContactMerges.of(client).withSplit(key, person.keys).save(client);
  await ContactNames.of(client)
      .withName([key], null)
      .withName(person.keys.difference({key}), person.customName)
      .save(client);
  PersonChats.existing(client)?.rebuild();
}
