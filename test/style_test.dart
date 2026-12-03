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
                    width: 32,
                    height: 32,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  FoliraIconButton(
                    icon: LucideIcons.listFilter,
                    tooltip: 'Trier',
                    width: 32,
                    height: 32,
                    iconSize: 18,
                    onPressed: () {},
                  ),
                  FoliraIconButton(
                    icon: LucideIcons.layoutGrid,
                    tooltip: 'Grille',
                    width: 32,
                    height: 32,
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
    expect(tester.getSize(find.byType(ToolGroup)), const Size(118, 44));
    // Nine pixels outside plus seven inside the button put the glyph at 16 px.
    expect(tester.getTopRight(find.byIcon(LucideIcons.layoutGrid)).dx, 390 - 9);
    expect(
      tester
          .widget<Container>(
            find
                .descendant(
                  of: find.byType(ToolGroup),
                  matching: find.byType(Container),
                )
                .first,
          )
          .decoration,
      isNull,
    );
    expect(find.byType(FoliraIconButton), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('page back action stays directly beside the title', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(false).theme(),
        home: Scaffold(
          body: PageHead(
            'Fichiers',
            titleTrailing: FoliraIconButton(
              icon: LucideIcons.arrowLeft,
              tooltip: 'Retour',
              onPressed: () {},
            ),
          ),
        ),
      ),
    );

    expect(
      tester.getTopLeft(find.byTooltip('Retour')).dx,
      greaterThan(tester.getTopRight(find.text('Fichiers')).dx),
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
}
