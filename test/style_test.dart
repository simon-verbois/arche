import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/ui/style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('task filters fit compact widths', (tester) async {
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
                'Tâches',
                controls: PageFilters(
                  title: 'Tâches',
                  options: const [
                    (LucideIcons.list, 'Toutes'),
                    (LucideIcons.clock, 'En cours'),
                    (LucideIcons.circleCheck, 'Terminées'),
                  ],
                  selected: 0,
                  onSelect: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byType(PageHead)), Size(width - 38, 44));
      expect(find.byType(ArcheIconButton), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('share filters use toolbar icons and fit narrow screens', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(true).theme(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: StatefulBuilder(
              builder: (context, setState) => PageHead(
                'Shares',
                controls: PageFilters(
                  title: 'Shares',
                  options: const [
                    (LucideIcons.list, 'All'),
                    (LucideIcons.arrowDownLeft, 'Received'),
                    (LucideIcons.arrowUpRight, 'Sent'),
                    (LucideIcons.link, 'Links'),
                  ],
                  selected: selected,
                  onSelect: (value) => setState(() => selected = value),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(ArcheIconButton), findsNWidgets(4));
    final received = find.byTooltip('Received');
    expect(tester.getSize(received), const Size(44, 44));
    await tester.tapAt(tester.getTopLeft(received) + const Offset(3, 22));
    await tester.pumpAndSettle();
    expect(selected, 1);
    expect(
      tester
          .widget<ArcheIconButton>(
            find.ancestor(of: received, matching: find.byType(ArcheIconButton)),
          )
          .active,
      isTrue,
    );
    final filterFace = find.descendant(
      of: received,
      matching: find.byType(DecoratedBox),
    );
    expect(tester.getSize(filterFace), const Size(34, 34));

    tester.view.physicalSize = const Size(320, 844);
    await tester.pumpAndSettle();
    expect(find.byType(ArcheIconButton), findsOneWidget);
    expect(find.byIcon(LucideIcons.arrowDownLeft), findsOneWidget);
    await tester.tap(find.byTooltip('Shares · Received'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithIcon(PopupMenuItem<int>, LucideIcons.check),
      findsOneWidget,
    );
    expect(find.widgetWithText(PopupMenuItem<int>, 'Received'), findsOneWidget);
    await tester.tap(find.text('Links'));
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(find.byTooltip('Shares · Links'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
                  ArcheIconButton(
                    icon: LucideIcons.squareCheckBig,
                    tooltip: 'Sélectionner',
                    width: 44,
                    height: 44,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  ArcheIconButton(
                    icon: LucideIcons.listFilter,
                    tooltip: 'Trier',
                    width: 44,
                    height: 44,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  ArcheIconButton(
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
    expect(
      tester.getTopRight(find.byIcon(LucideIcons.layoutGrid)).dx,
      390 - 11.25,
    );
    for (final container in tester.widgetList<AnimatedContainer>(
      find.descendant(
        of: find.byType(ToolGroup),
        matching: find.byType(AnimatedContainer),
      ),
    )) {
      final decoration = container.decoration as BoxDecoration;
      expect(decoration.color, Colors.transparent);
    }
    expect(find.byType(ArcheIconButton), findsNWidgets(3));
    expect(
      tester.getSize(find.byType(ArcheIconButton).first),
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

  testWidgets('list surfaces span the viewport without side borders', (
    tester,
  ) async {
    const palette = Palette(true);
    await tester.pumpWidget(
      MaterialApp(
        theme: palette.theme(),
        home: const Scaffold(
          body: ListSurface(
            child: SizedBox(width: double.infinity, height: 64),
          ),
        ),
      ),
    );

    final surface = find.byType(ListSurface);
    expect(
      tester.getSize(surface).width,
      tester.getSize(find.byType(Scaffold)).width,
    );
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: surface, matching: find.byType(DecoratedBox)),
    );
    final border = (box.decoration as BoxDecoration).border! as Border;
    expect(border.left, BorderSide.none);
    expect(border.right, BorderSide.none);
    // The fixed divider under the toolbar acts as the top border.
    expect(border.top, BorderSide.none);
    expect(border.bottom, BorderSide(color: palette.line));
  });

  testWidgets('relative dates count up, then fall back to a calendar date', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        supportedLocales: const [Locale('fr')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Builder(
          builder: (built) {
            context = built;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    final now = DateTime(2026, 12, 17, 14, 30, 20);
    String label(Duration age, {bool compact = false}) => relativeDateLabel(
      context,
      now.subtract(age),
      now: now,
      compact: compact,
    );
    expect(label(const Duration(seconds: 20)), 'À l’instant');
    expect(label(const Duration(seconds: -90)), 'À l’instant');
    expect(label(const Duration(minutes: 27, seconds: 5)), 'Il y a 27 min');
    expect(label(const Duration(hours: 3, minutes: 10)), 'Il y a 3 h');
    // 00:10 is 14 h before 14:30 the same day; yesterday 23:50 is 14 h 40 min.
    expect(label(const Duration(hours: 14, minutes: 40)), 'Il y a 14 h');
    expect(label(const Duration(hours: 30)), 'Hier, 08:30');
    expect(label(const Duration(hours: 30), compact: true), 'Hier');
    expect(label(const Duration(days: 4)), 'Il y a 4 j');
    expect(label(const Duration(days: 20)), '27 nov.');
    expect(label(const Duration(days: 400)), '12 nov. 2025');
    String modified(Duration age) =>
        modifiedLabel(context, now.subtract(age), now: now);
    expect(modified(const Duration(seconds: 20)), 'à l’instant');
    expect(modified(const Duration(minutes: 27)), 'il y a 27 min');
    expect(modified(const Duration(hours: 30)), 'hier');
    expect(modified(const Duration(days: 4)), 'il y a 4 j');
    expect(modified(const Duration(days: 20)), '27 nov.');
    expect(modified(const Duration(days: 400)), '12 nov. 2025');
    expect(
      dateTimeLabel(context, DateTime(2026, 12, 17, 9, 5)),
      '17 déc. 2026, 09:05',
    );

    expect(
      relativeDateRefresh(
        now.subtract(const Duration(minutes: 27, seconds: 5)),
        now: now,
      ),
      const Duration(seconds: 55),
    );
    expect(
      relativeDateRefresh(
        now.subtract(const Duration(hours: 3, minutes: 10)),
        now: now,
      ),
      const Duration(minutes: 50),
    );
    expect(
      relativeDateRefresh(now.subtract(const Duration(days: 2)), now: now),
      DateTime(2026, 12, 18).difference(now),
    );
    expect(
      relativeDateRefresh(now.subtract(const Duration(days: 9)), now: now),
      isNull,
    );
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
