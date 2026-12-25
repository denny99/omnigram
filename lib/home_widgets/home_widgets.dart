import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:collection/collection.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/networks/network_accounts.dart';
import 'package:fluffychat/person_chat/delete_on_read.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/utils/messenger_keepalive.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home_widget_builder.dart';
import 'home_widget_privacy.dart';
import 'home_widget_push.dart';
import 'home_widget_sections.dart';
import 'home_widget_writer.dart';

/// Hält die Daten der Homescreen-Widgets auf iPhone und Android aktuell
/// (docs/HOME_WIDGETS.md). Hängt am Personen-Index, der nach jedem Sync mit
/// Raum-Updates neu entsteht.
abstract final class HomeWidgets {
  static const channel = MethodChannel('com.deltastone.chat/home_widgets');

  static bool get supported => PlatformInfos.isMobile;

  /// So oft wird im Vordergrund höchstens geschrieben; beim Wechsel in den
  /// Hintergrund sofort ([flush]).
  static const _interval = Duration(seconds: 5);

  static final _clients = <String, Client>{};
  static final _loginSubs = <String, StreamSubscription>{};
  static Timer? _timer;

  /// Alles, was Dateien schreibt, läuft nacheinander.
  static Future<void> _queue = Future.value();
  static Future<void>? _waitingFlush;
  static HomeWidgetWriter? _writer;
  static Color? _seed;

  static void watch(Client client) {
    if (!supported || identical(_clients[client.clientName], client)) return;
    if (_clients[client.clientName] case final old?) unwatch(old);
    _clients[client.clientName] = client;
    PersonChats.of(client).index.addListener(schedule);
    _loginSubs[client.clientName] = client.onLoginStateChanged.stream.listen(
      (_) => schedule(),
    );
    schedule();
  }

  /// Nach dem Abmelden; ohne weiteres Konto bleiben nur die Texte stehen.
  static void unwatch(Client client) {
    if (_clients.remove(client.clientName) == null) return;
    PersonChats.of(client).index.removeListener(schedule);
    _loginSubs.remove(client.clientName)?.cancel();
    schedule();
  }

  /// Die Farbe, aus der das Theme der App entsteht (ThemeBuilder).
  static void setSeed(Color? seed) {
    if (!supported || seed == _seed) return;
    _seed = seed;
    schedule();
  }

  /// Nicht zurücksetzen, wenn der Timer schon läuft: Bei Sync-Verkehr liefe
  /// er sonst nie ab.
  static void schedule() {
    if (!supported) return;
    _timer ??= Timer(_interval, () => unawaited(flush()));
  }

  /// Schreibt jetzt, nach allem, was schon ansteht.
  static Future<void> flush() {
    if (!supported) return Future.value();
    _timer?.cancel();
    _timer = null;
    return _waitingFlush ??= _enqueue(() {
      _waitingFlush = null;
      return _write();
    });
  }

  static Future<void> _enqueue(Future<void> Function() job) =>
      _queue = _queue.then((_) => job()).catchError((Object e, StackTrace s) {
        Logs().w('Widgets nicht aktualisiert', e, s);
      });

  static Future<void> _write() async {
    final clients = _clients.values.where((c) => c.isLogged()).toList();
    // Vor dem ersten fertigen Index nichts überschreiben.
    if (clients.any((c) => !PersonChats.of(c).index.value.ready)) return;
    for (final client in clients) {
      if (await _loadMembers(client)) PersonChats.of(client).rebuild();
    }
    final accounts = [
      for (final client in clients)
        (client: client, index: PersonChats.of(client).index.value),
    ];
    final writer = _writer ??= await _createWriter();
    if (writer == null) return;

    final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
    for (final client in clients) {
      await _loadStates(homeWidgetRoomsToLoad(client));
    }
    final networks = await _networks(writer, clients, l10n);
    final privacy = HomeWidgetPrivacy.effective(hasAppLock: await hasAppLock());
    HomeWidgetSnapshot build() => buildHomeWidgetSnapshot(
      accounts: accounts,
      l10n: l10n,
      privacy: privacy,
      light: FluffyThemes.colorSchemeOf(Brightness.light, _seed),
      dark: FluffyThemes.colorSchemeOf(Brightness.dark, _seed),
      now: DateTime.now(),
      networks: networks,
      reminder: _reminder(l10n),
    );

    var snapshot = build();
    // Den Zustand (etwa den Timer selbstlöschender Nachrichten) lädt das SDK
    // sonst erst beim Öffnen eines Chats.
    final partial = snapshot.partialRooms;
    if (partial.isNotEmpty) {
      await _loadStates(partial);
      snapshot = build();
    }
    await writer.write(snapshot);
  }

  static final _membersLoaded = Expando<bool>();

  /// Holt Namen und Bilder der Gegenüber aus der Datenbank. Nach einem Start
  /// kennt das SDK sie erst, wenn man den Chat öffnet oder jemand schreibt; bis
  /// dahin stünde „Signal 1234…“ im Widget, und Gruppen fehlte das Netz-Logo.
  static Future<bool> _loadMembers(Client client) async {
    var loaded = false;
    final rooms = client.rooms
        .where((r) => r.lastEvent != null && !r.isSpace)
        .sortedBy((r) => r.lastEvent!.originServerTs)
        .reversed
        .take(200);
    for (final room in rooms) {
      if (_membersLoaded[room] ?? false) continue;
      _membersLoaded[room] = true;
      final ids = <String>{
        ?room.directChatMatrixID,
        ...?room.summary.mHeroes,
        room.lastEvent!.senderId,
      }..remove(client.userID);
      for (final id in ids) {
        if (room.getState(EventTypes.RoomMember, id) != null) continue;
        // Nur aus der Datenbank: Hunderte Anfragen an den Server beim Start
        // wären zu viel.
        final user = await room.requestUser(
          UserId(id),
          ignoreErrors: true,
          requestState: false,
          requestProfile: false,
        );
        loaded |= user != null;
      }
    }
    return loaded;
  }

