import 'dart:convert';

import 'package:fluffychat/mcp/mcp_protocol.dart';
import 'package:fluffychat/mcp/messenger_tools.dart';
import 'package:fluffychat/mcp/tool_support.dart';
import 'package:fluffychat/networks/provisioning.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const me = '@denny:example.org';

typedef SentRequest = ({String method, String path, Map<String, Object?> body});

/// Ein Client an einem nachgebauten Matrix-Server, der jede Anfrage merkt,
/// und die MCP-Werkzeuge darauf.
class McpTestClient {
  final Client client;
  final List<SentRequest> requests;

  /// Antworten je Pfadende, sonst eine allgemeine.
  final Map<String, Object? Function(SentRequest request)> answers;

  McpTestClient._(this.client, this.requests, this.answers);

  static var _count = 0;

  static Future<McpTestClient> create() async {
    final requests = <SentRequest>[];
    final answers = <String, Object? Function(SentRequest request)>{
      '/client/versions': (_) => {
        'versions': ['v1.11'],
      },
    };
    final name = 'mcp${_count++}';
    final client = Client(
      name,
      httpClient: MockClient((request) async {
        Object? body;
        try {
          body = jsonDecode(request.body);
        } catch (_) {
          body = null;
        }
        final sent = (
          method: request.method,
          path: Uri.decodeFull(request.url.path),
          body: body is Map<String, Object?> ? body : <String, Object?>{},
        );
        requests.add(sent);
        for (final MapEntry(:key, :value) in answers.entries) {
          if (!sent.path.contains(key)) continue;
          final answer = value(sent);
          if (answer is http.Response) return answer;
          return http.Response(jsonEncode(answer), 200);
        }
        if (sent.method == 'GET' && sent.path.contains('/state/')) {
          return http.Response(
            jsonEncode({'errcode': 'M_NOT_FOUND', 'error': 'fehlt'}),
            404,
          );
        }
        return http.Response(
          jsonEncode({
            'event_id': r'$sent',
            'room_id': '!new:example.org',
            'chunk': <Object?>[],
          }),
          200,
        );
      }),
      database: await MatrixSdkDatabase.init(
        name,
        database: await databaseFactoryFfi.openDatabase(
          ':memory:',
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    client.homeserver = Uri.parse('https://matrix.example.org');
    client.accessToken = 'test';
    client.userID = UserId(me);
    return McpTestClient._(client, requests, answers);
  }

  late final tools = MessengerTools(() => client);

  Future<Map<String, Object?>> call(
    String tool, [
    Map<String, Object?> args = const {},
  ]) async {
    final result = await tools.callTool(tool, args);
    return jsonDecode(result.text) as Map<String, Object?>;
  }

  /// Die Anfragen, die etwas ändern.
  List<SentRequest> get writes =>
      requests.where((r) => r.method != 'GET').toList();

  Room addRoom(
    String id, {
    Map<String, int> members = const {me: 100},
    Map<String, Object?> powerLevels = const {},
    String? direct,
    String? type,
    Membership membership = Membership.join,
    List<(String, String, Map<String, Object?>)> state = const [],
  }) {
    final room = Room(
      id: RoomId(id),
      client: client,
      membership: membership,
      summary: RoomSummary.fromJson({
        'm.joined_member_count': members.length,
        'm.invited_member_count': 0,
        'm.heroes': [
          for (final m in members.keys)
            if (m != me) m,
        ],
      }),
    );
    client.rooms.add(room);
    void set(String type, String key, Map<String, Object?> content) =>
        // ignore: invalid_use_of_internal_member
        room.setState(
          StrippedStateEvent(
            type: type,
            stateKey: key,
            content: content,
            senderId: UserId(me),
          ),
        );
    set(EventTypes.RoomCreate, '', {'room_version': '10', 'type': ?type});
    set(EventTypes.RoomPowerLevels, '', {
      'users': members,
      'users_default': 0,
      'state_default': 50,
      'invite': 0,
      'kick': 50,
      'ban': 50,
      ...powerLevels,
    });
    for (final user in members.keys) {
      set(EventTypes.RoomMember, user, {'membership': 'join'});
    }
    for (final (type, key, content) in state) {
      set(type, key, content);
    }
    if (direct != null) {
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          ...?client.accountData['m.direct']?.content,
          direct: [id],
        },
      );
    }
    return room;
  }
}

/// Die Provisioning-API der Bridges geht an denselben nachgebauten Server.
void useMockProvisioning() =>
    provisioningOf = (client, spec) => BridgeProvisioning(
      homeserver: client.homeserver!,
      slug: spec.slug!,
      userId: client.userID!,
      accessToken: () => 'test',
      httpClient: client.httpClient,
    );

/// Erwartet einen Fehler des Werkzeugs und gibt seinen Text zurück.
Future<String> toolError(Future<Object?> Function() call) async {
  try {
    await call();
  } on McpToolException catch (e) {
    return e.message;
  }
  throw StateError('Kein Fehler');
}
