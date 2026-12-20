import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/pages/chat/events/audio_player.dart';
import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/widgets/mxc_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';

/// Eine Antwort der Spielleitung (ein `say_line`-Aufruf) als eine Blase:
/// die Abschnitte untereinander, ein NPC-Abschnitt mit kleiner Zeile aus
/// Porträt und Name, der Erzähler ohne. Mit Stimme (m.audio mit dem Block)
/// steht darunter ein kleiner Abspielknopf; der Text bleibt das Wichtigste.
class NarrationBubble extends StatelessWidget {
  final Event event;
  final List<LinePart> parts;
  final Color textColor;
  final Color linkColor;
  final double fontSize;

  /// Der Abspieler für die Stimme (ohne Bildunterschrift); Tests geben einen
  /// Platzhalter, der echte braucht `Matrix` über sich.
  final Widget Function(Event audio)? player;

  /// Die Stimme als eigenes Event (fremde Gruppe: `m.audio` gleich nach dem
  /// Text); sonst ist [event] selbst die Stimme, wenn es `m.audio` ist.
  final Event? voice;

  const NarrationBubble({
    required this.event,
    required this.parts,
    required this.textColor,
    required this.linkColor,
    this.fontSize = AppConfig.messageFontSize,
    this.player,
    this.voice,
    super.key,
  });

  static Key sectionKey(int i) => ValueKey('narration-section-$i');
  static const speakerKey = ValueKey('narration-speaker');

  /// Die Abschnitte, wenn [event] eine Antwort mit `parts` von der
  /// Spielleitung eines Präsentationsraums ist, sonst null.
  static List<LinePart>? partsOf(Event event) {
    if (event.redacted) return null;
    if (event.messageType != MessageTypes.Text &&
        event.messageType != MessageTypes.Audio) {
      return null;
    }
    final parts = LineBlock.ofContent(event.content)?.parts;
    if (parts == null || parts.isEmpty) return null;
    final room = event.room;
    if (!isPresentationRoom(room) || !isPresenter(room, event.senderId)) {
      return null;
    }
    return parts;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final audio =
        voice ?? (event.messageType == MessageTypes.Audio ? event : null);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, part) in parts.indexed)
            Padding(
              key: sectionKey(i),
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!part.isNarrator)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: _Speaker(part: part, color: textColor),
                    ),
                  Text(
                    part.text,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: textColor,
                      fontSize: fontSize,
                    ),
                  ),
                ],
              ),
            ),
          if (audio != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              // Der Abspieler ohne Bildunterschrift: der Text steht oben.
              child:
                  player?.call(withoutCaption(audio)) ??
                  AudioPlayerWidget(
                    withoutCaption(audio),
                    color: textColor,
                    linkColor: linkColor,
                    fontSize: fontSize,
                  ),
            ),
        ],
      ),
    );
  }

  /// [event] mit dem Dateinamen als body und ohne formatted_body: so zeigt der Abspieler keinen Text (der Klartext
  /// käme sonst aus formatted_body und zählte als Bildunterschrift).
  static Event withoutCaption(Event event) {
    final name =
        event.content.tryGet<String>('filename') ??
        event.content.tryGet('body');
    final content = {...event.content, 'body': name}
      ..remove('format')
      ..remove('formatted_body');
    return Event.fromJson({...event.toJson(), 'content': content}, event.room);
  }
}

/// Porträt (oder Anfangsbuchstabe) und Name eines NPC, klein und gedämpft.
class _Speaker extends StatelessWidget {
  final LinePart part;
  final Color color;

  const _Speaker({required this.part, required this.color});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const size = 18.0;
    final avatar = part.avatar;
    final initial = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        shape: BoxShape.circle,
      ),
      child: Text(
        part.who.characters.first.toUpperCase(),
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSecondaryContainer,
          fontSize: 10,
        ),
      ),
    );
    return Row(
      key: NarrationBubble.speakerKey,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (avatar != null && avatar.startsWith('mxc://'))
          MxcImage(
            uri: Uri.parse(avatar),
            width: size,
            height: size,
            fit: BoxFit.cover,
            borderRadius: BorderRadius.circular(size / 2),
            placeholder: (_) => initial,
          )
        else
          initial,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            part.who,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: color.withAlpha(180),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
