import 'dart:convert';
import 'dart:io';

import 'package:fluffychat/home_widgets/home_widget_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Adresse eines Raums führt mit Konto in den Chat', () {
    final url = HomeWidgetLink.roomId('!a b+c:example.org', 'omnigram-2');
    final route = Uri.parse(homeWidgetRoute(Uri.parse(url))!);
    expect(route.pathSegments, ['rooms', '!a b+c:example.org']);
    expect(route.queryParameters, {'client': 'omnigram-2'});
  });

  test('Alle Adressen der Beispieldatei haben ein Ziel', () {
    final json = jsonDecode(
      File('test/fixtures/home_widgets/snapshot_v1.json').readAsStringSync(),
    );
    final urls = <String>[];
    void collect(Object? value) {
      if (value is List) value.forEach(collect);
      if (value is! Map) return;
      if (value['url'] case final String url) urls.add(url);
      value.values.forEach(collect);
    }

    collect(json);
    expect(urls, isNotEmpty);
    for (final url in urls) {
      expect(homeWidgetRoute(Uri.parse(url)), isNot('/rooms'), reason: url);
    }
  });

  test('Spaces, Netze, Neuer Chat und eine Person ohne Chat', () {
    String? route(String url) =>
        homeWidgetRoute(Uri.parse('com.deltastone.chat-dev://widget/$url'));
    expect(Uri.parse(route('space?id=!s%3Ax&client=a')!).queryParameters, {
      'spaceId': '!s:x',
      'client': 'a',
    });
    expect(route('networks'), '/rooms/settings/networks');
    expect(route('new'), '/rooms/newprivatechat');
    expect(route('person?key=abc&client=a'), '/rooms/person/abc?client=a');
  });

  test('Unsinn landet in der Chatliste, Fremdes bleibt liegen', () {
    expect(
      homeWidgetRoute(
        Uri.parse('com.deltastone.chat-dev://widget/room?id=../x'),
      ),
      '/rooms',
    );
    expect(
      homeWidgetRoute(Uri.parse('com.deltastone.chat-dev://chat/@a:x')),
      isNull,
    );
    expect(homeWidgetRoute(Uri.parse('matrix:roomid/a:x')), isNull);
  });
}
