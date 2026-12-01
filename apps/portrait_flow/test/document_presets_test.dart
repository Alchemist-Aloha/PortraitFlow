import 'package:biometric_crop_overlay/biometric_crop_overlay.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:portrait_flow/home_screen.dart';
import 'package:portrait_flow/studio.dart';

void main() {
  test('old EU projects keep their crop and reopen as a size-only format', () {
    const crop = BiometricCropValue(Rect.fromLTWH(10, 15, 70, 90), 2);
    final saved = EditSessionState(
      preset: presets.firstWhere((p) => p.id == 'size-35x45'),
      crop: crop,
      background: 0xffeaeaea,
      replaceBackground: true,
    ).toMap();
    (saved['preset'] as Map<String, Object?>).addAll({
      'id': 'eu',
      'name': 'EU / Schengen',
      'headMin': .7,
      'headMax': .8,
      'eyeMin': 23.0,
      'eyeMax': 35.0,
    });

    final reopened = EditSessionState.fromMap(saved);
    expect(reopened.preset.dimensions, '35 × 45 mm');
    expect(reopened.preset.targetHeadRatio, isNull);
    expect(reopened.preset.eyeMinMm, isNull);
    expect(reopened.crop.rect, crop.rect);
    expect(reopened.crop.rollDegrees, 2);
    expect(reopened.replaceBackground, isTrue);
  });

  testWidgets('country requirements and common sizes remain distinct', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1150, 950);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [recentsProvider.overrideWith((ref) => Stream.value([]))],
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();

    Finder tile(String name) => find.widgetWithText(ListTile, name);
    final canada = tile('Canada');
    await tester.ensureVisible(canada);
    await tester.tap(canada);
    await tester.pumpAndSettle();
    expect(find.text('31–36 mm'), findsOneWidget);
    expect(find.text('Eyes from bottom'), findsNothing);
    expect(find.textContaining('commercial photographer'), findsOneWidget);

    final search = find.byType(TextField);
    await tester.ensureVisible(search);
    await tester.enterText(search, '35x45');
    await tester.pumpAndSettle();
    final uk = tile('United Kingdom');
    await tester.ensureVisible(uk);
    await tester.tap(uk);
    await tester.pumpAndSettle();
    expect(find.text('29–34 mm'), findsOneWidget);
    expect(find.text('Cream or light gray'), findsOneWidget);

    final common = tile('Dimensions only');
    await tester.ensureVisible(common);
    await tester.tap(common);
    await tester.pumpAndSettle();
    expect(
      find.text('No document framing or background rules.'),
      findsOneWidget,
    );
    expect(find.text('Crown to chin'), findsNothing);

    await tester.ensureVisible(search);
    await tester.enterText(search, 'China');
    await tester.pumpAndSettle();
    final china = tile('China');
    await tester.ensureVisible(china);
    await tester.tap(china);
    await tester.pumpAndSettle();
    expect(find.text('28–33 mm'), findsOneWidget);
    expect(find.text('3–5 mm'), findsOneWidget);
    expect(find.text('Eyes from bottom'), findsNothing);
  }, variant: TargetPlatformVariant({TargetPlatform.iOS}));
}
