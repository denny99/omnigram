import 'dart:async';
import 'dart:convert';

import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/l10n/l10n_de.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/pages/chat_list/chat_removal.dart';
import 'package:fluffychat/pages/chat_list/chat_swipe_actions.dart';
import 'package:fluffychat/person_chat/deleted_chats.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Client client;
  final l10n = L10nDe();

  setUpAll(() async {
    client = Client(
      'chat_removal',
      database: await MatrixSdkDatabase.init(
        'chat_removal',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
  });

  Room room(
    String id, {
    Membership membership = Membership.join,
    bool archived = false,
  }) {
    final r = Room(id: RoomId(id), client: client, membership: membership);
    if (archived) {
      r.roomAccountData['m.tag'] = BasicEvent(
        type: 'm.tag',
        content: {
          'tags': {kArchiveTag: <String, Object?>{}},
        },
      );
    }
    return r;
  }

  test('Archiviert gilt ein Eintrag nur, wenn alle beigetretenen Räume es '
      'sind', () {
    expect(allArchived([room('!a:x', archived: true)]), isTrue);
    expect(allArchived([room('!a:x', archived: true), room('!b:x')]), isFalse);
    // Verlassene Räume zählen nicht mit.
    expect(
      allArchived([
        room('!a:x', archived: true),
        room('!b:x', membership: Membership.leave),
      ]),
      isTrue,
    );
    expect(allArchived([]), isFalse);
  });

  test('Archivieren ändert nur die Räume, die noch nicht so sind', () {
    final a = room('!a:x', archived: true);
    final b = room('!b:x');
    final left = room('!c:x', membership: Membership.leave);
    expect(roomsToToggleArchive([a, b, left], archive: true), [b]);
    expect(roomsToToggleArchive([a, b, left], archive: false), [a]);
  });

  test('Löschen trifft beigetretene Räume und Einladungen der Person', () {
    final joined = room('!a:x');
    final invite = room('!b:x', membership: Membership.invite);
    final left = room('!c:x', membership: Membership.leave);
    expect(roomsToDelete([joined, invite, left]), [joined, invite]);
  });

  test('Dialogtext nennt die Netze, in denen der Chat bleibt', () {
    expect(
      deleteChatTitle(l10n, 'Marvin', group: false),
      'Den Chat mit Marvin löschen?',
    );
    expect(
      deleteChatMessage(
        l10n: l10n,
        networks: [ChatNetwork.signal, ChatNetwork.whatsapp],
        mail: false,
      ),
      'Die Nachrichten verschwinden aus dem Messenger. '
      'In WhatsApp und Signal bleibt der Chat bestehen.',
    );
    expect(
      deleteChatMessage(
        l10n: l10n,
        networks: [
          ChatNetwork.discord,
          ChatNetwork.whatsapp,
          ChatNetwork.signal,
        ],
        mail: false,
      ),
      contains('In WhatsApp, Signal und Discord bleibt'),
    );
    expect(
      deleteChatMessage(
        l10n: l10n,
        networks: [ChatNetwork.googleChat],
        leftNetworks: [ChatNetwork.signal, ChatNetwork.whatsapp],
        mail: false,
      ),
      'Die Nachrichten verschwinden aus dem Messenger. '
      'In WhatsApp und Signal trittst du aus der Gruppe aus. '
      'In Google Chat bleibt der Chat bestehen.',
    );
    final mail = deleteChatMessage(
      l10n: l10n,
      networks: [ChatNetwork.email],
      mail: true,
    );
    expect(mail, isNot(contains('bleibt der Chat')));
    expect(mail, contains('Papierkorb'));
    expect(
      deleteChatMessage(l10n: l10n, networks: [], mail: false),
      'Die Nachrichten verschwinden aus dem Messenger.',
    );
  });

  group('Chat leeren bei Mail-Chats', () {
    final clearedAt = DateTime.fromMillisecondsSinceEpoch(1765900000000);

    Room chat(String id, String partner) => Room(
      id: RoomId(id),
      client: client,
      membership: Membership.join,
      summary: RoomSummary.fromJson({
        'm.heroes': [partner],
        'm.joined_member_count': 2,
      }),
    );

    late List<http.Request> requests;
    late int status;

    BridgeProvisioning api(Client c) => BridgeProvisioning(
      homeserver: Uri.parse('https://matrix.example'),
      slug: 'email',
      userId: '@me:example',
      accessToken: () => 'token',
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response(
          status == 202 ? '{"queued": 3}' : '{"errcode": "M_UNKNOWN"}',
          status,
        );
      }),
    );

    setUp(() {
      requests = [];
      status = 202;
    });

    test('Der Dialog nennt den Papierkorb nur mit Mail-Chat', () {
      expect(
        clearChatMessage(l10n: l10n, mail: false),
        l10n.chatListClearMessage,
      );
      expect(
        clearChatMessage(l10n: l10n, mail: true),
        allOf(startsWith(l10n.chatListClearMessage), contains('Papierkorb')),
      );
    });

    test('Nur Mail-Chats mit Zeitpunkt kommen in den Papierkorb', () {
      final mail = chat('!mail:x', '@email_bob=40example.org:x');
      final whatsapp = chat('!wa:x', '@whatsapp_4915111111111:x');
      client.accountData[deletedChatsAccountDataType] = BasicEvent(
        type: deletedChatsAccountDataType,
        content: {
          for (final r in [mail, whatsapp])
            r.id: clearedAt.millisecondsSinceEpoch,
        },
      );
      expect(mailClearPoints([mail, whatsapp]), {mail: clearedAt});
      expect(mailClearPoints([whatsapp]), isEmpty);
    });

    test('Mail-Chat: Die Bridge legt die Mails erst in den Papierkorb, '
        'wenn der Hinweis zugeht', () async {
      final mail = chat('!mail:x', '@email_bob=40example.org:x');
      final closed = Completer<SnackBarClosedReason>();
      final done = trashClearedMails(
        {mail: clearedAt},
        toastClosed: closed.future,
        provisioning: api,
      );
      await Future<void>.delayed(Duration.zero);
      expect(requests, isEmpty, reason: 'Rückgängig geht noch');

      closed.complete(SnackBarClosedReason.timeout);
      expect(await done, isTrue);
      expect(requests, hasLength(1));
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/_matrix/provision/email/v3/clear_chat');
      expect(jsonDecode(request.body), {
        'room_id': '!mail:x',
        'before_ts': clearedAt.millisecondsSinceEpoch,
      });
    });

    test('Nach „Rückgängig“ bleibt das Postfach unberührt', () async {
      final mail = chat('!mail:x', '@email_bob=40example.org:x');
      final ok = await trashClearedMails(
        {mail: clearedAt},
        toastClosed: Future.value(SnackBarClosedReason.action),
        provisioning: api,
      );
      expect(ok, isTrue);
      expect(requests, isEmpty);
    });

    test('Ohne Mail-Chat ruft die App die Bridge nicht', () async {
      final ok = await trashClearedMails(
        mailClearPoints([chat('!wa:x', '@whatsapp_4915111111111:x')]),
        toastClosed: Future.value(SnackBarClosedReason.timeout),
        provisioning: api,
      );
      expect(ok, isTrue);
      expect(requests, isEmpty);
    });

    test('Ein Fehler der Bridge meldet false', () async {
      status = 500;
      final ok = await trashClearedMails(
        {chat('!mail:x', '@email_bob=40example.org:x'): clearedAt},
        toastClosed: Future.value(SnackBarClosedReason.swipe),
        provisioning: api,
      );
      expect(ok, isFalse);
      expect(requests, hasLength(1));
    });
  });
}
