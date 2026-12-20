// Messenger (Präsentation): die Standard-Schichten der Bühne, an einer
// Stelle. `person_chat_page.dart` gibt diese Map an den
// [PresentationStageHost] (Inline und Vollbild).
//
// Eine Schicht hinzufügen: eine Top-Level-Funktion vom Typ
// [StageLayerBuilder] schreiben, die ein Widget mit festem Key zurückgibt
// (oder null), und sie in die Liste ihres Platzes eintragen. Reihenfolge in
// der Liste = von hinten nach vorn. Eine Schicht mit eigenem Zustand
// (Timer, Animation) gibt immer ihr Widget zurück und blendet sich selbst
// aus; mit null ginge ihr State verloren.
import 'package:fluffychat/presentation/stage_hud.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:fluffychat/presentation/stage_view.dart';
import 'package:material_ui/material_ui.dart';

Widget diceLayer(BuildContext context, PresentationController c) =>
    StageDice(key: const ValueKey('stage-dice-layer'), controller: c);

Widget statusLayer(BuildContext context, PresentationController c) =>
    StageStatus(key: const ValueKey('stage-status-layer'), controller: c);

Widget spotlightLayer(BuildContext context, PresentationController c) =>
    StageSpotlight(key: const ValueKey('stage-spotlight-layer'), controller: c);

/// Alle Standard-Schichten je Platz.
const Map<StageSlot, List<StageLayerBuilder>> stageLayers = {
  StageSlot.hud: [statusLayer, spotlightLayer, diceLayer],
};
