// ignore_for_file: depend_on_referenced_packages, invalid_use_of_internal_member

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pages/image_viewer/image_viewer.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/mxc_image_viewer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _FakeMatrix extends MatrixState {
  final Client fake;
  final SharedPreferences fakeStore;
  _FakeMatrix(this.fake, this.fakeStore);
  @override
  Client get client => fake;
  @override
  SharedPreferences get store => fakeStore;
}

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Öffnet [viewer] als Dialog, wie es die App tut.
Future<void> _open(
  WidgetTester tester,
  Widget Function(BuildContext context, Client client) viewer,
) async {
  SharedPreferences.setMockInitialValues({});
  final store = await SharedPreferences.getInstance();
  final client = await tester.runAsync(
    () async => Client(
      'image_viewer_zoom_test',
      database: await MatrixSdkDatabase.init(
        'image_viewer_zoom_test',
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    ),
  );
  await tester.pumpWidget(
    Provider<MatrixState>.value(
      value: _FakeMatrix(client!, store),
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDialog(
                context: context,
                builder: (_) => viewer(context, client),
              ),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.text('öffnen'));
  await _settle(tester);
}

Future<void> _openImages(WidgetTester tester) =>
    _open(tester, (context, client) {
      final room = Room(
        id: RoomId('!chat:x'),
        client: client,
        membership: Membership.join,
      );
      final events = [
        for (var i = 0; i < 3; i++)
          Event(
            content: {
              'msgtype': 'm.image',
              'body': 'bild$i.png',
              'url': 'mxc://x/bild$i',
            },
            type: EventTypes.Message,
            eventId: EventId('\$bild$i'),
            senderId: UserId('@a:x'),
            originServerTs: DateTime(2026, 12, 24),
            room: room,
          ),
      ];
      return ImageViewer(events.first, events: events, outerContext: context);
    });

double _page(WidgetTester tester) => tester
    .state<ImageViewerController>(find.byType(ImageViewer))
    .pageController
    .page!;

Matrix4 _transform(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byType(InteractiveViewer))
    .transformationController!
    .value;

double _scale(WidgetTester tester) => _transform(tester).getMaxScaleOnAxis();

/// Zwei Finger um die Mitte, von [from] auf [to] Abstand zur Mitte.
Future<void> _pinch(
  WidgetTester tester, {
  required double from,
  required double to,
}) async {
  final center = tester.getCenter(find.byType(InteractiveViewer));
  final left = await tester.startGesture(center - Offset(from, 0), pointer: 7);
  final right = await tester.startGesture(center + Offset(from, 0), pointer: 8);
  await tester.pump();
  const steps = 10;
  for (var i = 0; i < steps; i++) {
    await left.moveBy(Offset((from - to) / steps, 0));
    await right.moveBy(Offset((to - from) / steps, 0));
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pump(const Duration(milliseconds: 200));
  await left.up();
  await right.up();
  await _settle(tester);
}

/// Ein Finger, in kleinen Schritten wie auf dem Handy: Bei großen Sprüngen
/// gewänne das Verschieben immer gegen das Blättern. Rund 1200 px/s.
Future<void> _swipe(WidgetTester tester, Offset offset) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(InteractiveViewer)),
  );
  const step = Duration(milliseconds: 8);
  final steps = (offset.distance / 10).round();
  var time = Duration.zero;
  for (var i = 0; i < steps; i++) {
    time += step;
    await gesture.moveBy(offset / steps.toDouble(), timeStamp: time);
    await tester.pump(step);
  }
  await gesture.up(timeStamp: time);
  await _settle(tester);
}

void main() {
  testWidgets('Vergrößert verschiebt Wischen das Bild, sonst blättert es', (
    tester,
  ) async {
    await _openImages(tester);
    expect(_page(tester), 0);

    await _pinch(tester, from: 50, to: 150);
    expect(_scale(tester), greaterThan(2));

    final before = _transform(tester).getTranslation();
    await _swipe(tester, const Offset(-300, 0));
    expect(_page(tester), 0);
    final after = _transform(tester).getTranslation();
    expect(after.x, lessThan(before.x - 100));
    expect(after.y, closeTo(before.y, 1));

    // Wieder in Originalgröße: Wischen blättert.
    await _pinch(tester, from: 200, to: 20);
    expect(_scale(tester), closeTo(1, 0.01));
    await _swipe(tester, const Offset(-600, 0));
    expect(_page(tester), 1);
  }, variant: _phone);

  testWidgets('Nach dem Blättern aus dem Zoom geht Wischen weiter', (
    tester,
  ) async {
    await _openImages(tester);
    await _pinch(tester, from: 50, to: 150);

    final viewer = tester.state<ImageViewerController>(
      find.byType(ImageViewer),
    );
    viewer.nextImage();
    await _settle(tester);
    expect(_page(tester), 1);
    expect(_scale(tester), 1);

    await _swipe(tester, const Offset(-600, 0));
    expect(_page(tester), 2);
  }, variant: _phone);

  // Am MxcImageViewer, weil ImageViewer nur auf dem Handy per Wisch schließt
  // und das über dart:io prüft.
  testWidgets('Wisch nach unten schließt nur in Originalgröße', (tester) async {
    await _open(tester, (_, _) => MxcImageViewer(Uri.parse('mxc://x/bild')));
    await _pinch(tester, from: 50, to: 150);
    final before = _transform(tester).getTranslation();
    await _swipe(tester, const Offset(0, 250));
    expect(find.byType(MxcImageViewer), findsOneWidget);
    expect(_transform(tester).getTranslation().y, greaterThan(before.y + 100));

    await _pinch(tester, from: 200, to: 20);
    expect(_scale(tester), closeTo(1, 0.01));
    await _swipe(tester, const Offset(0, 250));
    expect(find.byType(MxcImageViewer), findsNothing);
  }, variant: _phone);
}
