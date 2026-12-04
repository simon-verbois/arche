import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/ui/sharing.dart';
import 'package:folira/ui/style.dart';

class _Cloud extends OpenCloud {
  _Cloud({this.failPassword = false})
    : super(
        Sessions(),
        Account(
          Uri.parse('https://example.org'),
          'user',
          'User',
          'client',
          'https://example.org',
          const [],
          'token',
          null,
          null,
          basic: true,
        ),
      );
  final bool failPassword;
  final calls = <String>[];
  final permission = <String, dynamic>{
    'id': 'permission',
    'hasPassword': false,
    'link': {'type': 'view', '@libre.graph.displayName': 'Old'},
  };

  @override
  Future<Json> capabilities() async => {};

  @override
  Future<Json> graph(
    String method,
    String path, {
    Object? data,
    bool beta = false,
    Map<String, String>? query,
  }) async {
    calls.add('$method $path');
    if (path.endsWith('/setPassword') && failPassword) {
      throw StateError('Password failed');
    }
    return permission;
  }
}

Future<void> _openForm(WidgetTester tester, _Cloud cloud) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      supportedLocales: const [Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: const Palette(false).theme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: FilledButton(
            onPressed: () => editLink(
              context,
              cloud,
              '/drives/drive/items/item',
              folder: false,
              errorText: (_) => 'Operation failed',
              permission: cloud.permission,
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _renameAndSave(WidgetTester tester, {String? password}) async {
  await tester.enterText(find.byType(TextField).first, 'New');
  if (password != null) {
    await tester.enterText(find.byType(TextField).last, password);
  }
  await tester.ensureVisible(find.text('Save'));
  await tester.tap(find.text('Save'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a new password is applied before other link changes', (
    tester,
  ) async {
    final cloud = _Cloud();
    await _openForm(tester, cloud);
    await _renameAndSave(tester, password: 'secret');

    expect(cloud.calls, [
      'POST /drives/drive/items/item/permissions/permission/setPassword',
      'PATCH /drives/drive/items/item/permissions/permission',
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a password failure prevents broader link changes', (
    tester,
  ) async {
    final cloud = _Cloud(failPassword: true);
    await _openForm(tester, cloud);
    await _renameAndSave(tester, password: 'secret');

    expect(cloud.calls, [
      'POST /drives/drive/items/item/permissions/permission/setPassword',
    ]);
    expect(find.text('Operation failed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a password is removed only after other link changes', (
    tester,
  ) async {
    final cloud = _Cloud();
    cloud.permission['hasPassword'] = true;
    await _openForm(tester, cloud);
    await tester.enterText(find.byType(TextField).first, 'New');
    await tester.tap(find.text('Remove password'));
    await tester.ensureVisible(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(cloud.calls, [
      'PATCH /drives/drive/items/item/permissions/permission',
      'POST /drives/drive/items/item/permissions/permission/setPassword',
    ]);
    expect(tester.takeException(), isNull);
  });
}
