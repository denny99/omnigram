import 'package:fluffychat/widgets/layouts/two_column_layout.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Leiste der App steht einmal über der zweispaltigen Ansicht', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: TwoColumnLayout(
          mainView: Scaffold(body: Text('Liste')),
          sideView: Scaffold(body: Text('Chat')),
        ),
      ),
    );
    // Wie die Sprachnachricht: am äußersten ScaffoldMessenger (über der Seite).
    final messenger = tester.state<ScaffoldMessengerState>(
      find.byType(ScaffoldMessenger).first,
    );
    messenger.showMaterialBanner(
      const MaterialBanner(
        content: Text('Sprachnachricht'),
        actions: [SizedBox.shrink()],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Sprachnachricht'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Chat')).dy,
      greaterThanOrEqualTo(
        tester.getBottomLeft(find.byType(MaterialBanner)).dy,
      ),
    );

    messenger.clearMaterialBanners();
    await tester.pumpAndSettle();
    expect(find.text('Sprachnachricht'), findsNothing);
  });
}
