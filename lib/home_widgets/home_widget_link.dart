import 'package:matrix/matrix.dart';

/// Adressen, die ein Homescreen-Widget beim Antippen öffnet
/// (docs/HOME_WIDGETS.md, „Antippen“). Gebaut wird die Adresse hier, das
/// Widget reicht sie nur zurück.
abstract final class HomeWidgetLink {
  /// Eigener Host: `…://chat/` gehört den Einladungslinks
  /// (AppConfig.deepLinkPrefix), und `matrix:` verliert das Konto.
  static const scheme = 'com.deltastone.chat-dev';
  static const host = 'widget';

  static String room(Room room) => roomId(room.id, room.client.clientName);

  static String roomId(String id, String clientName) =>
      _url('room', {'id': id, 'client': clientName});

  static String person(String key, Client client) =>
      _url('person', {'key': key, 'client': client.clientName});

  static String space(Room space) =>
      _url('space', {'id': space.id, 'client': space.client.clientName});

  static String _url(String target, Map<String, String> query) =>
      Uri(scheme: scheme, host: host, path: '/$target', queryParameters: query)
          // `+` für Leerzeichen kennt nur Dart, `%20` jeder.
          .toString()
          .replaceAll('+', '%20');
}

/// Route zu einer Adresse aus [HomeWidgetLink]; null, wenn [uri] keine ist.
/// Unbekanntes und Unvollständiges führt in die Chatliste.
String? homeWidgetRoute(Uri uri) {
  if (uri.scheme != HomeWidgetLink.scheme || uri.host != HomeWidgetLink.host) {
    return null;
  }
  final query = uri.queryParameters;
  final client = {'client': ?query['client']};
  String route(String path, [Map<String, String> more = const {}]) {
    final all = {...more, ...client};
    return Uri(
      path: path,
      queryParameters: all.isEmpty ? null : all,
    ).toString();
  }

  final id = query['id'];
  final key = query['key'];
  return switch (uri.pathSegments.firstOrNull) {
    'room' when id != null && id.startsWith('!') => route('/rooms/$id'),
    'person' when key != null && key.isNotEmpty => route('/rooms/person/$key'),
    'space' when id != null && id.startsWith('!') => route('/rooms', {
      'spaceId': id,
    }),
    'new' => route('/rooms/newprivatechat'),
    'networks' => route('/rooms/settings/networks'),
    _ => route('/rooms'),
  };
}
