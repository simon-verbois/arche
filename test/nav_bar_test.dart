import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/ui/nav_bar.dart';
import 'package:arche/ui/style.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

void main() {
  Future<List<int>> pumpBar(
    WidgetTester tester, {
    bool compact = false,
    VoidCallback? onExpand,
  }) async {
    final chosen = <int>[];
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: const Palette(false).theme(),
        home: Scaffold(
          bottomNavigationBar: StatefulBuilder(
            builder: (context, setState) => GlassTabBar(
              tabs: const [
                NavTab(LucideIcons.folder, 'Files'),
                NavTab(LucideIcons.users, 'Shares'),
                NavTab(LucideIcons.star, 'Favorites'),
              ],
              selected: selected,
              compact: compact,
              onExpand: onExpand,
              onSelected: (index) {
                chosen.add(index);
                setState(() => selected = index);
              },
            ),
          ),
        ),
      ),
    );
    return chosen;
  }

  testWidgets('a tap on a tab selects it', (tester) async {
    final chosen = await pumpBar(tester);
    await tester.tap(find.text('Favorites'));
    await tester.pumpAndSettle();
    expect(chosen, [2]);
  });

  testWidgets('the drop can be dragged to another tab', (tester) async {
    final chosen = await pumpBar(tester);
    await tester.timedDragFrom(
      tester.getCenter(find.text('Files')),
      Offset(tester.getCenter(find.text('Shares')).dx - 133, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pumpAndSettle();
    expect(chosen, [1]);
  });

  testWidgets('the compact bar shows one tab and expands on tap', (
    tester,
  ) async {
    var expanded = 0;
    final chosen = await pumpBar(
      tester,
      compact: true,
      onExpand: () => expanded++,
    );
    expect(find.bySemanticsLabel('Favorites'), findsNothing);
    await tester.tapAt(
      tester.getTopLeft(find.byType(GlassTabBar)) + const Offset(31, 31),
    );
    expect(expanded, 1);
    expect(chosen, isEmpty);
  });
}
