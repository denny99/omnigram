// ignore_for_file: invalid_use_of_internal_member

import 'package:fluffychat/home_widgets/home_widget_link.dart';
import 'package:fluffychat/pages/chat_list/chat_list.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/widgets/fluffy_chat_app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../utils/test_client.dart';

/// Ein Tipp auf ein Homescreen-Widget öffnet den Space oder alle Chats, auch
/// wenn sich die Route dabei nicht ändert.
void main() {
  late Client client;
  GoRouter router() => FluffyChatApp.router;
  const phone = Size(400, 800);
  const desktop = Size(1400, 900);

  setUpAll(() async {
    client = await prepareTestClient(loggedIn: true);
    client.backgroundSync = false;
    // Wie in messenger_bottom_bar_test.dart: außerhalb der Fake-Zeit aufbauen.
    PersonChats.of(client);
    await client.getProfileFromUserId(client.userID!);
    await Future<void>.delayed(const Duration(seconds: 2));
    for (final id in ['!eins:x', '!zwei:x']) {
      final space = Room(
        id: RoomId(id),
        client: client,
        membership: Membership.join,
      );
      space.setState(
        StrippedStateEvent(
          type: EventTypes.RoomCreate,
          content: {'type': 'm.space'},
          senderId: UserId('@a:x'),
          stateKey: '',
        ),
      );
      space.partial = false; // kein Nachladen aus der Datenbank beim Öffnen
      client.rooms.add(space);
    }
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpApp(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Der Router gehört der App und behält seine Route über Tests hinweg.
    router().go('/rooms');
    await tester.pumpWidget(
      FluffyChatApp(
        clients: [client],
        store: await SharedPreferences.getInstance(),
        appLockSettings: (pincode: null, useBiometrics: false),
      ),
    );
    await settle(tester);
  }

  Future<void> unpump(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // Die Kontaktsuche fragt nach Bridge-Bots, mit 5 s Frist.
    await tester.pump(const Duration(seconds: 6));
  }

  ChatListController list(WidgetTester tester) =>
      tester.state(find.byType(ChatList, skipOffstage: false));
  String? space(WidgetTester tester) => list(tester).activeSpaceId;

  Uri widgetUri(String target) =>
      Uri.parse('${HomeWidgetLink.scheme}://${HomeWidgetLink.host}/$target');
  final one = widgetUri('space?id=!eins:x&client=a');

  // So kommt ein Tipp bei offener App unter Android an (navigationChannel) …
  Future<void> push(WidgetTester tester, Uri uri) async {
    await router().routeInformationProvider.didPushRouteInformation(
      RouteInformation(uri: uri),
    );
    await settle(tester);
  }

  // … und so über den Kanal der Widgets (iPhone, MatrixState).
  Future<void> open(WidgetTester tester, Uri uri) async {
    router().go(uri.toString());
    await settle(tester);
  }

  for (final (name, tap) in [('Router', push), ('Kanal', open)]) {
    testWidgets('$name: derselbe Space geht nach „Zurück“ wieder auf', (
      tester,
    ) async {
      await pumpApp(tester, phone);
      await tap(tester, one);
      expect(space(tester), '!eins:x');
      list(tester).clearActiveSpace();
      await settle(tester);
      expect(space(tester), isNull);
      await tap(tester, one);
      expect(space(tester), '!eins:x');

      // Inzwischen in der App den Space gewechselt.
      await list(tester).setActiveSpace('!zwei:x');
      await tap(tester, one);
      expect(space(tester), '!eins:x');
      await unpump(tester);
    });

    testWidgets('$name: „Chats“ schließt den Space aus dem Widget', (
      tester,
    ) async {
      await pumpApp(tester, phone);
      await tap(tester, one);
      await tap(tester, widgetUri('chats'));
      expect(space(tester), isNull);
      await unpump(tester);
    });

    testWidgets('$name: „Chats“ schließt einen in der App geöffneten Space', (
      tester,
    ) async {
      await pumpApp(tester, phone);
      await list(tester).setActiveSpace('!zwei:x');
      await tap(tester, widgetUri('chats'));
      expect(space(tester), isNull);
      await unpump(tester);
    });
  }

  for (final (name, size) in [('Handy', phone), ('Spaltenmodus', desktop)]) {
    testWidgets('$name: in der App bleibt der Space beim Wechseln offen', (
      tester,
    ) async {
      await pumpApp(tester, size);
      await push(tester, one);
      for (final route in ['/rooms/newprivatechat', '/rooms']) {
        router().go(route);
        await settle(tester);
        expect(space(tester), '!eins:x', reason: route);
      }
      await unpump(tester);
    });
  }
}
