import 'package:fluffychat/config/setting_keys.dart';

/// Was die Homescreen-Widgets zeigen dürfen (Einstellungen → Chats). Was
/// nicht erlaubt ist, schreibt die App gar nicht erst in die Datei.
enum HomeWidgetPrivacy {
  /// Namen und Vorschau.
  full,

  /// Nur Namen.
  names,

  /// Nur Zahlen.
  counts;

  /// Die gewählte Stufe; null, solange nichts gewählt ist.
  static HomeWidgetPrivacy? get chosen =>
      values.asNameMap()[AppSettings.homeWidgetPrivacy.value];

  /// Ohne eigene Wahl alles, mit App-Sperre nur Zahlen: Wer die App sperrt,
  /// will Namen und Texte nicht offen auf dem Homescreen.
  static HomeWidgetPrivacy effective({required bool hasAppLock}) =>
      chosen ?? (hasAppLock ? counts : full);

  Future<void> choose() => AppSettings.homeWidgetPrivacy.setItem(name);
}
