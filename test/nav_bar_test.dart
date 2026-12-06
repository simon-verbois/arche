import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/ui/nav_bar.dart';
import 'package:arche/ui/style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  testWidgets('pill navigation selects tabs and keeps actions inline', (
    tester,
  ) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(false).theme(),
        home: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => PillNavBar(
              tabs: const [
                NavTab(LucideIcons.folder, 'Files'),
                NavTab(LucideIcons.star, 'Favorites'),
              ],
              selected: selected,
              onSelected: (index) => setState(() => selected = index),
              actions: const SizedBox(key: ValueKey('actions'), width: 50),
            ),
          ),
        ),
      ),
    );
    final star = find.byIcon(LucideIcons.star);
    expect(
      tester.getCenter(find.byKey(const ValueKey('actions'))).dx,
      greaterThan(tester.getCenter(star).dx),
    );
    expect(find.bySemanticsLabel('Files'), findsOneWidget);
    await tester.tap(star);
    await tester.pumpAndSettle();
    expect(selected, 1);
  });
}
