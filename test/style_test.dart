import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/ui/style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('page filters follow the prototype at compact widths', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    for (final width in [390.0, 375.0, 320.0]) {
      tester.view.physicalSize = Size(width, 844);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          theme: const Palette(false).theme(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 19),
              child: PageHead(
                'Partages',
                controls: PageFilters(
                  const ['Tous', 'Reçus', 'Envoyés', 'Liens'],
                  0,
                  (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(PageHead)), Size(width - 38, 44));
      expect(
        MediaQuery.widthOf(tester.element(find.byType(PageFilters))),
        width,
      );
      expect(
        find.byWidgetPredicate((widget) => widget is DropdownButton<int>),
        width <= 375 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('file tools and selection keep their exact geometry', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        theme: const Palette(false).theme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: PageHead(
              'Fichiers',
              controls: ToolGroup(
                children: [
                  FoliraIconButton(
                    icon: LucideIcons.squareCheckBig,
                    tooltip: 'Sélectionner',
                    width: 44,
                    height: 44,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  FoliraIconButton(
                    icon: LucideIcons.listFilter,
                    tooltip: 'Trier',
                    width: 44,
                    height: 44,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  FoliraIconButton(
                    icon: LucideIcons.layoutGrid,
                    tooltip: 'Grille',
                    width: 44,
                    height: 44,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ToolGroup)), const Size(140, 44));
    // Keep the trailing glyph aligned with the page's right visual gutter.
    expect(tester.getTopRight(find.byIcon(LucideIcons.layoutGrid)).dx, 390 - 9);
    for (final container in tester.widgetList<AnimatedContainer>(
      find.descendant(
        of: find.byType(ToolGroup),
        matching: find.byType(AnimatedContainer),
      ),
    )) {
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, Colors.transparent);
    }
    expect(find.byType(FoliraIconButton), findsNWidgets(3));
    expect(
      tester.getSize(find.byType(FoliraIconButton).first),
      const Size(44, 44),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('panels have square corners by default', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(false).theme(),
        home: const Scaffold(
          body: Panel(child: SizedBox(width: 80, height: 40)),
        ),
      ),
    );

    final material = tester.widget<Material>(
      find.descendant(of: find.byType(Panel), matching: find.byType(Material)),
    );
    final shape = material.shape! as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.zero);
    expect(tester.takeException(), isNull);
  });

  test('secondary text meets WCAG AA contrast on app backgrounds', () {
    double luminance(Color color) {
      final values = [color.r, color.g, color.b]
          .map(
            (value) => value <= 0.04045
                ? value / 12.92
                : math.pow((value + 0.055) / 1.055, 2.4).toDouble(),
          )
          .toList();
      return 0.2126 * values[0] + 0.7152 * values[1] + 0.0722 * values[2];
    }

    double contrast(Color first, Color second) {
      final values = [luminance(first), luminance(second)]..sort();
      return (values.last + 0.05) / (values.first + 0.05);
    }

    for (final dark in [false, true]) {
      final palette = Palette(dark);
      for (final background in [palette.bg, palette.surface]) {
        expect(contrast(palette.muted, background), greaterThanOrEqualTo(4.5));
      }
    }
  });
}
