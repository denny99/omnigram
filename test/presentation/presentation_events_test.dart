import 'package:fluffychat/presentation/presentation_events.dart';
import 'package:fluffychat/presentation/stage_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'presentation_test_utils.dart';

void main() {
  late Client client;
  setUpAll(() async => client = await presentationTestClient('pres_test'));

  group('Vertrauen', () {
    test('Marker vom Bot mit PL ≥ 50: Presenter und Ghosts zählen', () {
      final room = presentationRoom(client);
      expect(isPresentationRoom(room), isTrue);
      expect(isPresenter(room, bot), isTrue);
      expect(isPresenter(room, gm), isTrue);
      expect(isPresenter(room, '@dndstudio_npc_bror:x'), isTrue);
      expect(isPresenter(room, '@marvin:x'), isFalse);
      expect(PresentationMarker.of(room)!.gmUserId(), '@dndstudio_gm:x');
    });

    test('Marker von jemandem unter PL 50 gilt nicht', () {
      final room = presentationRoom(
        client,
        markerSender: '@marvin:x',
        powers: {bot: 100, '@marvin:x': 10},
      );
      expect(isPresentationRoom(room), isFalse);
      expect(isPresenter(room, gm), isFalse);
    });

    test('Leerer oder zu kurzer ghost_prefix traut niemandem', () {
      for (final prefix in ['', '@', 'dnd_']) {
        final m = PresentationMarker.fromContent({
          'presenters': [bot],
          'ghost_prefix': prefix,
        });
        expect(m.trusts('@marvin:x'), isFalse, reason: prefix);
        expect(m.trusts(bot), isTrue);
      }
    });
  });

  group('Parser', () {
    test('Szenen-Block mit fehlenden und unbekannten Feldern', () {
      final b = SceneBlock.fromJson({'title': 'Brücke', 'foo': 1});
      expect(b.transition, 'fade');
      expect(b.hasWeather, isFalse);
      expect(b.hasOverlay, isFalse);
      expect(b.effect, isNull);
      final c = SceneBlock.fromJson({
        'transition': 'wild',
        'weather': 'none',
        'overlay': 'Strahlung',
        'fx': {'tint': '#00ff00', 'glow': 3, 'particles': 'sparks'},
        'depth': {'url': 'mxc://x/d'},
        'map': {
          'name': 'Archet',
          'image': {'url': 'mxc://x/m'},
          'markers': [
            {'name': 'Brór', 'x': 10, 'y': 20.5, 'npc': false, 'fan': 1},
            'kaputt',
          ],
          'places': [
            {'name': 'Brücke', 'x': 1, 'y': 2},
          ],
          'placesOff': true,
          'fog': ['10', '01'],
        },
        'big': true,
      });
      expect(c.transition, 'fade');
      expect(c.hasWeather, isTrue);
      expect(c.weather, isNull);
      expect(c.overlay, 'Strahlung');
      expect(c.fx!.glow, 1);
      expect(c.fx!.particles, 'sparks');
      expect(c.depth!.mxc.toString(), 'mxc://x/d');
      expect(c.map!.markers.single.name, 'Brór');
      expect(c.map!.markers.single.fan, 1);
      expect(c.map!.places.single.name, 'Brücke');
      expect(c.map!.placesOff, isTrue);
      expect(c.map!.big, isTrue);
      expect(c.map!.revealed(0, 0), isTrue);
      expect(c.map!.revealed(0, 1), isFalse);
      expect(c.map!.revealed(5, 0), isFalse);
    });

    test('Verschlüsseltes Medium wird zum Bild-Event', () {
      final room = presentationRoom(client);
      final media = PresentationMedia.tryParse({
        'file': {'url': 'mxc://x/enc', 'iv': 'i'},
        'info': {'w': 10, 'h': 20},
      })!;
      expect(media.isEncrypted, isTrue);
      expect(media.width, 10);
      final e = media.toEvent(room, '\$s#depth');
      expect(e.isAttachmentEncrypted, isTrue);
      expect(e.attachmentMxcUrl.toString(), 'mxc://x/enc');
      expect(e.eventId, '\$s#depth');
      expect(PresentationMedia.tryParse({'info': {}}), isNull);
    });

    test('Zeile, Wurf, Fund, Spotlight', () {
      expect(
        LineBlock.ofContent({
          PresentationKeys.line: {'who': 'Brór', 'seconds': 6.4},
        })!.seconds,
        6.4,
      );
      final roll = RollBlock.ofContent({
        PresentationKeys.roll: {
          'who': 'Brór',
          'dice': [
            {'sides': 20, 'value': 12, 'kept': true},
            {'sides': 20, 'value': 3, 'kept': false},
          ],
          'total': 14,
          'ok': true,
        },
      })!;
      expect(roll.dice.length, 2);
      expect(roll.dice[1].kept, isFalse);
      expect(roll.ok, isTrue);
      expect(roll.flicker, const Duration(milliseconds: 1380));
      expect(
        FindBlock.ofContent({
          PresentationKeys.find: {'title': 'Ring'},
        })!.title,
        'Ring',
      );
      expect(Spotlight.fromContent({'who': ''}).isEmpty, isTrue);
      expect(
        Spotlight.fromContent({
          'who': 'Brór',
          'avatar': 'mxc://x/a',
        }).avatar!.mxc.toString(),
        'mxc://x/a',
      );
    });

    test('Status: ≤ 25 % Leben', () {
      expect(StatusEntry.lifeIsLow('5/22'), isTrue);
      expect(StatusEntry.lifeIsLow('5,5 / 22'), isTrue);
      expect(StatusEntry.lifeIsLow('6/22'), isFalse);
      expect(StatusEntry.lifeIsLow('0/0'), isFalse);
      expect(StatusEntry.lifeIsLow('18'), isFalse);
      final s = StatusEntries.fromContent({
        'entries': {
          'Brór': {
            'values': {'TP': '4/22', 'Mana': '1/20'},
            'conditions': ['vergiftet'],
          },
          'Ork': {
            'values': {'Mana': '1/20', 'HP': '10/20'},
            'foe': true,
          },
          'kaputt': 3,
        },
      });
      expect(s.entries.map((e) => e.name), ['Brór', 'Ork']);
      expect(s.entries[0].isLow, isTrue);
      expect(s.entries[0].conditions, ['vergiftet']);
      expect(s.entries[1].isLow, isFalse);
      expect(s.entries[1].foe, isTrue);
    });

    test('Versteckte Typen', () {
      expect(isHiddenPresentationType(PresentationTypes.stage), isTrue);
      expect(isHiddenPresentationType(PresentationTypes.status), isTrue);
      expect(isHiddenPresentationType(PresentationTypes.marker), isTrue);
      expect(isHiddenPresentationType(PresentationTypes.suggestions), isTrue);
      expect(isHiddenPresentationType(EventTypes.Message), isFalse);
      expect(isHiddenPresentationType('com.deltastone.presentationx'), isFalse);
    });
  });

  group('Reducer', () {
    late Room room;
    late PresentationMarker marker;
    setUp(() {
      room = presentationRoom(client);
      marker = PresentationMarker.of(room)!;
    });

    Event image(Map<String, Object?> block, {String sender = bot}) =>
        ev(room, sender, {
          'msgtype': 'm.image',
          'body': 'bild.png',
          'url': 'mxc://x/i',
          PresentationKeys.scene: block,
        });
    Event stage(Map<String, Object?> content, {String sender = bot}) =>
        ev(room, sender, content, type: PresentationTypes.stage);

    StageState run(List<Event> events) => StageState.foldAll(events, marker);

    test('Bild setzt Szene, Übergang und Effekt', () {
      final e = image({
        'title': 'Brücke',
        'transition': 'title',
        'effect': 'shake',
        'weather': 'rain',
      });
      final s = run([e]);
      expect(s.kind, StageKind.picture);
      expect(s.pictureEvent, same(e));
      expect(s.title, 'Brücke');
      expect(s.transition, 'title');
      expect(s.effect, 'shake');
      expect(s.weather, 'rain');
      expect(s.sceneChanged, isTrue);
      expect(s.changeEventId, e.eventId);
      expect(s.standingPicture(room), same(e));
    });

    test('Wetter bleibt, wenn das Feld fehlt; none beendet es', () {
      expect(
        run([
          image({'weather': 'snow'}),
          image({}),
        ]).weather,
        'snow',
      );
      expect(
        run([
          image({'weather': 'snow'}),
          image({'weather': 'none'}),
        ]).weather,
        isNull,
      );
    });

    test('Overlay gilt nur für sein Bild', () {
      final s = run([
        image({
          'overlay': 'blood',
          'fx': {'glow': 0.5},
        }),
      ]);
      expect(s.overlay, 'blood');
      final t = run([
        image({'overlay': 'blood'}),
        image({}),
      ]);
      expect(t.overlay, isNull);
      expect(t.fx, isNull);
    });

    test(
      'keep: Bild bleibt, Wetter/Overlay/Karte ändern sich, kein Übergang',
      () {
        final pic = image({
          'overlay': 'frost',
          'weather': 'snow',
          'map': {
            'image': {'url': 'mxc://x/m'},
            'markers': [
              {'name': 'Brór', 'x': 1, 'y': 1},
            ],
          },
        });
        final keep = stage({
          'keep': true,
          'weather': 'fog',
          'map': {
            'image': {'url': 'mxc://x/m'},
            'markers': [
              {'name': 'Brór', 'x': 50, 'y': 50},
            ],
          },
        });
        final s = run([pic, keep]);
        expect(s.kind, StageKind.picture);
        expect(s.pictureEvent, same(pic));
        expect(s.weather, 'fog');
        // Fehlt overlay bei keep, bleibt es (wie der Tisch, table.py).
        expect(s.overlay, 'frost');
        expect(s.map!.markers.single.x, 50);
        expect(s.sceneChanged, isFalse);
        expect(s.changeEventId, keep.eventId);
        expect(s.sceneEventId, pic.eventId);
        final off = run([
          pic,
          stage({'keep': true, 'overlay': null}),
        ]);
        expect(off.overlay, isNull);
        expect(off.map, isNotNull);
        // Medien-IDs hängen an der Adresse: neue Karte, neues Event.
        final a = s.mediaEvent(room, s.map!.image!);
        final b = s.mediaEvent(
          room,
          const PresentationMedia({'url': 'mxc://x/m2'}),
        );
        expect(a.eventId, isNot(b.eventId));
      },
    );

    test('clear: leer, Wetter und Overlay aus', () {
      final s = run([
        image({'weather': 'rain', 'overlay': 'mud'}),
        stage({'clear': true}),
      ]);
      expect(s.kind, StageKind.empty);
      expect(s.weather, isNull);
      expect(s.overlay, isNull);
      expect(s.pictureEvent, isNull);
      expect(s.isSet, isTrue);
      // Wetter seit dem letzten clear
      expect(
        run([
          image({'weather': 'rain'}),
          stage({'clear': true}),
          image({}),
        ]).weather,
        isNull,
      );
    });

    test('stage ohne keep und ohne Bild: Textszene', () {
      final s = run([
        image({'weather': 'ash', 'overlay': 'blood'}),
        stage({'title': 'Drei Tage später', 'text': 'Regen.'}),
      ]);
      expect(s.kind, StageKind.text);
      expect(s.pictureEvent, isNull);
      expect(s.title, 'Drei Tage später');
      expect(s.text, 'Regen.');
      expect(s.weather, 'ash');
      expect(s.overlay, isNull);
      expect(s.sceneChanged, isTrue);
    });

    test('Clip mit loop und after', () {
      final clip = ev(room, gm, {
        'msgtype': 'm.video',
        'body': 'clip.mp4',
        'url': 'mxc://x/v',
        PresentationKeys.scene: {
          'loop': true,
          'after': {'url': 'mxc://x/after'},
        },
      });
      final s = run([clip]);
      expect(s.kind, StageKind.video);
      expect(s.loop, isTrue);
      expect(s.pictureEvent, same(clip));
      expect(
        s.standingPicture(room)!.attachmentMxcUrl.toString(),
        'mxc://x/after',
      );
    });

    test('Rückblick: letzte Folie bleibt stehen', () {
      final s = run([
        stage({
          'recap': true,
          'slides': [
            {
              'image': {'url': 'mxc://x/1'},
              'seconds': 5,
            },
            {
              'image': {'url': 'mxc://x/2'},
              'title': 'Zwei',
            },
          ],
        }),
      ]);
      expect(s.kind, StageKind.slides);
      expect(s.recap, isTrue);
      expect(s.slides.first.seconds, 5);
      expect(s.slides.last.seconds, 7);
      expect(s.standingPicture(room)!.attachmentMxcUrl.toString(), 'mxc://x/2');
    });

    test('Abspann über dem stehenden Bild', () {
      final pic = image({'weather': 'rain'});
      final s = run([
        pic,
        stage({
          'credits': {
            'title': 'Ende',
            'heroes': ['Brór'],
          },
        }),
      ]);
      expect(s.kind, StageKind.picture);
      expect(s.pictureEvent, same(pic));
      expect(s.credits!.heroes, ['Brór']);
      expect(s.weather, 'rain');
      expect(
        run([
          pic,
          stage({'credits': {}}),
          image({}),
        ]).credits,
        isNull,
      );
    });

    test('Fremde Absender und Blöcke ohne Bild zählen nicht', () {
      final pic = image({'title': 'A'});
      final s = run([
        pic,
        image({'title': 'B'}, sender: '@marvin:x'),
        stage({'clear': true}, sender: '@marvin:x'),
        ev(room, gm, {'msgtype': 'm.text', 'body': 'x'}),
      ]);
      expect(s.title, 'A');
      expect(s.pictureEvent, same(pic));
    });

    test('settles: rückwärts bis Szene mit Wetter oder clear', () {
      final newestFirst = [
        stage({'keep': true}),
        image({}),
        image({'weather': 'rain'}),
      ];
      expect(StageState.settles(newestFirst.take(2), marker), isFalse);
      expect(StageState.settles(newestFirst, marker), isTrue);
      expect(
        StageState.settles([
          stage({'clear': true}),
        ], marker),
        isTrue,
      );
    });
  });
}