  static Future<void> _loadStates(Iterable<Room> rooms) async {
    for (final room in rooms) {
      await room.postLoad();
    }
  }

  static const _networksMaxAge = Duration(minutes: 15);
  static final _overviews = <String, List<NetworkOverview>>{};
  static DateTime? _networksAt;

  /// Der Stand der Netze, höchstens alle 15 Minuten frisch. Das Schreiben
  /// wartet nicht auf die Antworten: Bis sie da sind, gilt der letzte Stand,
  /// nach einem Neustart der aus der Datei.
  static Future<List<Map<String, Object?>>> _networks(
    HomeWidgetWriter writer,
    List<Client> clients,
    L10n l10n,
  ) async {
    final now = DateTime.now();
    final at = _networksAt;
    if (at == null || now.difference(at) > _networksMaxAge) {
      _networksAt = now;
      unawaited(_loadNetworks(clients));
    }
    if (_overviews.isEmpty) return writer.storedList('networks');
    return [
      for (final client in clients)
        for (final overview in _overviews[client.clientName] ?? const [])
          ?homeWidgetNetwork(overview, client, l10n),
    ];
  }

  /// Von der Provisioning-API, für Discord und Google Chat der gespeicherte
  /// Stand; in einen Bot-Chat schreibt das nie.
  static Future<void> _loadNetworks(List<Client> clients) async {
    try {
      final store = await SharedPreferences.getInstance();
      for (final client in clients) {
        _overviews[client.clientName] = await Future.wait([
          for (final spec in networkSpecs)
            loadNetworkOverview(client, store, spec),
        ]).timeout(const Duration(seconds: 30));
      }
      schedule();
    } catch (e, s) {
      Logs().w('Netze für die Widgets nicht geladen', e, s);
    }
  }

  /// Die nächste Erinnerung, WhatsApp und Signal zu öffnen; sie gibt es nur
  /// auf dem iPhone.
  static Map<String, Object?>? _reminder(L10n l10n) => PlatformInfos.isIOS
      ? {
          'title': l10n.homeWidgetReminder,
          'time': MessengerKeepalive.nextDates(
            DateTime.now(),
            count: 1,
          ).first.millisecondsSinceEpoch,
        }
      : null;

  /// Android: eine Nachricht aus einem Push. Solange die App nicht vorn ist,
  /// läuft kein Sync, der sie in die Widgets brächte. Auf dem iPhone macht
  /// das die Notification Service Extension.
  static Future<void> pushed(
    Event event, {
    required String title,
    required String? preview,
  }) async {
    if (!PlatformInfos.isAndroid) return;
    // Eine Bearbeitung ist keine neue Nachricht.
    if (event.relationshipType == RelationshipTypes.edit) return;
    final push = HomeWidgetPush(
      client: event.room.client.clientName,
      roomId: event.room.id,
      time: event.originServerTs.millisecondsSinceEpoch,
      title: title,
      preview: isDeleteOnReadContent(event.content)
          ? null
          : preview?.replaceAll(RegExp(r'\s+'), ' ').trim(),
    );
    await _enqueue(() async {
      await (_writer ??= await _createWriter())?.applyPush(push);
    });
  }

  /// Android: Der Server meldet, dass anderswo gelesen wurde. [isRead] gilt
  /// für die Räume von [client].
  static Future<void> readElsewhere(
    Client client,
    bool Function(String roomId) isRead,
  ) async {
    if (!PlatformInfos.isAndroid) return;
    await _enqueue(() async {
      await (_writer ??= await _createWriter())?.applyRead(
        client.clientName,
        isRead,
      );
    });
  }

  static Future<HomeWidgetWriter?> _createWriter() async {
    try {
      final path = await channel.invokeMethod<String>('directory');
      if (path == null) return null;
      return HomeWidgetWriter(
        Directory(path),
        reload: () => channel.invokeMethod<void>('reload'),
      );
    } on MissingPluginException {
      return null;
    }
  }

  /// Ob eine PIN für die App-Sperre gesetzt ist (wie AppLock). Lässt sich das
  /// nicht lesen, gilt die vorsichtige Antwort.
  static Future<bool> hasAppLock() async {
    try {
      final pin = await const FlutterSecureStorage().read(
        key: 'chat.fluffy.app_lock',
      );
      return pin != null && pin.length >= 4 && int.tryParse(pin) != null;
    } catch (e, s) {
      Logs().w('App-Sperre für die Widgets nicht lesbar', e, s);
      return true;
    }
  }

  /// Angetippte Widgets, die nicht über den Router kommen: unter Android,
  /// wenn die Engine beim Antippen schon ohne Oberfläche lief, auf dem iPhone
  /// bei beendeter App.
  static void listen(void Function(Uri uri) open) {
    if (!supported) return;
    void handle(Object? url) {
      final uri = url is String ? Uri.tryParse(url) : null;
      if (uri != null) open(uri);
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') handle(call.arguments);
    });
    channel
        .invokeMethod<String>('takePending')
        .then(
          handle,
          onError: (Object e) {
            if (e is! MissingPluginException) Logs().w('Widget-Adresse', e);
          },
        );
  }
}
