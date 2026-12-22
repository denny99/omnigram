import 'package:fluffychat/contacts/contact_index.dart';
import 'package:fluffychat/mcp/group_tools.dart';
import 'package:fluffychat/mcp/tool_support.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:fluffychat/pages/new_group/group_home.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'mcp_test_client.dart';

const room = '!r:example.org';
const anna = '@anna:example.org';
const waBen = '@whatsapp_491701234567:example.org';
const waCleo = '@whatsapp_491707654321:example.org';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    syncTimeout = const Duration(milliseconds: 20);
  });

  late McpTestClient mcp;
  setUp(() async => mcp = await McpTestClient.create());
  tearDown(() => mcp.client.dispose(closeDatabase: true));

  SentRequest write(String part) =>
      mcp.writes.singleWhere((r) => r.path.contains(part));

  group('create_group', () {
    test('Matrix: Name, Leute, Verschlüsselung und Thema', () async {
      final result = await mcp.call('create_group', {
        'name': 'Skat',
        'members': [anna],
        'topic': 'Freitags',
      });
      expect(result['room_id'], '!new:example.org');
      expect(result['warnings'], isNull);
      final body = write('/createRoom').body;
      expect(body['name'], 'Skat');
      expect(body['invite'], [anna]);
      expect(body['preset'], 'private_chat');
      expect(
        (body['initial_state'] as List).map((s) => (s as Map)['type']),
        contains(EventTypes.Encryption),
      );
      expect(write('/state/m.room.topic').body, {'topic': 'Freitags'});
    });

    test('Ghosts kommen nie in eine Matrix-Gruppe', () async {
      final error = await toolError(
        () => mcp.call('create_group', {
          'name': 'Gemischt',
          'members': [anna, waBen],
        }),
      );
      expect(error, contains('whatsapp'));
      expect(mcp.writes, isEmpty);
    });

    test('scheitert das Thema, ist die Gruppe trotzdem gemeldet', () async {
      mcp.answers['/state/m.room.topic'] = (_) => throw Exception('weg');
      final result = await mcp.call('create_group', {
        'name': 'Skat',
        'topic': 'x',
      });
      expect(result['room_id'], '!new:example.org');
      expect(result['warnings'], hasLength(1));
    });

    group('WhatsApp', () {
      const type = BridgeGroupType(
        id: 'group',
        name: GroupFieldCapability(allowed: true, required: true),
        participants: GroupFieldCapability(
          allowed: true,
          required: true,
          minLength: 1,
        ),
      );
      setUp(() {
        provisioningOf = (client, spec) => BridgeProvisioning(
          homeserver: client.homeserver!,
          slug: spec.slug!,
          userId: client.userID!,
          accessToken: () => 'test',
          httpClient: client.httpClient,
        );
        groupHomesLoader = (_) async => [
          GroupHome.matrix,
          GroupHome(
            network: ChatNetwork.whatsapp,
            spec: networkSpecs.first,
            types: const [type],
            accounts: const [NetworkAccount(id: '49', title: '+49')],
          ),
        ];
      });

      test('legt über die Bridge an, auch mit Telefonnummern', () async {
        mcp.addRoom('!portal:example.org');
        mcp.answers['/create_group/group'] = (_) => {
          'id': '123@g.us',
          'mxid': '!portal:example.org',
          'failed_participants': {
            '491707654321@s.whatsapp.net': {
              'reason': 'error 403',
              'user_mxid': waCleo,
            },
          },
        };
        final result = await mcp.call('create_group', {
          'network': 'whatsapp',
          'name': 'Grillen',
          'members': [waBen, '+49 170 7654321'],
        });
        expect(result['room_id'], '!portal:example.org');
        expect(result['failed_participants'], hasLength(1));
        final body = write('/create_group/group').body;
        expect(body['participants'], [waBen, waCleo]);
        expect(body['name'], {'name': 'Grillen'});
        expect(mcp.requests.any((r) => r.path.contains('/createRoom')), false);
      });

      test('prüft vorher, was die Bridge verlangt', () async {
        final error = await toolError(
          () => mcp.call('create_group', {
            'network': 'whatsapp',
            'members': [waBen],
          }),
        );
        expect(error.toLowerCase(), contains('name'));
        expect(mcp.writes, isEmpty);
      });

      test('lehnt Leute aus Matrix ab', () async {
        await toolError(
          () => mcp.call('create_group', {
            'network': 'whatsapp',
            'name': 'Grillen',
            'members': [anna],
          }),
        );
        expect(mcp.writes, isEmpty);
      });

      test('ein Fehler der Bridge rät zum Nachsehen', () async {
        mcp.answers['/create_group/group'] = (_) => throw Exception('weg');
        final error = await toolError(
          () => mcp.call('create_group', {
            'network': 'whatsapp',
            'name': 'Grillen',
            'members': [waBen],
          }),
        );
        expect(error, contains('list_chats'));
      });
    });
  });

  test('create_space legt einen Space mit den Chats an', () async {
    mcp.addRoom(room);
    await mcp.call('create_space', {
      'name': 'Familie',
      'room_ids': [room],
    });
    final body = write('/createRoom').body;
    expect(body['creation_content'], {'type': 'm.space'});
    expect(
      (body['initial_state'] as List).single,
      containsPair('state_key', room),
    );
  });

  group('invite_members', () {
    test('lädt in eine Matrix-Gruppe ein', () async {
      mcp.addRoom(room, members: {me: 100, '@bob:example.org': 0});
      final result = await mcp.call('invite_members', {
        'room_id': room,
        'members': [anna],
      });
      expect(result['invited'], [anna]);
      expect(write('/invite').body, {'user_id': anna});
    });

    test('erkennt das Netz einer Gruppe mit Namen an der Bridge', () async {
      mcp.addRoom(
        room,
        state: [
          (EventTypes.RoomName, '', {'name': 'Grillen'}),
          (
            'm.bridge',
            'x',
            {
              'protocol': {'id': 'whatsapp'},
            },
          ),
        ],
      );
      await toolError(
        () => mcp.call('invite_members', {
          'room_id': room,
          'members': [anna],
        }),
      );
      expect(mcp.writes, isEmpty);
      await mcp.call('invite_members', {
        'room_id': room,
        'members': ['+491701234567'],
      });
      expect(write('/invite').body, {'user_id': waBen});
    });
  });

  group('Mitglieder', () {
    test('kick, ban und unban', () async {
      mcp.addRoom(room, members: {me: 100, anna: 0});
      mcp.answers['/members'] = (_) => {
        'chunk': [
          {
            'type': 'm.room.member',
            'state_key': anna,
            'sender': anna,
            'event_id': r'$m',
            'room_id': room,
            'origin_server_ts': 1,
            'content': {'membership': 'join'},
          },
        ],
      };
      for (final action in ['kick', 'ban', 'unban']) {
        await mcp.call('remove_member', {
          'room_id': room,
          'user_id': anna,
          'action': action,
          'reason': 'Test',
        });
        expect(write('/$room/$action').body, {
          'user_id': anna,
          'reason': 'Test',
        });
      }
    });

    test('nie jemanden mit gleichem Rang', () async {
      mcp.addRoom(room, members: {me: 100, anna: 100});
      await toolError(
        () => mcp.call('remove_member', {'room_id': room, 'user_id': anna}),
      );
      await toolError(
        () => mcp.call('set_member_role', {
          'room_id': room,
          'user_id': anna,
          'role': 'member',
        }),
      );
      expect(mcp.writes, isEmpty);
    });

    test('Rolle setzen lässt die anderen stehen', () async {
      mcp.addRoom(room, members: {me: 100, anna: 0, '@bob:example.org': 50});
      await mcp.call('set_member_role', {
        'room_id': room,
        'user_id': anna,
        'role': 'admin',
      });
      expect(write('/state/m.room.power_levels').body['users'], {
        me: 100,
        anna: 100,
        '@bob:example.org': 50,
      });
    });
  });

  test('set_chat_permissions ändert nur die eine Stufe', () async {
    mcp.addRoom(room);
    await mcp.call('set_chat_permissions', {
      'room_id': room,
      'action': 'invite',
      'level': 50,
    });
    final body = write('/state/m.room.power_levels').body;
    expect(body['invite'], 50);
    expect(body['kick'], 50);
    expect(body['users'], {me: 100});
    await toolError(
      () => mcp.call('set_chat_permissions', {
        'room_id': room,
        'action': 'invit',
        'level': 50,
      }),
    );
  });

  group('update_chat', () {
    test('Name und Thema für alle', () async {
      mcp.addRoom(room);
      final result = await mcp.call('update_chat', {
        'room_id': room,
        'name': 'Neu',
        'topic': '',
      });
      expect(result['changed'], ['name', 'topic']);
      expect(write('/state/m.room.name').body, {'name': 'Neu'});
      expect(write('/state/m.room.topic').body, {'topic': ''});
    });

    test('ohne Recht ändert sich nichts', () async {
      mcp.addRoom(room, members: {me: 0});
      await toolError(
        () => mcp.call('update_chat', {'room_id': room, 'name': 'Neu'}),
      );
      expect(mcp.writes, isEmpty);
    });

    test('ein Einzelchat bekommt keinen Raumnamen', () async {
      mcp.addRoom(room, members: {me: 100, anna: 100}, direct: anna);
      final error = await toolError(
        () => mcp.call('update_chat', {'room_id': room, 'name': 'Neu'}),
      );
      expect(error, contains('rename_contact'));
    });

    test('selbstlöschend nur mit erlaubter Zeit', () async {
      mcp.addRoom(
        room,
        state: [
          (
            'com.beeper.room_features',
            'x',
            {
              'disappearing_timer': {
                'types': ['after_send'],
                'timers': [86400000],
              },
            },
          ),
        ],
      );
      await toolError(
        () =>
            mcp.call('update_chat', {'room_id': room, 'disappearing_hours': 5}),
      );
      await mcp.call('update_chat', {
        'room_id': room,
        'disappearing_hours': 24,
      });
      expect(write('com.beeper.disappearing_timer').body, {
        'type': 'after_send',
        'timer': 86400000,
      });
    });
  });
}
