import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/opencloud.dart';
import 'package:folira/cloud/session.dart';
import 'package:folira/cloud/storage.dart';
import 'package:folira/main.dart';
import 'package:folira/ui/preferences.dart';
import 'package:folira/ui/sharing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixtureTrust extends HttpOverrides {
  _FixtureTrust(this.certificate);
  final Uint8List certificate;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(
        (context ?? SecurityContext(withTrustedRoots: true))
          ..setTrustedCertificatesBytes(certificate),
      );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const server = String.fromEnvironment('FOLIRA_TEST_SERVER');
  const certificate = String.fromEnvironment('FOLIRA_TEST_CA');
  const token = String.fromEnvironment('FOLIRA_TEST_TOKEN');
  const fixtureUser = String.fromEnvironment(
    'FOLIRA_TEST_USER',
    defaultValue: 'admin',
  );

  testWidgets('reads and edits a real OpenCloud instance on Android', (
    tester,
  ) async {
    HttpOverrides.global = _FixtureTrust(base64Decode(certificate));
    final sessions = Sessions();
    final account = await sessions.signIn(
      server,
      username: fixtureUser,
      appToken: token,
    );
    final cloud = OpenCloud(sessions, account);
    final spaces = await cloud.spaces();
    final personal = spaces.firstWhere((space) => space.type == 'personal');
    expect(spaces.any((space) => space.type == 'project'), isTrue);
    final baseline = await cloud.list(personal.root);
    expect(
      baseline.files.map((file) => file.name),
      containsAll(['Documents', 'Notes.txt']),
    );
    expect(baseline.folder.allows('K'), isTrue);
    final marker =
        'folira-integration-${DateTime.now().millisecondsSinceEpoch}';
    final folder = childUri(personal.root, [marker]);
    final temp = await Directory.systemTemp.createTemp('folira-integration-');
    try {
      await cloud.mkdir(personal.root, marker);
      final source = await File('${temp.path}/Version #1 français.txt')
          .writeAsString('OpenCloud Android');
      final uploaded = childUri(folder, ['Version #1 français.txt']);
      Uri? uploadSession;
      await cloud.upload(
        uploaded,
        source,
        CancelToken(),
        (_, _) {},
        resumeKey: marker,
        rememberSession: (session) async {
          uploadSession = session;
        },
      );
      expect(uploadSession, isNotNull);

      final listed = (await cloud.list(folder)).files.single;
      expect(listed.name, 'Version #1 français.txt');
      expect(await cloud.readText(listed.uri), 'OpenCloud Android');
      await expectLater(
        cloud.upload(uploaded, source, CancelToken(), (_, _) {}),
        throwsA(isA<DioException>()),
      );
      final copied = childUri(folder, ['Copy.txt']);
      await cloud.relocate(listed.uri, copied, copy: true);
      final renamed = childUri(folder, ['Renamed.txt']);
      await cloud.relocate(copied, renamed);
      expect(await cloud.readText(renamed), 'OpenCloud Android');
      await cloud.favorite(listed, true);
      await cloud.favorite(listed, false);
      final route = cloud.itemPath(listed);
      final permission = await cloud.graph(
        'POST',
        '$route/createLink',
        beta: true,
        data: {
          'type': 'view',
          'password': 'Temporary-Fixture-Password-42!',
          'expirationDateTime': DateTime.now()
              .toUtc()
              .add(const Duration(days: 3))
              .toIso8601String(),
        },
      );
      expect((permission['link'] as Map)['webUrl'], isA<String>());
      expect(permission['expirationDateTime'], isNotNull);
      final permissionRoute =
          '$route/permissions/${Uri.encodeComponent(permission['id'].toString())}';
      await cloud.delete(renamed);
      final trashed = (await cloud.entries(cloud.trash(personal)))
          .firstWhere((file) => file.original == '$marker/Renamed.txt');
      final originalPath = trashed.original!.split('/');
      await cloud.relocate(trashed.uri, childUri(personal.root, originalPath));
      expect(await cloud.readText(renamed), 'OpenCloud Android');
      final search = await cloud.search('Notes');
      expect(search.files.any((file) => file.name == 'Notes.txt'), isTrue);

      final offlineStore = await AccountStorage.load(
        cloud,
        false,
        start: false,
      );
      try {
        await offlineStore.queueOffline(listed);
        await offlineStore.runRecovery();
        expect(
          await offlineStore.localCopy(listed)?.readAsString(),
          'OpenCloud Android',
        );
        final moved = childUri(folder, ['Édition.txt']);
        await cloud.relocate(listed.uri, moved);
        await offlineStore.refreshOffline();
        expect(offlineStore.offline[listed.key]?.uri.path, moved.path);
        final current = offlineStore.offline[listed.key]!;
        await offlineStore.queueTextEdit(
          current,
          utf8.encode('Modification locale.'),
        );
        await offlineStore.runRecovery();
        expect(await cloud.readText(moved), 'Modification locale.');

        final concurrent = (await cloud.propfind(moved, depth: '0')).single;
        final external = await File('${temp.path}/external.txt')
            .writeAsString('Modification distante.');
        await cloud.upload(
          moved,
          external,
          CancelToken(),
          (_, _) {},
          replaceEtag: concurrent.etag,
        );
        await offlineStore.queueTextEdit(
          concurrent,
          utf8.encode('Conflit local.'),
        );
        await offlineStore.runRecovery();
        final conflict = offlineStore.transfers.firstWhere(
          (item) => item.textEdit,
        );
        expect(conflict.status, TransferStatus.failed);
        expect(conflict.failureStatus, anyOf(409, 412));
        expect(await cloud.readText(moved), 'Modification distante.');
        await offlineStore.resolveUploadConflict(
          conflict,
          'Copie du conflit.txt',
        );
        await offlineStore.runRecovery();
        final copy = childUri(folder, ['Copie du conflit.txt']);
        expect(await cloud.readText(copy), 'Conflit local.');

        await offlineStore.queueOffline((await cloud.list(folder)).folder);
        await offlineStore.runRecovery();
        expect(
          offlineStore.offline.values.any(
            (file) => file.name == 'Copie du conflit.txt',
          ),
          isTrue,
        );
        await cloud.delete(copy);
        await offlineStore.refreshOffline();
        expect(
          offlineStore.offline.values.any(
            (file) => file.name == 'Copie du conflit.txt',
          ),
          isFalse,
        );
        expect(
          (await offlineStore.cached(folder))!.files
              .any((file) => file.name == 'Copie du conflit.txt'),
          isFalse,
        );
        await offlineStore.removeOffline((await cloud.list(folder)).folder);
      } finally {
        await offlineStore.close();
      }

      final guide = await File('${temp.path}/Guide.md').writeAsString(
        '# Au départ\n\n${'Une ligne de lecture.\n\n' * 110}<!-- ${'x' * (530 * 1024)} -->\n\n# Dernier chapitre\n\nConclusion.',
      );
      await cloud.upload(
        childUri(folder, ['Guide.md']),
        guide,
        CancelToken(),
        (_, _) {},
      );

      final preferences = Preferences(await SharedPreferences.getInstance());
      await preferences.put('language', 'fr');
      Future<void> waitFor(Finder finder) async {
        for (
          var elapsed = 0;
          elapsed < 150 && finder.evaluate().isEmpty;
          elapsed++
        ) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      await tester.pumpWidget(Folira(preferences, sessions));
      await waitFor(find.text('Documents'));
      expect(find.text('Mes fichiers'), findsOneWidget);
      expect(find.text('Espaces'), findsOneWidget);
      unawaited(
        editLink(
          tester.element(find.text('Mes fichiers')),
          cloud,
          route,
          folder: false,
          errorText: (_) => 'Échec',
          permission: permission,
        ),
      );
      await waitFor(find.byTooltip('Retirer la date d’expiration'));
      await tester.tap(find.byTooltip('Retirer la date d’expiration'));
      await tester.tap(find.widgetWithText(FilledButton, 'Enregistrer'));
      await waitFor(find.text('Copier le lien'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final updated = await cloud.graph('GET', permissionRoute, beta: true);
      expect(updated['expirationDateTime'], isNull);
      await cloud.graph('DELETE', permissionRoute, beta: true);

      await tester.tap(find.text(marker));
      await waitFor(find.text('Édition.txt'));
      await tester.tap(find.text('Édition.txt'));
      await waitFor(find.text('Édition.txt'));
      await waitFor(find.byTooltip('Actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions'));
      await waitFor(find.text('Modifier le texte'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modifier le texte'));
      await waitFor(find.byType(TextField));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Texte depuis l’éditeur.');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Enregistrer'));
      await waitFor(find.byTooltip('Actions'));
      for (var attempt = 0; attempt < 30; attempt++) {
        if (await cloud.readText(childUri(folder, ['Édition.txt'])) ==
            'Texte depuis l’éditeur.') {
          break;
        }
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(
        await cloud.readText(childUri(folder, ['Édition.txt'])),
        'Texte depuis l’éditeur.',
      );
      ScaffoldMessenger.of(tester.element(find.byTooltip('Actions')))
          .removeCurrentSnackBar();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await waitFor(find.text('Guide.md'));
      await tester.tap(find.text('Guide.md'));
      await waitFor(find.byTooltip('Sommaire'));
      final contentsButton = find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == 'Sommaire',
      );
      for (
        var attempt = 0;
        attempt < 60 &&
            tester.widget<IconButton>(contentsButton).onPressed == null;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      await tester.tap(contentsButton);
      await waitFor(find.widgetWithText(ListTile, 'Dernier chapitre'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, 'Dernier chapitre'));
      await tester.pumpAndSettle();
      final heading = find.widgetWithText(SelectableText, 'Dernier chapitre');
      expect(heading, findsOneWidget);
      final viewportHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(
        tester.getTopLeft(heading).dy,
        inInclusiveRange(0, viewportHeight - 80),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Documents'));
      await waitFor(find.text('README.md'));
      await tester.tap(find.text('README.md'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Fichiers'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.tap(find.byTooltip('Rechercher'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), 'Notes');
      await waitFor(find.text('Notes.txt'));
      await tester.tap(find.text('Notes.txt'));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await cloud.delete(folder);
      await temp.delete(recursive: true);
      sessions.accounts.clear();
      sessions.active = null;
      await sessions.save();
    }
  }, skip: server.isEmpty || certificate.isEmpty || token.isEmpty);
}
