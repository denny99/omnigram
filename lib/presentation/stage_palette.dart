// Messenger (Präsentation): Farben der Bühnengrafik, wie im Spielerfenster
// von D&D Studio (players.html). Es sind Grafikquellen (Wetter, Spritzer,
// Effekte), keine Farben der Oberfläche; sie bleiben in hell und dunkel
// gleich. Jede Zeile kurz halten, damit `dart format` den Kommentar nicht
// von der Farbe trennt.
import 'dart:math';

import 'package:material_ui/material_ui.dart';

abstract final class StagePalette {
  static const rain = Color(0xFFC8D6E0); // theme-ok: Grafik (Regen)
  static const snow = Color(0xFFF5F8FA); // theme-ok: Grafik (Schnee)
  static const ash = Color(0xFF96928C); // theme-ok: Grafik (Asche)
  static const ember = Color(0xFFFF823C); // theme-ok: Grafik (Glut)
  static const fog = Color(0xFFD2D8D6); // theme-ok: Grafik (Nebel)
  static const water = Color(0xFFD2E1F0); // theme-ok: Grafik (Tropfen)
  static const waterRim = Color(0xFF141E28); // theme-ok: Grafik (Tropfen)
  static const light = Color(0xFFFFFFFF); // theme-ok: Grafik (Licht, Blitz)
  static const crack = Color(0xFFEBF0F5); // theme-ok: Grafik (Risse)
  static const frost = Color(0xFFE1EEFA); // theme-ok: Grafik (Frost)
  static const fern = Color(0xFFF5FAFF); // theme-ok: Grafik (Eisfarn)
  static const danger = Color(0xFF960C08); // theme-ok: Grafik (Vignette)
  static const sparks = Color(0xFFFFAA3C); // theme-ok: Grafik (Funken)
  static const dust = Color(0xFFD2C8B4); // theme-ok: Grafik (Staub)
  static const motes = Color(0xFFC8FF78); // theme-ok: Grafik (Lichter)
  static const abRed = Color(0xFFFF2020); // theme-ok: Grafik (Farbsaum)
  static const abCyan = Color(0xFF20FFFF); // theme-ok: Grafik (Farbsaum)
  static const brass = Color(0xFFE2BC6A); // theme-ok: Grafik (Karte)
  static const moss = Color(0xFF7E9A6A); // theme-ok: Grafik (Karte, NSC)
  static const felt = Color(0xFF1E2A24); // theme-ok: Grafik (Karte)
  static const mapFog = Color(0xFF091410); // theme-ok: Grafik (Kartennebel)

  /// `#rrggbb` aus dem Event (`fx.tint`), oder null.
  static Color? parseHex(String? hex) {
    if (hex == null) return null;
    final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(hex.trim());
    if (m == null) return null;
    final rgb = int.parse(m[1]!, radix: 16);
    return Color(0xFF000000 | rgb); // theme-ok: Farbe aus dem Event
  }
}

/// Ein fester Zufall aus [seed] (FNV-1a wie im Studio), damit dieselbe
/// Szene nach einem Neuaufbau gleich aussieht.
Random stageRandom(String seed) {
  var h = 0x811c9dc5;
  for (final c in seed.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return Random(h);
}
