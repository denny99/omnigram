import 'package:fluffychat/mcp/mcp_protocol.dart';
import 'package:fluffychat/mcp/messenger_tools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'mcp_test_client.dart';

void main() {
  final tools = MessengerTools(() => null).tools;

  test('Namen sind eindeutig, alle Werkzeuge beschrieben und eingestuft', () {
    final names = [for (final t in tools) t.name];
    expect(names.toSet(), hasLength(names.length));
    for (final tool in tools) {
      expect(tool.name, matches(RegExp(r'^[a-z][a-z_]+$')));
      expect(tool.description, isNotEmpty);
      expect(tool.annotations?['readOnlyHint'], isA<bool>(), reason: tool.name);
      expect(tool.annotations?['destructiveHint'], isA<bool>());
      final properties = tool.inputSchema['properties'] as Map;
      expect(
        properties.keys,
        containsAll(tool.inputSchema['required'] as List? ?? const []),
        reason: tool.name,
      );
    }
  });

  test('was löscht, entfernt oder sperrt, ist als solches markiert', () {
    expect(
      {
        for (final t in tools)
          if (t.annotations?['destructiveHint'] == true) t.name,
      },
      {
        'enable_encryption',
        'upgrade_chat',
        'remove_member',
        'clear_chat',
        'delete_chat',
        'block_user',
        'delete_messages',
        'end_poll',
        'update_mail_settings',
      },
    );
  });

  group('jedes Werkzeug', () {
    late McpTestClient mcp;
    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      sqfliteFfiInit();
    });
    setUp(() async => mcp = await McpTestClient.create());
    tearDown(() => mcp.client.dispose(closeDatabase: true));

    test('mit Pflichtfeldern prüft sie, bevor es etwas ändert', () async {
      for (final tool in tools) {
        final required = tool.inputSchema['required'] as List? ?? const [];
        if (required.isEmpty) continue;
        await expectLater(
          mcp.tools.callTool(tool.name, const {}),
          throwsA(
            isA<McpToolException>().having(
              (e) => e.message,
              'message',
              isNot(contains('Unknown tool')),
            ),
          ),
          reason: tool.name,
        );
      }
      expect(mcp.writes, isEmpty);
    });
  });
}
