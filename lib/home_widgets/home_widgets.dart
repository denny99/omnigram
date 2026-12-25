import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/person_chat/person_chats.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:matrix/matrix.dart';

import 'home_widget_builder.dart';
import 'home_widget_privacy.dart';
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
  static Future<void>? _running;
  static bool _again = false;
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

  /// Schreibt jetzt. Läuft schon ein Schreiben, danach noch einmal.
  static Future<void> flush() {
    if (!supported) return Future.value();
    _timer?.cancel();
    _timer = null;
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _run().whenComplete(() => _running = null);
  }

  static Future<void> _run() async {
    do {
      _again = false;
      try {
        await _write();
      } catch (e, s) {
        Logs().w('Widgets nicht aktualisiert', e, s);
      }
    } while (_again);
  }

  static Future<void> _write() async {
    final clients = _clients.values.where((c) => c.isLogged()).toList();
    final accounts = [
      for (final client in clients)
        (client: client, index: PersonChats.of(client).index.value),
    ];
    // Vor dem ersten fertigen Index nichts überschreiben.
    if (accounts.any((a) => !a.index.ready)) return;
    final writer = _writer ??= await _createWriter();
    if (writer == null) return;

    final l10n = await lookupL10n(PlatformDispatcher.instance.locale);
    final privacy = HomeWidgetPrivacy.effective(hasAppLock: await hasAppLock());
    HomeWidgetSnapshot build() => buildHomeWidgetSnapshot(
      accounts: accounts,
      l10n: l10n,
      privacy: privacy,
      light: FluffyThemes.colorSchemeOf(Brightness.light, _seed),
      dark: FluffyThemes.colorSchemeOf(Brightness.dark, _seed),
      now: DateTime.now(),
    );

    var snapshot = build();
    // Den Zustand (etwa den Timer selbstlöschender Nachrichten) lädt das SDK
    // sonst erst beim Öffnen eines Chats.
    final partial = snapshot.partialRooms;
    if (partial.isNotEmpty) {
      for (final room in partial) {
        await room.postLoad();
      }
      snapshot = build();
    }
    await writer.write(snapshot);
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
  /// wenn die Engine beim Antippen schon ohne Oberfläche lief. Aus dem
  /// initState der Chatliste, wie AppIconMenu.listen.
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
