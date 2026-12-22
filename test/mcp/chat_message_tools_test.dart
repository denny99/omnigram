import 'dart:io';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/mcp/tool_support.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'mcp_test_client.dart';

const room = '!r:example.org';
const other = '!o:example.org';
const anna = '@anna:example.org';
const waBen = '@whatsapp_491701234567:example.org';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    syncTimeout = const Duration(milliseconds: 20);
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
  });

  late McpTestClient mcp;
  setUp(() async => mcp = await McpTestClient.create());
  tearDown(() => mcp.client.dispose(closeDatabase: true));

  SentRequest write(String part) =>
      mcp.writes.singleWhere((r) => r.path.contains(part));

  void message(
    String id, {
    String sender = me,
    String type = 'm.room.message',
    Map<String, Object?> content = const {'msgtype': 'm.text', 'body': 'Hallo'},
  }) => mcp.answers['/event/$id'] = (_) => {
    'event_id': id,
    'room_id': room,
    'type': type,
    'sender': sender,
    'origin_server_ts': 1000,
    'content': content,
  };

  group('list_chats', () {
    test('trennt Chats, Einladungen, Spaces und Archiv', () async {
      mcp.addRoom(room, members: {me: 100, anna: 0}, direct: anna);
      mcp.addRoom(other, membership: Membership.invite);
      mcp.addRoom('!s:example.org', type: 'm.space');
      Future<List<Object?>> ids(String kind) async => [
        for (final c
            in (await mcp.call('list_chats', {'kind': kind}))['chats']! as List)
          (c as Map)['room_id'],
      ];
      expect(await ids('chats'), [room]);
      expect(await ids('invites'), [other]);
      expect(await ids('spaces'), ['!s:example.org']);
      expect(await ids('archived'), isEmpty);
      expect((await mcp.call('list_chats'))['pending_invites'], 1);
    });
  });

  test('get_chat zeigt Mitglieder, Rollen und eigene Rechte', () async {
    mcp.addRoom(room, members: {me: 100, waBen: 0});
    mcp.answers['/members'] = (_) => {
      'chunk': [
        for (final id in [me, waBen])
          {
            'type': 'm.room.member',
            'state_key': id,
            'sender': id,
            'event_id': '\$$id',
            'room_id': room,
            'origin_server_ts': 1,
            'content': {'membership': 'join'},
          },
      ],
    };
    final chat = await mcp.call('get_chat', {'room_id': room});
    expect(chat['network'], 'WhatsApp');
    final members = chat['members'] as List;
    expect((members.first as Map)['role'], 'admin');
    expect((members.last as Map)['user_id'], waBen);
    expect(chat['can'], containsAll(['invite', 'kick', 'change_name']));
    expect((chat['permissions'] as Map).containsKey('users'), false);
  });

  test('set_chat_state archiviert, markiert und sortiert ein', () async {
    mcp.addRoom(room);
    mcp.addRoom('!s:example.org', type: 'm.space');
    final result = await mcp.call('set_chat_state', {
      'room_id': room,
      'archived': true,
      'favourite': true,
      'add_to_space': '!s:example.org',
    });
    expect(result['changed'], ['archived', 'favourite', 'add_to_space']);
    expect(write('/tags/u.Archiv').method, 'PUT');
    expect(write('/tags/m.favourite').method, 'PUT');
    expect(write('/state/m.space.child/$room').body, {
      'via': ['example.org'],
    });
  });

  group('delete_chat', () {
    test('eine Matrix-Gruppe wird nur verlassen', () async {
      mcp.addRoom(room, members: {me: 100, anna: 0});
      final result = await mcp.call('delete_chat', {'room_id': room});
      expect(result['left'], true);
      expect(mcp.writes.map((r) => r.path.split('/').last), ['leave']);
    });

    test('eine WhatsApp-Gruppe wird geleert, verlassen, vergessen', () async {
      mcp.addRoom(room, members: {me: 100, waBen: 0});
      final result = await mcp.call('delete_chat', {'room_id': room});
      expect(result['deleted'], true);
      expect(result['also_left_in_network'], true);
      expect(mcp.writes.map((r) => r.path.split('/').last), [
        'com.deltastone.deleted_chats',
        'leave',
        'forget',
      ]);
    });
  });

  group('clear_chat', () {
    test('leert nur die eigene Ansicht und lässt sich zurücknehmen', () async {
      mcp.addRoom(room, members: {me: 100, anna: 0});
      final result = await mcp.call('clear_chat', {'room_id': room});
      expect(result.containsKey('mails_moved_to_trash'), false);
      expect(write('com.deltastone.deleted_chats').body.keys, contains(room));
      expect(mcp.writes.any((r) => r.path.contains('/redact/')), false);
      mcp.requests.clear();
      await mcp.call('restore_cleared_chat', {'room_id': room});
      expect(write('com.deltastone.deleted_chats').body, isEmpty);
    });

    test('legt bei Mail die Mails in den Papierkorb', () async {
      const mail = '@email_x=40y.de:example.org';
      useMockProvisioning();
      mcp.addRoom(room, members: {me: 100, mail: 0}, direct: mail);
      mcp.answers['/v3/clear_chat'] = (_) => {'queued': 1};
      final result = await mcp.call('clear_chat', {'room_id': room});
      expect(result['mails_moved_to_trash'], true);
      expect(write('/v3/clear_chat').body['room_id'], room);
    });
  });

  test('block_user sperrt und verlässt den Einzelchat', () async {
    mcp.addRoom(room, members: {me: 100, anna: 100}, direct: anna);
    await mcp.call('block_user', {'user_id': anna, 'blocked': true});
    expect(write('/leave').path, contains(room));
    expect(write('m.ignored_user_list').body, {
      'ignored_users': {anna: <String, Object?>{}},
    });
  });

  test('update_mail_settings ändert nur das Genannte', () async {
    useMockProvisioning();
    mcp.answers['/v3/mail_user_settings'] = (r) => r.body;
    final result = await mcp.call('update_mail_settings', {
      'trash_on_read': false,
    });
    expect(result, {'trash_on_read': false});
    expect(mcp.writes.single.path, endsWith('/v3/mail_user_settings'));
    expect(mcp.writes.single.body, {'trash_on_read': false});
  });

  test('get_chat fragt den Server nach Gesperrten und Anklopfenden', () async {
    mcp.addRoom(room);
    mcp.answers['/members'] = (_) => {
      'chunk': [
        for (final (id, membership) in [
          (me, 'join'),
          (anna, 'ban'),
          ('@bob:example.org', 'knock'),
        ])
          {
            'type': 'm.room.member',
            'state_key': id,
            'sender': id,
            'event_id': '\$$id',
            'room_id': room,
            'origin_server_ts': 1,
            'content': {'membership': membership},
          },
      ],
    };
    final chat = await mcp.call('get_chat', {'room_id': room});
    expect(
      {
        for (final m in chat['members'] as List)
          (m as Map)['user_id']: m['membership'],
      },
      {me: null, anna: 'ban', '@bob:example.org': 'knock'},
    );
    await mcp.call('remove_member', {
      'room_id': room,
      'user_id': anna,
      'action': 'unban',
    });
    expect(write('/unban').body['user_id'], anna);
  });

  test('respond_to_invite nur bei offener Einladung', () async {
    mcp.addRoom(room);
    await toolError(
      () => mcp.call('respond_to_invite', {'room_id': room, 'accept': false}),
    );
    expect(mcp.writes, isEmpty);
    mcp.addRoom(other, membership: Membership.invite);
    await mcp.call('respond_to_invite', {'room_id': other, 'accept': false});
    expect(write('/leave').path, contains(other));
  });

  group('start_chat', () {
    test('nimmt den vorhandenen Einzelchat', () async {
      mcp.addRoom(room, members: {me: 100, anna: 100}, direct: anna);
      final result = await mcp.call('start_chat', {
        'network': 'matrix',
        'to': anna,
      });
      expect(result['room_id'], room);
      expect(mcp.writes, isEmpty);
    });

    test('schleust keine Befehle an den Bot ein', () async {
      for (final to in ['+49170123\nlogout', 'name logout', waBen]) {
        await toolError(
          () => mcp.call('start_chat', {'network': 'telegram', 'to': to}),
        );
      }
      expect(mcp.writes, isEmpty);
    });
  });

  group('Nachrichten', () {
    setUp(() => mcp.addRoom(room));

    test('senden, als Klartext und als Markdown', () async {
      await mcp.call('send_message', {'room_id': room, 'text': '/me *hi*'});
      expect(write('/send/m.room.message').body['body'], '/me *hi*');
      expect(write('/send/').body.containsKey('formatted_body'), false);
      mcp.requests.clear();
      await mcp.call('send_message', {
        'room_id': room,
        'text': '*hi*',
        'markdown': true,
      });
      expect(write('/send/').body['formatted_body'], contains('<em>hi</em>'));
    });

    test('bearbeiten nur eigene', () async {
      message(r'$a');
      await mcp.call('edit_message', {
        'room_id': room,
        'event_id': r'$a',
        'text': 'Neu',
      });
      final body = write('/send/').body;
      expect((body['m.new_content'] as Map)['body'], 'Neu');
      expect(body['m.relates_to'], {
        'rel_type': 'm.replace',
        'event_id': r'$a',
      });
      mcp.requests.clear();
      message(r'$b', sender: anna);
      await toolError(
        () => mcp.call('edit_message', {
          'room_id': room,
          'event_id': r'$b',
          'text': 'Neu',
        }),
      );
      expect(mcp.writes, isEmpty);
    });

    test('löschen', () async {
      message(r'$a');
      await mcp.call('delete_messages', {
        'room_id': room,
        'event_ids': [r'$a'],
      });
      expect(write(r'/redact/$a').method, 'PUT');
    });

    test('reagieren', () async {
      message(r'$a', sender: anna);
      await mcp.call('react', {
        'room_id': room,
        'event_id': r'$a',
        'emoji': '👍',
      });
      expect(write('/send/m.reaction').body['m.relates_to'], {
        'rel_type': 'm.annotation',
        'event_id': r'$a',
        'key': '👍',
      });
    });

    test('anheften behält die anderen', () async {
      message(r'$a');
      mcp.addRoom(
        other,
        state: [
          (
            'm.room.pinned_events',
            '',
            {
              'pinned': [r'$alt'],
            },
          ),
        ],
      );
      mcp.answers[r'/event/$a'] = (_) => {
        'event_id': r'$a',
        'room_id': other,
        'type': 'm.room.message',
        'sender': me,
        'origin_server_ts': 1000,
        'content': {'msgtype': 'm.text', 'body': 'Hallo'},
      };
      await mcp.call('pin_message', {'room_id': other, 'event_id': r'$a'});
      expect(write('/state/m.room.pinned_events').body, {
        'pinned': [r'$alt', r'$a'],
      });
    });

    test('weiterleiten ohne Bezug auf die Antwort', () async {
      mcp.addRoom(other);
      message(
        r'$a',
        content: {
          'msgtype': 'm.text',
          'body': 'Hallo',
          'm.relates_to': {
            'm.in_reply_to': {'event_id': r'$x'},
          },
        },
      );
      await mcp.call('forward_message', {
        'room_id': room,
        'event_id': r'$a',
        'to_room_ids': [other],
      });
      final sent = write('/send/');
      expect(sent.path, contains(other));
      expect(sent.body, {'msgtype': 'm.text', 'body': 'Hallo'});
    });

    test('Umfrage starten und abstimmen', () async {
      await mcp.call('create_poll', {
        'room_id': room,
        'question': 'Wann?',
        'answers': ['Fr', 'Sa'],
      });
      final poll = write('poll.start').body;
      mcp.requests.clear();
      message(r'$p', type: 'org.matrix.msc3381.poll.start', content: poll);
      await mcp.call('vote_poll', {
        'room_id': room,
        'event_id': r'$p',
        'answer_ids': ['2'],
      });
      expect(write('poll.response').body['org.matrix.msc3381.poll.response'], {
        'answers': ['2'],
      });
      await toolError(
        () => mcp.call('vote_poll', {
          'room_id': room,
          'event_id': r'$p',
          'answer_ids': ['9'],
        }),
      );
    });

    test('Datei senden; fehlt eine, geht keine raus', () async {
      final folder = await Directory.systemTemp.createTemp('mcp');
      addTearDown(() => folder.delete(recursive: true));
      final path = await folder.resolveSymbolicLinks();
      uploadFolder = () async => path;
      final secret = await toolError(
        () => mcp.call('send_files', {
          'room_id': room,
          'paths': ['/etc/hosts'],
        }),
      );
      expect(secret, contains('not in the Downloads folder'));
      final file = File('${folder.path}/liste.txt')..writeAsStringSync('Milch');
      final error = await toolError(
        () => mcp.call('send_files', {
          'room_id': room,
          'paths': [file.path, '${folder.path}/fehlt.txt'],
        }),
      );
      expect(error, contains('Downloads'));
      expect(mcp.writes, isEmpty);
      mcp.answers['/upload'] = (_) => {'content_uri': 'mxc://example.org/x'};
      await mcp.call('send_files', {
        'room_id': room,
        'paths': [file.path],
        'caption': 'Einkauf',
      });
      final body = write('/send/').body;
      expect(body['body'], 'Einkauf');
      expect(body['filename'], 'liste.txt');
      expect(body['url'], 'mxc://example.org/x');
    });

    test('planen, anzeigen, abbrechen', () async {
      final at = DateTime.now().add(const Duration(hours: 2));
      mcp.answers['/send/m.room.message'] = (_) => {'delay_id': 'd1'};
      final result = await mcp.call('schedule_message', {
        'room_id': room,
        'text': 'Später',
        'send_at': at.toIso8601String(),
      });
      expect(result['id'], 'd1');
      expect(write('/send/').body['body'], 'Später');
      await toolError(
        () => mcp.call('schedule_message', {
          'room_id': room,
          'text': 'Zu spät',
          'send_at': '2020-01-01T10:00',
        }),
      );
      mcp.answers['/delayed_events/d1'] = (_) => <String, Object?>{};
      mcp.answers['/delayed_events'] = (_) => {
        'delayed_events': [
          {
            'delay_id': 'd1',
            'room_id': room,
            'type': 'm.room.message',
            'delay': 7200000,
            'running_since': DateTime.now().millisecondsSinceEpoch,
            'content': {'msgtype': 'm.text', 'body': 'Später'},
          },
        ],
      };
      final list = await mcp.call('list_scheduled_messages');
      expect((list['messages'] as List).single, containsPair('text', 'Später'));
      mcp.requests.clear();
      await mcp.call('change_scheduled_message', {
        'id': 'd1',
        'action': 'cancel',
      });
      expect(write('/delayed_events/d1').method, 'POST');
    });
  });

  group('Kontakte', () {
    setUp(() {
      mcp.addRoom(room, members: {me: 100, anna: 100}, direct: anna);
      mcp.addRoom(other, members: {me: 100, waBen: 100}, direct: waBen);
    });

    test('umbenennen betrifft nur die eigenen Account-Daten', () async {
      await mcp.call('rename_contact', {'contact': anna, 'name': 'Annchen'});
      expect(mcp.writes, hasLength(1));
      expect(mcp.writes.single.path, contains('/account_data/'));
      expect('${mcp.writes.single.body}', contains('Annchen'));
    });

    test('zusammenführen und trennen', () async {
      await mcp.call('merge_contacts', {'contact': anna, 'other': waBen});
      expect(mcp.writes.every((r) => r.path.contains('/account_data/')), true);
      expect('${mcp.writes.first.body}', contains(waBen));
      final error = await toolError(
        () =>
            mcp.call('split_contact', {'contact': '@fremd:x.y', 'part': anna}),
      );
      expect(error, contains('Unknown contact'));
    });
  });

  test('update_profile setzt den Namen', () async {
    await mcp.call('update_profile', {'display_name': 'Denny'});
    expect(write('/profile/$me/displayname').body, {'displayname': 'Denny'});
  });
}
