// Messenger (Präsentation): die Standard-Schichten der Bühne, an einer
// Stelle. `person_chat_page.dart` gibt diese Map an den
// [PresentationStageHost] (Inline und Vollbild).
//
// Eine Schicht hinzufügen: eine Top-Level-Funktion vom Typ
// [StageLayerBuilder] schreiben, die ein Widget mit festem Key zurückgibt
// (oder null), und sie in die Liste ihres Platzes eintragen. Reihenfolge in
// der Liste = von hinten nach vorn. Eine Schicht mit eigenem Zustand
// (Timer, Animation) gibt immer ihr Widget zurück und blendet sich selbst
// aus; mit null ginge ihr State verloren. Ausnahme ist [StageSlot.scene]:
// dort gewinnt der erste Builder, der nicht null gibt, also gibt eine
// Szenen-Schicht null, solange ihre Art (Clip, Rückblick) nicht dran ist.
//
// Der Context der Builder liegt unter dem [StageScope]: `StageScope.of`
// gibt den gezeigten Stand (beim Vorladen noch der alte, nicht
// `controller.stage`).
import 'package:fluffychat/presentation/stage_clip.dart';
import 'package:fluffychat/presentation/stage_film.dart';
import 'package:fluffychat/presentation/stage_hud.dart';
import 'package:fluffychat/presentation/stage_map.dart';
import 'package:fluffychat/presentation/stage_parallax.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:material_ui/material_ui.dart';

Widget diceLayer(BuildContext context, PresentationController c) =>
    StageDice(key: const ValueKey('stage-dice-layer'), controller: c);

Widget statusLayer(BuildContext context, PresentationController c) =>
    StageStatus(key: const ValueKey('stage-status-layer'), controller: c);

Widget spotlightLayer(BuildContext context, PresentationController c) =>
    StageSpotlight(key: const ValueKey('stage-spotlight-layer'), controller: c);

/// Der Clip einer Videoszene (ersetzt das Bild).
Widget? clipLayer(BuildContext context, PresentationController c) =>
    StageScope.of(context).shown.kind == StageKind.video
    ? StageClip(key: const ValueKey('stage-clip-layer'), controller: c)
    : null;

/// Die Folien eines Rückblicks (ersetzen das Bild).
Widget? slidesLayer(BuildContext context, PresentationController c) =>
    StageScope.of(context).shown.kind == StageKind.slides
    ? StageSlides(key: const ValueKey('stage-slides-layer'), controller: c)
    : null;

/// Die 2.5D-Parallaxe einer Bildszene mit Tiefenkarte (ersetzt das Bild;
/// zeichnet ihren eigenen Ken Burns, die Bühne nimmt sie darum aus ihrem
/// aus).
Widget? parallaxLayer(BuildContext context, PresentationController c) {
  final scope = StageScope.of(context);
  return StageParallax.wants(scope.shown, reduced: scope.reduced)
      ? StageParallax(key: StageParallax.layerKey, controller: c)
      : null;
}

Widget mapLayer(BuildContext context, PresentationController c) =>
    StageMapView(key: const ValueKey('stage-map-layer'), controller: c);

Widget creditsLayer(BuildContext context, PresentationController c) =>
    StageCredits(key: const ValueKey('stage-credits-layer'), controller: c);

/// Alle Standard-Schichten je Platz.
const Map<StageSlot, List<StageLayerBuilder>> stageLayers = {
  StageSlot.scene: [clipLayer, slidesLayer, parallaxLayer],
  StageSlot.overWeather: [mapLayer],
  StageSlot.hud: [statusLayer, spotlightLayer, diceLayer],
  StageSlot.front: [creditsLayer],
};
