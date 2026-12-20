import 'package:fluffychat/mcp/messenger_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Neueste zuerst, wie timeline.events.
  final ids = ['e9', 'e8', 'e7', 'e6', 'e5', 'e4', 'e3', 'e2', 'e1'];
  String id(String e) => e;

  group('pageOfMessages', () {
    test('ohne before: die neuesten', () {
      final page = pageOfMessages(ids, id, limit: 3);
      expect(page.found, true);
      expect(page.messages, ['e9', 'e8', 'e7']);
    });

    test('mit before: die direkt älteren, ohne before selbst', () {
      final page = pageOfMessages(ids, id, before: 'e7', limit: 3);
      expect(page.found, true);
      expect(page.messages, ['e6', 'e5', 'e4']);
    });

    test('mit before am Anfang der Geschichte: weniger als limit', () {
      final page = pageOfMessages(ids, id, before: 'e2', limit: 5);
      expect(page.found, true);
      expect(page.messages, ['e1']);
    });

    test('before nicht geladen: found false', () {
      final page = pageOfMessages(ids, id, before: 'e0', limit: 3);
      expect(page.found, false);
      expect(page.messages, isEmpty);
    });

    test('mit Suche: nur Treffer, neueste zuerst', () {
      final page = pageOfMessages(
        ids,
        id,
        limit: 2,
        matches: (e) => int.parse(e.substring(1)).isOdd,
      );
      expect(page.messages, ['e9', 'e7']);
    });

    test('Suche und before zusammen: Treffer älter als before', () {
      final page = pageOfMessages(
        ids,
        id,
        before: 'e5',
        limit: 5,
        matches: (e) => int.parse(e.substring(1)).isOdd,
      );
      expect(page.messages, ['e3', 'e1']);
    });
  });
}
